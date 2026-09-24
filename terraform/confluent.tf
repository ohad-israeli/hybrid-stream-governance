# ==============================================================================
# Confluent Cloud side: an isolated environment on the Stream Governance ADVANCED
# package (required for USM), a service account for the USM Agent with the roles
# it needs, and the ingress PrivateLink chain (gateway -> access point) that lets
# the self-managed cluster's USM Agent reach Confluent Cloud privately over Azure.
#
# The Kafka cluster being CATALOGED by USM is the self-managed one on the Azure
# VM (see azure.tf + ansible/), not a Confluent Cloud cluster. BUT: a real,
# hands-on finding this project surfaced — Confluent Cloud's Schema Registry
# cluster is only provisioned once the FIRST Kafka cluster exists in an
# environment (confirmed both in docs and by checking srcm/v3/clusters directly
# against this environment: zero clusters, well after environment creation).
# With zero Kafka clusters in this environment there is no Confluent Cloud SR to
# forward on-prem schema writes to at all. So a minimal, cheap, otherwise-UNUSED
# Basic Kafka cluster is created below purely to trigger SR provisioning — not
# because this demo needs Confluent Cloud Kafka capacity.
#
# USM cluster/connect-cluster REGISTRATION itself is not a Terraform resource as
# of this provider version - see scripts/register-usm.sh (CLI, requires an
# interactive `confluent login` session, not just this API key).
# ==============================================================================

resource "confluent_environment" "usm_demo" {
  display_name = "${var.prefix}-env"
  stream_governance {
    package = "ADVANCED" # required for USM; ESSENTIALS (used by every other project in this workspace) does not support it
  }
}

# --- USM Agent service account -------------------------------------------------
resource "confluent_service_account" "usm_agent" {
  display_name = "${var.prefix}-usm-agent-sa"
  description  = "USM Agent identity for the self-managed CP cluster"
}

# Per docs.confluent.io/cloud/current/usm/register/usm-service-account.html the
# service account needs BOTH roles. Note: Confluent's own docs are internally
# inconsistent about casing - the requirements text says "USMAgent" but the CLI
# example uses "UsmAgent". Using the CLI-example casing here; if apply fails on
# role_name validation, try "USMAgent" instead.
resource "confluent_role_binding" "usm_agent_role" {
  principal   = "User:${confluent_service_account.usm_agent.id}"
  role_name   = "UsmAgent"
  crn_pattern = confluent_environment.usm_demo.resource_name
}

resource "confluent_role_binding" "usm_agent_data_steward" {
  principal   = "User:${confluent_service_account.usm_agent.id}"
  role_name   = "DataSteward"
  crn_pattern = confluent_environment.usm_demo.resource_name
}

# --- Minimal Kafka cluster, purely to trigger SR provisioning -------------------
# Basic tier: cheapest option, usage-billed (no fixed monthly cost), never
# actually used for producing/consuming data in this demo.
resource "confluent_kafka_cluster" "trigger" {
  display_name = "${var.prefix}-sr-trigger"
  availability = "SINGLE_ZONE"
  cloud        = "AZURE"
  region       = var.azure_location
  basic {}
  environment {
    id = confluent_environment.usm_demo.id
  }
}

data "confluent_schema_registry_cluster" "sr" {
  environment {
    id = confluent_environment.usm_demo.id
  }
  depends_on = [confluent_kafka_cluster.trigger]
}

# --- USM Agent's two credentials --------------------------------------------
# 1. A plain Cloud API key for the Agent's own connection to Confluent Cloud
#    (confirmed via the confluent.platform Ansible collection's actual source
#    - roles/variables/vars/main.yml - that `ccloud_credential.username/password`
#    is exactly this: a normal API key/secret, not a Console-only artifact).
resource "confluent_api_key" "usm_agent_cloud" {
  display_name = "${var.prefix}-usm-agent-cloud-key"
  description  = "USM Agent's own Confluent Cloud connection credential"
  owner {
    id          = confluent_service_account.usm_agent.id
    api_version = confluent_service_account.usm_agent.api_version
    kind        = confluent_service_account.usm_agent.kind
  }
}

# 2. A Schema-Registry-scoped key for the on-prem SR's FORWARD-mode extension
#    (usm.schema.registry.remote.api.key/secret in the schema_registry role -
#    confirmed in the same Ansible collection source).
resource "confluent_api_key" "usm_agent_sr" {
  display_name = "${var.prefix}-usm-agent-sr-key"
  description  = "SR-forward-mode credential for the on-prem Schema Registry"
  owner {
    id          = confluent_service_account.usm_agent.id
    api_version = confluent_service_account.usm_agent.api_version
    kind        = confluent_service_account.usm_agent.kind
  }
  managed_resource {
    id          = data.confluent_schema_registry_cluster.sr.id
    api_version = data.confluent_schema_registry_cluster.sr.api_version
    kind        = data.confluent_schema_registry_cluster.sr.kind
    environment {
      id = confluent_environment.usm_demo.id
    }
  }
}

# --- Ingress PrivateLink chain (Azure) -----------------------------------------
# Confluent Cloud's side of the connection - a Private Link Service the Azure
# Private Endpoint in azure.tf connects to via alias (azure.tf reads
# private_link_service_alias from this gateway).
resource "confluent_gateway" "usm_ingress" {
  display_name = "${var.prefix}-usm-ingress-gw"
  environment {
    id = confluent_environment.usm_demo.id
  }
  azure_ingress_private_link_gateway {
    region = var.confluent_region
  }
}

# Registers *our* Azure Private Endpoint back with Confluent Cloud. Depends on
# the Private Endpoint already existing (azure.tf) - this is the same kind of
# ordering knot as the AWS egress pattern in flink-private-api-enrichment, just
# for the opposite (ingress) direction.
resource "confluent_access_point" "usm_ingress" {
  display_name = "${var.prefix}-usm-ingress-ap"
  environment {
    id = confluent_environment.usm_demo.id
  }
  gateway {
    id = confluent_gateway.usm_ingress.id
  }
  azure_ingress_private_link_endpoint {
    private_endpoint_resource_id = azurerm_private_endpoint.usm.id
  }
}

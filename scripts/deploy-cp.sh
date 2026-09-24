#!/usr/bin/env bash
# Drives the Confluent Ansible play against the Terraform-provisioned Azure VM,
# using Terraform outputs (VM IP, USM agent API keys, environment ID, SR
# endpoint) to populate the inventory's env-var lookups. Run from the repo root.
set -euo pipefail

cd "$(dirname "$0")/../terraform"

export CP_NODE_IP=$(terraform output -raw cp_node_public_ip)
export CP_SSH_KEY=$(terraform output -raw ssh_private_key_path)
export CP_ADMIN_USER=cpadmin
export CCLOUD_ENVIRONMENT_ID=$(terraform output -raw environment_id)
export CCLOUD_SR_ENDPOINT=$(terraform output -raw schema_registry_rest_endpoint)
export USM_AGENT_CLOUD_API_KEY=$(terraform output -raw usm_agent_cloud_api_key)
export USM_AGENT_CLOUD_API_SECRET=$(terraform output -raw usm_agent_cloud_api_secret)
export USM_AGENT_SR_API_KEY=$(terraform output -raw usm_agent_sr_api_key)
export USM_AGENT_SR_API_SECRET=$(terraform output -raw usm_agent_sr_api_secret)

# The USM Agent's ccloud_endpoint MUST be the access point's FrontDoor URL
# (PrivateLink-routed), not generic api.confluent.cloud - see README "Two real
# USM Agent gotchas". private_dns_zone is "<accesspoint-id>.<region>.azure.
# accesspoint.confluent.cloud"; the FrontDoor hostname re-adds "api-" and ".glb".
DNS_ZONE=$(terraform output -raw private_dns_zone)
export USM_ACCESS_POINT_ID="${DNS_ZONE%%.*}"
export CONFLUENT_REGION=$(echo "$DNS_ZONE" | cut -d. -f2)

cd ../ansible

echo "Deploying to $CP_NODE_IP ..."
ansible-playbook -i inventory.yml confluent.platform.all "$@"

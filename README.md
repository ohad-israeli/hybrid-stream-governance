# hybrid-stream-governance

Companion code for **[Hybrid governance for a self-managed Kafka cluster with Confluent's Unified Stream Manager](https://ohad-israeli.github.io/projects/hybrid-stream-governance)**.

Confluent's **Unified Stream Manager (USM)** lets a self-managed Confluent
Platform cluster get cataloged, governed, and monitored from Confluent
Cloud's console — Confluent Cloud is the control plane, the self-managed
cluster stays the data plane (message data never leaves it; only
metadata/telemetry goes to the cloud). This repo builds and proves it for
real: a self-managed cluster (Kafka + Schema Registry + Kafka Connect) on an
Azure VM standing in for on-prem, connected to Confluent Cloud over ingress
PrivateLink, running a real Debezium CDC connector, checking whether its
auto-created topic and schemas actually show up in Confluent Cloud without
any manual registration step — a question Confluent's own docs don't answer.

## Repository layout

- **`terraform/`** — `confluent.tf` (isolated environment on Stream
  Governance Advanced, USM Agent service account + roles, ingress PrivateLink
  gateway/access point, a minimal unused Kafka cluster — see "A real,
  undocumented dependency" below) and `azure.tf` (VNet, VM, Private Endpoint,
  Private DNS zone).
- **`ansible/`** — `inventory.yml` for the `confluent.platform` collection:
  single-node KRaft Kafka + Schema Registry + Kafka Connect + USM Agent, no
  SSL/RBAC (lab demo only).
- **`connectors/`** — the CDC source setup (`source-setup.sql`, adapted from
  [`debezium-jdbc-sqlserver-sink`](https://github.com/ohad-israeli/debezium-jdbc-sqlserver-sink))
  and the Debezium connector config (`source-sqlserver-local.json`) pointed
  at the **local** Kafka/Schema Registry — not Confluent Cloud directly, which
  is the whole point of the experiment.
- **`scripts/`** — `deploy-cp.sh` (drives the Ansible play from Terraform
  outputs), `enable-sr-forward.sh` (the REST call that activates Schema
  Registry's FORWARD mode), `register-usm.sh` / `teardown-checklist.sh` (the
  CLI-driven USM registration/deregistration steps — see below for why these
  can't be Terraform).

## Try it yourself

```bash
cd terraform
terraform init
terraform apply   # needs TF_VAR_confluent_cloud_api_key/_secret and TF_VAR_my_ip_cidr

../scripts/deploy-cp.sh                    # installs Kafka/SR/Connect/USM Agent via Ansible
../scripts/enable-sr-forward.sh <cp-node-ip>

confluent login                            # USM registration needs an interactive user session
../scripts/register-usm.sh register <environment-id> <cp-node-ip>

# register the CDC connector against the LOCAL Connect worker
curl -X POST -H 'Content-Type: application/json' \
  --data @../connectors/source-sqlserver-local.json http://<cp-node-ip>:8083/connectors
```

Then check Confluent Cloud's real Schema Registry (`<environment>`'s SR REST
endpoint) for the connector's schema subjects — no manual push, no
Console click, just the CDC connector doing its normal job locally.

## The key idea

USM's "unified governance" is **two different mechanisms wearing one UI**:

1. **Schema Registry unification is a synchronous forwarding proxy**, not
   discovery. The on-prem Schema Registry gets a
   `resource.extension.class=io.confluent.schema.registry.usm.UsmSchemaRegistryExtension`
   plus `usm.schema.registry.remote.*` properties (Ansible sets these
   automatically from the `unified_stream_manager` inventory vars) — but the
   extension being *configured* doesn't mean it's *active*. It only forwards
   once the registry's global mode is explicitly flipped to `FORWARD`:

   ```bash
   curl -X PUT -H 'Content-Type: application/vnd.schemaregistry.v1+json' \
     --data '{"mode":"FORWARD"}' 'http://localhost:8081/mode/:.__GLOBAL:'
   ```

   (Note the special `:.__GLOBAL:` path — plain `/mode` or `/mode/__GLOBAL`
   both reject the request. This one gotcha is the realistic failure mode:
   skip it, and every schema write still succeeds — it just silently stays
   local and never reaches the catalog.)

2. **Topic/connector metadata sync is the USM Agent's own job** — a one-way,
   outbound-only process pushing metadata/telemetry to Confluent Cloud,
   separate from the Schema Registry proxy entirely.

Only mechanism #1 fails loudly (a schema literally won't route anywhere if
you forget the mode flip). Mechanism #2 is telemetry — it can lag or, if
something's wrong, fail silently with nothing to point at.

## Verified against real infrastructure

Real Azure + Confluent Cloud infrastructure, not simulated (all torn down
after — see Cost below):

- **Real self-managed cluster**: Kafka (KRaft), Schema Registry, Kafka
  Connect, USM Agent, all running on one Azure VM (RHEL 9), confirmed active
  (`systemctl is-active`, ports listening, `kafka-topics --list` working).
- **Real USM Agent health**: `curl http://localhost:9999/healthz` → `200 OK`,
  correctly wired to the real environment ID and `api.confluent.cloud:443`.
- **Real USM registration**: `confluent usm kafka register` /
  `confluent usm connect register` — both cluster IDs confirmed live via
  `confluent usm kafka list` / `confluent usm connect list`.
- **Real CDC experiment result**: registered a Debezium SQL Server connector
  against the *local* Connect/Kafka/Schema Registry (not Confluent Cloud
  directly). With FORWARD mode active, all four of its auto-created schema
  subjects appeared in Confluent Cloud's **real** Schema Registry with no
  manual registration step:

  ```
  $ curl -u $SR_KEY:$SR_SECRET $CC_SR_URL/subjects
  ["sqlserver_source.SourceDB.dbo.TBL_AG_TEST4-value","sqlserver_source-key",
   "sqlserver_source.SourceDB.dbo.TBL_AG_TEST4-key","sqlserver_source-value"]
  ```

  A standalone test schema forwarded in well under 10 seconds — confirming
  this is a synchronous proxy, not a polling/batch sync.

## A real, undocumented dependency

Confluent Cloud's Schema Registry cluster is **only provisioned once the
first Kafka cluster exists in an environment** — not when the environment's
Stream Governance package is set, and not by USM Agent registration alone.
Confirmed by checking `srcm/v3/clusters` directly against a fresh
Advanced-package environment: zero clusters, indefinitely, until a Kafka
cluster is created in it. Since this project deliberately has no Confluent
Cloud Kafka cluster (the whole point is that the *self-managed* cluster is
what's being governed), `terraform/confluent.tf` creates one minimal, unused
Basic cluster purely to trigger Schema Registry provisioning — a real,
non-obvious prerequisite for anyone trying to do a "zero Confluent Cloud
Kafka cluster" USM setup.

## What wasn't independently confirmed

Whether the CDC connector's **topic** (not just its schemas) surfaces in
Confluent Cloud's Stream Catalog/Console couldn't be verified from this
session's tooling — there's no `confluent usm kafka topic list`-style CLI
command, and no documented REST endpoint for browsing a self-managed
cluster's catalog entries outside the Console UI. The schema-forwarding
result above is independently confirmed via a real API call; the topic-level
catalog view would need someone with Console access to check directly.

## Cost

Stream Governance **Advanced** (~$1/hour per environment, self-serve — not
sales-gated), PrivateLink hourly charges on both the Confluent Cloud and
Azure sides, and one `Standard_E4s_v5` VM. All torn down at the end of this
project — see `scripts/teardown-checklist.sh` for the order that matters
(USM deregistration **before** `terraform destroy`, since USM registrations
aren't Terraform-managed and would otherwise be orphaned in the org).

## Limitations

- Single-node Confluent Platform cluster (no HA) — proves the mechanism, not
  a production topology.
- An Azure VM stands in for "on-prem" — genuinely private-network PrivateLink
  connectivity is real, but it's not an actual disconnected data center.
- USM cluster/connect-cluster registration is CLI-only and requires an
  interactive `confluent login` session — the Cloud API key that drives every
  other piece of this repo via Terraform does not work for this specific
  step, as of this writing.
- No SSL/RBAC configured (Ansible inventory) — lab-demo scope only.

## License

MIT — see [LICENSE](LICENSE).

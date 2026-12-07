# hybrid-stream-governance

**Your data stays on-prem. Your governance doesn't have to.** A runnable example of
cataloging a **self-managed Kafka cluster** from **Confluent Cloud** with Confluent's
Unified Stream Manager (USM) over ingress PrivateLink. A CDC connector aware only of the
local cluster still gets its topics and schemas into the Cloud catalog.

📝 Write-up: **https://ohad-israeli.github.io/projects/hybrid-stream-governance**

## What this demonstrates

- **Two routes, one console.** Schemas reach Confluent Cloud through Schema Registry
  `FORWARD` mode. Topic, connector and health metadata reach it through the USM Agent.
- **No manual registration.** A Debezium SQL Server connector run against the local Connect
  worker only produced schema subjects in Cloud's Schema Registry and topics in its catalog.
- **Private path.** The Agent reaches Confluent Cloud over ingress PrivateLink.

```
SQL Server ─► Debezium ─► self-managed Kafka + Schema Registry ─┬─ FORWARD mode ──► Cloud Schema Registry
                          (Azure VM standing in for on-prem)    └─ USM Agent ─────► Cloud Stream Catalog
                                                                     (both over PrivateLink)
```

## Quick start

You need Terraform, Ansible with the `confluent.platform` collection, the Confluent CLI, an
Azure subscription and a Confluent Cloud org with a Cloud API key.

```bash
cd terraform && terraform init && terraform apply   # TF_VAR_confluent_cloud_api_key/_secret, TF_VAR_my_ip_cidr
../scripts/deploy-cp.sh                             # Kafka, Schema Registry, Connect, USM Agent via Ansible
../scripts/enable-sr-forward.sh <cp-node-ip>
confluent login                                     # USM registration needs an interactive session
../scripts/register-usm.sh register <environment-id> <cp-node-ip>
curl -X POST -H 'Content-Type: application/json' \
  --data @../connectors/source-sqlserver-local.json http://<cp-node-ip>:8083/connectors
```

Then list the subjects on the environment's Schema Registry and look for the connector's
topic in the Stream Catalog.

## The key idea

Configuring the Schema Registry's USM extension does not turn forwarding on. Set the global
mode to `FORWARD`:

```bash
curl -X PUT -H 'Content-Type: application/vnd.schemaregistry.v1+json' \
  --data '{"mode":"FORWARD"}' 'http://localhost:8081/mode/:.__GLOBAL:'
```

Also point the USM Agent's `ccloud_endpoint` at the access point's PrivateLink URL, not
`api.confluent.cloud`. `deploy-cp.sh` derives it from the `private_dns_zone` Terraform output.

## What's where

| Path | Purpose |
|------|---------|
| `terraform/` | Confluent environment, USM service account, ingress PrivateLink, Azure VNet/VM/endpoint |
| `ansible/` | Inventory for single-node KRaft Kafka, Schema Registry, Connect and USM Agent |
| `connectors/` | CDC source setup SQL and the Debezium config pointed at the local cluster |
| `scripts/` | Deploy, enable FORWARD mode, USM register/deregister, teardown order |

## Troubleshooting

- **Schemas stay local** — the registry mode is not `FORWARD`.
- **Console shows no health or metrics** — check the Agent is actually installed
  (`systemctl list-units | grep usm`); registration succeeding does not prove it.
- **Agent requests return `404`** — wrong `ccloud_endpoint` (use the PrivateLink URL).
- **No Cloud Schema Registry** — in our tests it only appeared after the environment had a
  Kafka cluster, so `terraform/` creates one minimal unused cluster.
- **Not tested:** HA, SSL, RBAC. Registration is CLI-only and needs `confluent login`.
  Kafka Connect's own metrics returned `400` in our run; not investigated.

## License

MIT — see [LICENSE](LICENSE).

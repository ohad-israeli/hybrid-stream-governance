#!/usr/bin/env bash
# Full teardown, in the order that actually worked: USM deregistration MUST
# happen before `terraform destroy`, since USM cluster/connect-cluster
# registrations are not Terraform-managed and would otherwise be orphaned in
# the org after the environment they point at is gone.
set -euo pipefail

ENV_ID="${1:?Usage: teardown-checklist.sh <environment-id>}"

echo "1/3 - Deregistering USM clusters (requires an active 'confluent login' session)..."
confluent usm connect list --environment "$ENV_ID"
confluent usm kafka list --environment "$ENV_ID"
echo "  -> deregister each listed ID: confluent usm connect deregister <id> --environment $ENV_ID --force"
echo "  -> then:                      confluent usm kafka deregister <id> --environment $ENV_ID --force"
read -rp "Press enter once deregistration is done (or Ctrl-C to abort)..."

echo "2/3 - terraform destroy..."
cd "$(dirname "$0")/../terraform"
terraform destroy -auto-approve

echo "3/3 - Verifying empty state..."
terraform show
echo "Done. Also confirm independently (no local Terraform state is not proof by itself):"
echo "  az group exists --name <resource-group-name>"
echo "  curl -u \$CC_KEY:\$CC_SECRET https://api.confluent.cloud/org/v2/environments/$ENV_ID   # expect 404"

#!/usr/bin/env bash
# Registers the self-managed Kafka cluster and its Connect cluster with USM.
# Requires an interactive `confluent login` session first (this is CLI/user-
# session-only - the Terraform-managed Cloud API key used everywhere else in
# this repo does NOT work for these commands).
#
# Usage: register-usm.sh register|deregister <environment-id>
set -euo pipefail

ACTION="${1:?Usage: register-usm.sh register|deregister <environment-id> [cp-node-ip] [ssh-key]}"
ENV_ID="${2:?environment id required, e.g. env-xxxxx}"
CP_NODE_IP="${3:-}"
SSH_KEY="${4:-../terraform/.secrets/cp-node-key.pem}"
CLOUD="azure"
REGION="eastus"

if [ "$ACTION" = "register" ]; then
  [ -n "$CP_NODE_IP" ] || { echo "cp-node-ip required for register"; exit 1; }
  KAFKA_CLUSTER_ID=$(ssh -o StrictHostKeyChecking=no -i "$SSH_KEY" "cpadmin@${CP_NODE_IP}" \
    "sudo grep '^cluster.id=' /var/lib/kafka/data/meta.properties | cut -d= -f2")
  echo "Confluent Platform Kafka cluster ID: $KAFKA_CLUSTER_ID"

  USM_KAFKA_ID=$(confluent usm kafka register "$KAFKA_CLUSTER_ID" \
    --name usm-demo-cp-node --cloud "$CLOUD" --region "$REGION" \
    --environment "$ENV_ID" -o json | python3 -c "import json,sys; print(json.load(sys.stdin)['id'])")
  echo "Registered USM Kafka cluster: $USM_KAFKA_ID"

  USM_CONNECT_ID=$(confluent usm connect register connect-cluster \
    --confluent-platform-kafka-cluster "$KAFKA_CLUSTER_ID" --cloud "$CLOUD" --region "$REGION" \
    --environment "$ENV_ID" -o json | python3 -c "import json,sys; print(json.load(sys.stdin)['id'])")
  echo "Registered USM Connect cluster: $USM_CONNECT_ID"
  echo
  echo "Save these IDs - deregister the Connect cluster before the Kafka cluster."

elif [ "$ACTION" = "deregister" ]; then
  echo "Listing registered clusters in $ENV_ID..."
  confluent usm connect list --environment "$ENV_ID"
  confluent usm kafka list --environment "$ENV_ID"
  echo
  echo "Deregister the Connect cluster ID(s) FIRST, then the Kafka cluster ID(s):"
  echo "  confluent usm connect deregister <usmcc-id> --environment $ENV_ID --force"
  echo "  confluent usm kafka deregister <usmkc-id> --environment $ENV_ID --force"
  echo "(Kafka cluster deregistration fails while any Connect cluster is still registered against it.)"
else
  echo "Unknown action: $ACTION (expected register|deregister)"
  exit 1
fi

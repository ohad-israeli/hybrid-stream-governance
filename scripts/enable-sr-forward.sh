#!/usr/bin/env bash
# Configures the on-prem Schema Registry's FORWARD-mode extension (already
# templated into schema-registry.properties by the Ansible role via the
# `unified_stream_manager` inventory vars) and flips its global mode to
# FORWARD so new schema writes proxy to Confluent Cloud's Schema Registry.
#
# Real gotcha found: the mode-set endpoint needs the special QualifiedSubject
# syntax for the global context - plain "/mode" or "/mode/__GLOBAL" both fail.
set -euo pipefail

CP_NODE_IP="${1:?Usage: enable-sr-forward.sh <cp-node-ip>}"
SSH_KEY="${2:-../terraform/.secrets/cp-node-key.pem}"

run() { ssh -o StrictHostKeyChecking=no -i "$SSH_KEY" "cpadmin@${CP_NODE_IP}" "$1"; }

echo "Current mode:"
run "curl -s http://localhost:8081/mode"
echo

echo "Setting global mode to FORWARD..."
run "curl -s -X PUT -H 'Content-Type: application/vnd.schemaregistry.v1+json' --data '{\"mode\":\"FORWARD\"}' 'http://localhost:8081/mode/:.__GLOBAL:'"
echo

echo "Confirmed mode:"
run "curl -s http://localhost:8081/mode"
echo

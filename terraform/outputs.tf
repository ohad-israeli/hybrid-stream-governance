output "cp_node_public_ip" {
  value = azurerm_public_ip.cp.ip_address
}

output "cp_node_private_ip" {
  value = azurerm_network_interface.cp.private_ip_address
}

output "environment_id" {
  value = confluent_environment.usm_demo.id
}

output "usm_agent_service_account_id" {
  value = confluent_service_account.usm_agent.id
}

output "usm_agent_cloud_api_key" {
  value     = confluent_api_key.usm_agent_cloud.id
  sensitive = true
}

output "usm_agent_cloud_api_secret" {
  value     = confluent_api_key.usm_agent_cloud.secret
  sensitive = true
}

output "usm_agent_sr_api_key" {
  value     = confluent_api_key.usm_agent_sr.id
  sensitive = true
}

output "usm_agent_sr_api_secret" {
  value     = confluent_api_key.usm_agent_sr.secret
  sensitive = true
}

output "schema_registry_rest_endpoint" {
  value = data.confluent_schema_registry_cluster.sr.rest_endpoint
}

output "kafka_trigger_cluster_id" {
  value       = confluent_kafka_cluster.trigger.id
  description = "The minimal, unused Basic cluster created only to trigger SR provisioning."
}

output "private_dns_zone" {
  value = azurerm_private_dns_zone.usm.name
}

output "ssh_private_key_path" {
  value = local_file.cp_private_key.filename
}

output "ssh_command" {
  value = "ssh -i ${local_file.cp_private_key.filename} ${var.admin_username}@${azurerm_public_ip.cp.ip_address}"
}

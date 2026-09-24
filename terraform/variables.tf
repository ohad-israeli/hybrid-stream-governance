variable "confluent_cloud_api_key" {
  description = "Confluent Cloud org-level Cloud API key (Terraform provider auth only; USM CLI registration needs a separate interactive `confluent login`)."
  type        = string
  sensitive   = true
}

variable "confluent_cloud_api_secret" {
  type      = string
  sensitive = true
}

variable "prefix" {
  description = "Short prefix for all resource names."
  type        = string
  default     = "usmdemo"
}

variable "azure_location" {
  description = "Azure region. Must match the Confluent Cloud environment's region for USM ingress PrivateLink (no cross-region access points)."
  type        = string
  default     = "eastus"
}

variable "confluent_region" {
  description = "Confluent Cloud region string for the ingress PrivateLink gateway (Confluent's naming, e.g. \"centralus\"/\"eastus\" for Azure)."
  type        = string
  default     = "eastus"
}

variable "vm_size" {
  description = "Azure VM size for the self-managed CP node (Kafka + SR + Connect + USM Agent + a SQL Server container, single node). Esv5 family chosen over Dsv5 because this subscription's DSv5 quota was already exhausted by other workloads; Esv5 also has more RAM per vCPU, which this box needs."
  type        = string
  default     = "Standard_E4s_v5"
}

variable "admin_username" {
  type    = string
  default = "cpadmin"
}

variable "my_ip_cidr" {
  description = "Your own public IP in CIDR form, for the NSG SSH allow rule. Set explicitly — do not default to 0.0.0.0/0."
  type        = string
}

variable "owner_email" {
  type    = string
  default = "demo@example.com"
}

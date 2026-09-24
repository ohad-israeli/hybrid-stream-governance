# ==============================================================================
# Azure side: resource group, VNet, one RHEL 9 VM running the self-managed
# Confluent Platform cluster (Kafka + Schema Registry + Connect + USM Agent) plus
# a SQL Server container for the CDC source - standing in for an on-prem/private-
# cloud deployment - and the ingress PrivateLink chain (Private Endpoint -> Private
# DNS Zone) that connects it to Confluent Cloud's USM ingress gateway (confluent.tf).
#
# Chain: confluent_gateway (confluent.tf) -> azurerm_private_endpoint (here,
# connects via alias) -> confluent_access_point (confluent.tf, references this
# endpoint's id) -> azurerm_private_dns_zone (here, references the access point's
# exported dns_domain). Terraform resolves this as one dependency graph in a
# single apply - no manual two-pass needed, unlike the AWS egress pattern's
# fiddlier sequencing in flink-private-api-enrichment.
# ==============================================================================

resource "random_id" "suffix" {
  byte_length = 3
}

locals {
  tags = {
    owner_email = var.owner_email
    project     = "hybrid-stream-governance"
  }
}

resource "azurerm_resource_group" "this" {
  name     = "${var.prefix}-rg"
  location = var.azure_location
  tags     = local.tags
}

resource "azurerm_virtual_network" "this" {
  name                = "${var.prefix}-vnet"
  address_space       = ["10.42.0.0/16"]
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  tags                = local.tags
}

resource "azurerm_subnet" "cp" {
  name                 = "${var.prefix}-cp-subnet"
  resource_group_name  = azurerm_resource_group.this.name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = ["10.42.1.0/24"]

  # Azure requires Private Endpoint subnets to explicitly allow it (network
  # policies otherwise block private endpoints in the subnet).
  private_endpoint_network_policies = "Disabled"
}

# --- Networking: public IP for SSH (Ansible needs to reach the box) + NSG ------
resource "azurerm_public_ip" "cp" {
  name                = "${var.prefix}-cp-pip"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  allocation_method   = "Static"
  sku                 = "Standard"
  tags                = local.tags
}

resource "azurerm_network_security_group" "cp" {
  name                = "${var.prefix}-cp-nsg"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name

  security_rule {
    name                       = "ssh-from-me"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "22"
    source_address_prefix      = var.my_ip_cidr
    destination_address_prefix = "*"
  }

  # Kafka/Connect/SR ports - internal (VNet) only, for the Debezium/verify scripts
  # and for our own curl checks; not exposed publicly.
  security_rule {
    name                       = "cp-ports-internal"
    priority                   = 110
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_ranges    = ["9092", "8081", "8083"]
    source_address_prefix      = "10.42.0.0/16"
    destination_address_prefix = "*"
  }

  # PrivateLink endpoint's required inbound ports from the VNet CIDR.
  security_rule {
    name                       = "privatelink-inbound"
    priority                   = 120
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_ranges    = ["80", "443"]
    source_address_prefix      = "10.42.0.0/16"
    destination_address_prefix = "*"
  }

  tags = local.tags
}

resource "azurerm_network_interface" "cp" {
  name                = "${var.prefix}-cp-nic"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name

  ip_configuration {
    name                          = "internal"
    subnet_id                     = azurerm_subnet.cp.id
    private_ip_address_allocation = "Dynamic"
    public_ip_address_id          = azurerm_public_ip.cp.id
  }
  tags = local.tags
}

resource "azurerm_network_interface_security_group_association" "cp" {
  network_interface_id     = azurerm_network_interface.cp.id
  network_security_group_id = azurerm_network_security_group.cp.id
}

resource "tls_private_key" "cp" {
  algorithm = "RSA"
  rsa_bits  = 4096
}

resource "local_file" "cp_private_key" {
  filename        = "${path.module}/.secrets/cp-node-key.pem"
  content         = tls_private_key.cp.private_key_pem
  file_permission = "0600"
}

# --- The self-managed CP node ---------------------------------------------------
# RHEL 9 required by the USM Agent (cannot run on RHEL 8). "9-lvm-gen2" is the
# rolling latest-RHEL-9.x Gen2 SKU (confirmed available via
# `az vm image list-skus --publisher RedHat --offer RHEL --location eastus`) -
# no separate Red Hat subscription needed, PAYG licensing is baked into compute cost.
resource "azurerm_linux_virtual_machine" "cp_node" {
  name                = "${var.prefix}-cp-node"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  size                = var.vm_size
  admin_username      = var.admin_username
  network_interface_ids = [azurerm_network_interface.cp.id]

  admin_ssh_key {
    username   = var.admin_username
    public_key = tls_private_key.cp.public_key_openssh
  }

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "Premium_LRS"
    disk_size_gb          = 128
  }

  source_image_reference {
    publisher = "RedHat"
    offer     = "RHEL"
    sku       = "9-lvm-gen2"
    version   = "latest"
  }

  tags = local.tags
}

# --- Ingress PrivateLink: Private Endpoint --------------------------------------
# Connects to Confluent's Private Link Service by ALIAS (cross-tenant, manual
# connection - Confluent's side auto-approves via the confluent_access_point
# resource, not via Azure's own connection-approval workflow).
resource "azurerm_private_endpoint" "usm" {
  name                = "${var.prefix}-usm-pe"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  subnet_id           = azurerm_subnet.cp.id

  private_service_connection {
    name                              = "${var.prefix}-usm-psc"
    is_manual_connection              = true
    private_connection_resource_alias = confluent_gateway.usm_ingress.azure_ingress_private_link_gateway[0].private_link_service_alias
    request_message                   = "hybrid-stream-governance USM demo"
  }

  tags = local.tags
}

# --- Private DNS zone + wildcard record -----------------------------------------
# Zone name comes from the access point's own exported dns_domain - Terraform
# resolves the create-order automatically (gateway -> private endpoint ->
# access point -> this zone), no manual two-pass apply needed.
resource "azurerm_private_dns_zone" "usm" {
  name                = confluent_access_point.usm_ingress.azure_ingress_private_link_endpoint[0].dns_domain
  resource_group_name = azurerm_resource_group.this.name
  tags                = local.tags
}

resource "azurerm_private_dns_zone_virtual_network_link" "usm" {
  name                  = "${var.prefix}-usm-dns-link"
  resource_group_name  = azurerm_resource_group.this.name
  private_dns_zone_name = azurerm_private_dns_zone.usm.name
  virtual_network_id    = azurerm_virtual_network.this.id
}

resource "azurerm_private_dns_a_record" "usm_wildcard" {
  name                = "*"
  zone_name           = azurerm_private_dns_zone.usm.name
  resource_group_name = azurerm_resource_group.this.name
  ttl                 = 60
  records             = [azurerm_private_endpoint.usm.private_service_connection[0].private_ip_address]
}

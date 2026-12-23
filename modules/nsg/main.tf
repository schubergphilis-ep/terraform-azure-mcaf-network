locals {
  # Rules are keyed by name. When two rules have the same name, the one from the set with the higher
  # precedence replaces the other. Precedence, highest first: security_rules, default_rules, Bastion rules.
  # Bastion's Internet rule gets azure_bastion_source_ip_prefixes before the merge. A rule with the same
  # name from a higher set replaces it, so that rule then wins the precedence.
  bastion_rules = {
    for name, rule in var.azure_bastion_security_rules : name => (
      name == "Allow-Https-in-from-Internet" ? merge(rule, {
        source_address_prefixes = var.azure_bastion_source_ip_prefixes
      }) : rule
    )
  }

  rules = merge(
    var.subnet_name == "AzureBastionSubnet" ? local.bastion_rules : {},
    var.include_default_rules ? var.default_rules : {},
    var.security_rules,
  )
}

# The rules are inline, so the group and its rules reach Azure in one request. A policy that
# refuses a group without a given rule, such as a deny-any rule, then sees that rule on create.
# Terraform owns the whole rule list: a rule added to the group outside this module is removed
# on the next apply. Azure takes timeouts per group, not per rule, so a rule's `timeouts` is ignored.
resource "azurerm_network_security_group" "this" {
  name                = var.name
  location            = var.location
  resource_group_name = var.resource_group_name

  dynamic "security_rule" {
    for_each = local.rules

    content {
      name        = security_rule.key
      priority    = security_rule.value.priority
      direction   = security_rule.value.direction
      access      = security_rule.value.access
      protocol    = security_rule.value.protocol
      description = security_rule.value.description

      # Rules take lists only. Azure accepts `*` and tags such as VirtualNetwork in the singular argument
      # alone, and several entries in the plural one alone, so one entry goes to the first and more to the second.
      # An unused singular argument is "" rather than null: Azure returns "", and null shows as a change
      # on every rule whenever any rule changes.
      source_port_range       = length(security_rule.value.source_port_ranges) == 1 ? one(security_rule.value.source_port_ranges) : ""
      source_port_ranges      = length(security_rule.value.source_port_ranges) > 1 ? security_rule.value.source_port_ranges : null
      destination_port_range  = length(security_rule.value.destination_port_ranges) == 1 ? one(security_rule.value.destination_port_ranges) : ""
      destination_port_ranges = length(security_rule.value.destination_port_ranges) > 1 ? security_rule.value.destination_port_ranges : null

      source_address_prefix        = length(security_rule.value.source_address_prefixes) == 1 ? one(security_rule.value.source_address_prefixes) : ""
      source_address_prefixes      = length(security_rule.value.source_address_prefixes) > 1 ? security_rule.value.source_address_prefixes : null
      destination_address_prefix   = length(security_rule.value.destination_address_prefixes) == 1 ? one(security_rule.value.destination_address_prefixes) : ""
      destination_address_prefixes = length(security_rule.value.destination_address_prefixes) > 1 ? security_rule.value.destination_address_prefixes : null

      source_application_security_group_ids      = security_rule.value.source_application_security_group_ids
      destination_application_security_group_ids = security_rule.value.destination_application_security_group_ids
    }
  }

  tags = var.tags
}

# Up to v3.0.0 every rule was a separate azurerm_network_security_rule. Forget those without deleting
# them: the inline rules above have the same names and settings, so the first plan after upgrading is empty.
removed {
  from = azurerm_network_security_rule.this

  lifecycle {
    destroy = false
  }
}

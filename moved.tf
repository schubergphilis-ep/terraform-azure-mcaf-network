# The shared group moved into ./modules/nsg. Unlike the per-subnet resources it can be moved here,
# because the module is called at most once.
moved {
  from = azurerm_network_security_group.this
  to   = module.nsg[0].azurerm_network_security_group.this
}

# The rules of v2.x are inline in their group now. Forget the old rule resources without deleting them.
removed {
  from = azurerm_network_security_rule.default

  lifecycle {
    destroy = false
  }
}

removed {
  from = azurerm_network_security_rule.simple

  lifecycle {
    destroy = false
  }
}

removed {
  from = azurerm_network_security_rule.additional

  lifecycle {
    destroy = false
  }
}

removed {
  from = azurerm_network_security_rule.azbastion

  lifecycle {
    destroy = false
  }
}

mock_provider "azurerm" {}

variables {
  resource_group_name = "example-rsg"

  vnet_name          = "my-vnet"
  vnet_address_space = ["10.0.0.0/8"]

  natgateway = {
    name = "my-nat-gw"
  }

  subnets = {
    "CoreSubnet" = {
      address_prefixes                  = ["100.0.1.0/24"]
      default_outbound_access_enabled   = false
      delegate_to                       = "Microsoft.ContainerInstance/containerGroups"
      private_endpoint_network_policies = "NetworkSecurityGroupEnabled"
    }
  }

  private_dns = {
    "keyvault" = {
      zone_name = "privatelink.vaultcore.azure.net"
    }
  }

  location = "eastus"

  tags = {
    Environment = "Production"
  }
}

run "plan" {
  command = plan

  assert {
    condition     = module.nsg[0].name == "my-vnet-nsg" && contains(module.nsg[0].rule_names, "Deny-Any-Any-Any-In")
    error_message = "the shared group should be named after the vnet and carry the default rules"
  }

  assert {
    condition     = azurerm_virtual_network.this.name == "my-vnet"
    error_message = "Unexpected virtual network name"
  }

  assert {
    condition     = contains(azurerm_virtual_network.this.address_space, "10.0.0.0/8")
    error_message = "Unexpected virtual network address space"
  }

  # Test assertions cannot address child module resources, so this goes through the output instead.
  assert {
    condition     = output.subnets["CoreSubnet"].name == "CoreSubnet"
    error_message = "Unexpected subnet name"
  }
}

# A virtual network with no subnets at all: subnets defaults to {}, so the
# for_each'd subnet module expands to nothing.
run "vnet_only_no_subnets" {
  command = plan

  variables {
    subnets    = {}
    natgateway = null
  }

  assert {
    condition     = azurerm_virtual_network.this.name == "my-vnet"
    error_message = "the virtual network should still be created"
  }

  assert {
    condition     = length(module.subnet) == 0
    error_message = "no subnet module instances should be created"
  }

  assert {
    condition     = length(output.subnets) == 0
    error_message = "the subnets output should be empty"
  }

  assert {
    condition     = length(output.all_subnets) == 0
    error_message = "the all_subnets output should be empty"
  }

  assert {
    condition     = length(module.nsg) == 0
    error_message = "no subnet uses the shared group, so it should not be created"
  }
}

# The four branches of local.subnet_network_security_group. None were covered before the per-subnet
# groups moved into the submodule, so a wrong branch would have gone unnoticed.
run "subnet_owned_nsg_is_created" {
  command = plan

  variables {
    subnets = {
      "AppSubnet" = {
        address_prefixes              = ["100.0.2.0/24"]
        create_network_security_group = true
      }
    }
  }

  assert {
    condition     = output.all_network_security_groups["AppSubnet"].name == "my-vnet-appsubnet-nsg"
    error_message = "A subnet asking for its own group should get one named after the vnet and the key"
  }
}

run "azure_default_nsg_is_created" {
  command = plan

  variables {
    subnets = {
      "DefaultedSubnet" = {
        address_prefixes              = ["100.0.3.0/24"]
        create_network_security_group = true
        network_security_group_config = { azure_default = true }
      }
    }
  }

  assert {
    condition     = output.all_network_security_groups["DefaultedSubnet"].name == "my-vnet-defaultedsubnet-nsg"
    error_message = "azure_default still creates a group, only its rule set differs"
  }
}

run "bastion_gets_its_own_nsg" {
  command = plan

  variables {
    subnets = {
      "AzureBastionSubnet" = {
        address_prefixes = ["100.0.4.0/26"]
      }
    }
  }

  assert {
    condition     = output.all_network_security_groups["AzureBastionSubnet"].name == "my-vnet-azurebastionsubnet-nsg"
    error_message = "Bastion needs its own group regardless of create_network_security_group"
  }
}

run "no_nsg_association_leaves_a_subnet_without_a_group" {
  command = plan

  variables {
    subnets = {
      "SharedSubnet" = { address_prefixes = ["100.0.1.0/24"] }
      "BareSubnet" = {
        address_prefixes   = ["100.0.5.0/24"]
        no_nsg_association = true
      }
    }
  }

  assert {
    condition     = module.subnet["BareSubnet"].network_security_group_id == null
    error_message = "an opted-out subnet should have no group at all"
  }

  assert {
    condition     = module.subnet["SharedSubnet"].network_security_group_id != null && length(module.nsg) == 1
    error_message = "the other subnet should still use the shared group, which is created because it is used"
  }
}

run "no_shared_group_when_every_subnet_opts_out" {
  command = plan

  variables {
    subnets = {
      "BareSubnet" = {
        address_prefixes   = ["100.0.5.0/24"]
        no_nsg_association = true
      }
    }
  }

  assert {
    condition     = length(module.nsg) == 0
    error_message = "a shared group nothing is associated with should not be created"
  }
}

run "no_shared_group_with_only_a_gateway_subnet" {
  command = plan

  variables {
    subnets = {
      "GatewaySubnet" = { address_prefixes = ["100.0.8.0/27"] }
    }
  }

  assert {
    condition     = length(module.nsg) == 0
    error_message = "GatewaySubnet takes no group, so the shared one has no user"
  }
}

run "the_bastion_subnet_is_created_with_its_group_attached" {
  command = plan

  override_resource {
    target          = module.subnet["AzureBastionSubnet"].module.nsg[0].azurerm_network_security_group.this
    override_during = plan
    values = {
      id = "/subscriptions/0000/resourceGroups/example-rsg/providers/Microsoft.Network/networkSecurityGroups/my-vnet-azurebastionsubnet-nsg"
    }
  }

  variables {
    subnets = {
      "AzureBastionSubnet" = {
        address_prefixes = ["100.0.4.0/26"]
      }
    }
  }

  # A policy that denies subnets without a group checks the create request, so the group has to be in it.
  assert {
    condition     = module.subnet["AzureBastionSubnet"].network_security_group_id == "/subscriptions/0000/resourceGroups/example-rsg/providers/Microsoft.Network/networkSecurityGroups/my-vnet-azurebastionsubnet-nsg"
    error_message = "the Bastion subnet should be created with its own group, not get it from a later association"
  }
}

run "no_nsg_association_is_honoured_on_the_bastion_subnet" {
  command = plan

  variables {
    subnets = {
      "AzureBastionSubnet" = {
        address_prefixes   = ["100.0.4.0/26"]
        no_nsg_association = true
      }
    }
  }

  assert {
    condition     = module.subnet["AzureBastionSubnet"].network_security_group_id == null && length(output.all_network_security_groups) == 0
    error_message = "Bastion's group should not be created when the subnet opts out"
  }
}

run "reject_no_nsg_association_with_a_group_of_its_own" {
  command = plan

  variables {
    subnets = {
      "OwnSubnet" = {
        address_prefixes              = ["100.0.6.0/24"]
        no_nsg_association            = true
        create_network_security_group = true
      }
    }
  }

  expect_failures = [
    var.subnets,
  ]
}

run "reject_no_nsg_association_with_an_existing_group" {
  command = plan

  variables {
    subnets = {
      "OwnSubnet" = {
        address_prefixes          = ["100.0.6.0/24"]
        no_nsg_association        = true
        network_security_group_id = "/subscriptions/0000/resourceGroups/example-rsg/providers/Microsoft.Network/networkSecurityGroups/existing"
      }
    }
  }

  expect_failures = [
    var.subnets,
  ]
}

run "azure_default_false_still_gets_its_own_group" {
  command = plan

  variables {
    subnets = {
      "OwnSubnet" = {
        address_prefixes              = ["100.0.7.0/24"]
        create_network_security_group = true
        network_security_group_config = { azure_default = false }
      }
    }
  }

  assert {
    condition     = output.all_network_security_groups["OwnSubnet"].name == "my-vnet-ownsubnet-nsg"
    error_message = "create_network_security_group means a group of its own, whatever else network_security_group_config says"
  }
}

run "reject_a_network_security_group_on_the_gateway_subnet" {
  command = plan

  variables {
    subnets = {
      "GatewaySubnet" = {
        address_prefixes              = ["100.0.8.0/27"]
        create_network_security_group = true
      }
    }
  }

  expect_failures = [
    var.subnets,
  ]
}

run "bastion_is_recognised_by_name_not_key" {
  command = plan

  variables {
    subnets = {
      "bastion" = {
        name             = "AzureBastionSubnet"
        address_prefixes = ["100.0.4.0/26"]
      }
    }
  }

  assert {
    condition     = output.all_network_security_groups["bastion"].name == "my-vnet-bastion-nsg"
    error_message = "a subnet named AzureBastionSubnet needs Bastion's own group, whatever key it has"
  }
}

run "the_gateway_subnet_is_recognised_by_name_for_the_nat_gateway" {
  command = plan

  variables {
    subnets = {
      "gw" = {
        name             = "GatewaySubnet"
        address_prefixes = ["100.0.8.0/27"]
      }
      "core" = {
        address_prefixes = ["100.0.1.0/24"]
      }
    }
  }

  assert {
    condition     = keys(azurerm_subnet_nat_gateway_association.this) == ["core"]
    error_message = "a NAT gateway attaches to every subnet but the one named GatewaySubnet"
  }
}

run "a_supplied_public_ip_id_creates_no_public_ip" {
  command = plan

  variables {
    natgateway = {
      name                 = "my-nat-gw"
      public_ip_address_id = "/subscriptions/0000/resourceGroups/rg/providers/Microsoft.Network/publicIPAddresses/mine"
    }
  }

  assert {
    condition     = length(azurerm_public_ip.this) == 0
    error_message = "the public IP passed in is the one used, so none should be created beside it"
  }
}

run "a_zone_without_a_link_is_still_created" {
  command = plan

  variables {
    private_dns = {
      "kv"   = { zone_name = "privatelink.vaultcore.azure.net", zone_link_enabled = false }
      "blob" = { zone_name = "privatelink.blob.core.windows.net" }
    }
  }

  assert {
    condition     = length(azurerm_private_dns_zone.this) == 2 && keys(azurerm_private_dns_zone_virtual_network_link.this) == ["blob"]
    error_message = "zone_link_enabled = false should skip only the link"
  }
}

# Plan-time tests for the module. The azurerm provider is mocked, so no credentials, no
# features block, and no cloud calls are needed:
#   terraform init -backend=false && terraform test
#
# The vnet data sources are overridden per run: the derivation math needs real CIDR shapes,
# which the mock would otherwise invent.

mock_provider "azurerm" {}

variables {
  resource_group_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-rdns-01"
  tags              = { Environment = "tst" }

  virtual_network_ids = [
    "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-rdns-01/providers/Microsoft.Network/virtualNetworks/vnet-ldo-uks-tst-001",
    "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-rdns-01/providers/Microsoft.Network/virtualNetworks/vnet-ldo-uks-tst-002",
  ]
}

run "dedupes_zones_and_meshes_links" {
  command = plan

  # Both vnets share the same /24, so one zone derives and both vnets link to it.
  override_data {
    target = data.azurerm_virtual_network.this
    values = {
      address_space = ["10.111.0.0/24"]
    }
  }

  assert {
    condition     = length(azurerm_private_dns_zone.this) == 1
    error_message = "Identical address spaces should dedupe into one zone."
  }

  assert {
    condition     = contains(keys(azurerm_private_dns_zone.this), "0.111.10.in-addr.arpa")
    error_message = "A /24 should derive its exact reverse zone."
  }

  assert {
    condition     = length(azurerm_private_dns_zone_virtual_network_link.this) == 2
    error_message = "Every vnet should link to every derived zone."
  }

  assert {
    condition     = alltrue([for l in values(azurerm_private_dns_zone_virtual_network_link.this) : l.registration_enabled == false])
    error_message = "Auto-registration must stay off on reverse zone links."
  }
}

run "a_non_octet_cidr_derives_the_classless_dash_zone" {
  command = plan

  variables {
    virtual_network_ids = [
      "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-rdns-01/providers/Microsoft.Network/virtualNetworks/vnet-ldo-uks-tst-001",
    ]
  }

  override_data {
    target = data.azurerm_virtual_network.this
    values = {
      address_space = ["10.114.0.0/22"]
    }
  }

  assert {
    condition     = contains(keys(azurerm_private_dns_zone.this), "0-22.114.10.in-addr.arpa")
    error_message = "A /22 should derive its exact classless dash-form zone by default."
  }
}

run "the_documented_slash26_example_derives_exactly" {
  command = plan

  variables {
    virtual_network_ids = [
      "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-rdns-01/providers/Microsoft.Network/virtualNetworks/vnet-ldo-uks-tst-001",
    ]
  }

  override_data {
    target = data.azurerm_virtual_network.this
    values = {
      address_space = ["192.0.2.128/26"]
    }
  }

  assert {
    condition     = contains(keys(azurerm_private_dns_zone.this), "128-26.2.0.192.in-addr.arpa")
    error_message = "The Azure private reverse DNS documentation example (192.0.2.128/26) should derive 128-26.2.0.192.in-addr.arpa."
  }
}

run "classful_mode_lands_in_the_containing_zone" {
  command = plan

  variables {
    use_classless_zones = false

    virtual_network_ids = [
      "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-rdns-01/providers/Microsoft.Network/virtualNetworks/vnet-ldo-uks-tst-001",
    ]
  }

  override_data {
    target = data.azurerm_virtual_network.this
    values = {
      address_space = ["10.112.0.0/22"]
    }
  }

  expect_failures = [check.wide_containing_zones_are_visible]

  assert {
    condition     = contains(keys(azurerm_private_dns_zone.this), "112.10.in-addr.arpa")
    error_message = "Classful mode should land a /22 in its containing /16 zone."
  }
}

run "rejects_a_non_vnet_id" {
  command = plan

  variables {
    virtual_network_ids = [
      "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Storage/storageAccounts/notavnet",
    ]
  }

  expect_failures = [var.virtual_network_ids]
}

run "rejects_an_empty_list" {
  command = plan

  variables {
    virtual_network_ids = []
  }

  expect_failures = [var.virtual_network_ids]
}

# azurerm 5 links a vnet to a zone by the zone's id, not its name and resource group. The zone ids
# are only known after apply, so this applies against the mocked provider with each zone's id
# overridden (override_during = plan needs Terraform 1.11, above the module's 1.9 floor), and checks
# each link takes the id of its own zone.
run "links_take_their_zone_id" {
  command = apply

  variables {
    virtual_network_ids = [
      "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-rdns-01/providers/Microsoft.Network/virtualNetworks/vnet-ldo-uks-tst-001",
    ]
  }

  override_data {
    target = data.azurerm_virtual_network.this
    values = {
      address_space = ["10.111.0.0/24", "10.112.0.0/24"]
    }
  }

  override_resource {
    target = azurerm_private_dns_zone.this["0.111.10.in-addr.arpa"]
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-rdns-01/providers/Microsoft.Network/privateDnsZones/0.111.10.in-addr.arpa"
    }
  }

  override_resource {
    target = azurerm_private_dns_zone.this["0.112.10.in-addr.arpa"]
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-rdns-01/providers/Microsoft.Network/privateDnsZones/0.112.10.in-addr.arpa"
    }
  }

  assert {
    condition     = azurerm_private_dns_zone_virtual_network_link.this["0.111.10.in-addr.arpa|vnet-ldo-uks-tst-001"].private_dns_zone_id == azurerm_private_dns_zone.this["0.111.10.in-addr.arpa"].id
    error_message = "A vnet link should take its own zone's id as private_dns_zone_id."
  }

  assert {
    condition     = azurerm_private_dns_zone_virtual_network_link.this["0.112.10.in-addr.arpa|vnet-ldo-uks-tst-001"].private_dns_zone_id == azurerm_private_dns_zone.this["0.112.10.in-addr.arpa"].id
    error_message = "Each zone's link should take that zone's id."
  }

  assert {
    condition     = azurerm_private_dns_zone_virtual_network_link.this["0.112.10.in-addr.arpa|vnet-ldo-uks-tst-001"].private_dns_zone_id != azurerm_private_dns_zone.this["0.111.10.in-addr.arpa"].id
    error_message = "A link should never take another zone's id."
  }
}

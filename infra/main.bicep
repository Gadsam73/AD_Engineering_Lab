// AD Engineering Lab - Phases 1 and 5
// Network (VNet, subnet, NSG), Azure Bastion Developer and the domain controllers.
// DC01 starts on Windows Server 2016 (Phase 1). Phase 5 adds DC02 on Windows Server 2025, moves
// the FSMO roles to it and retires DC01 (deployDc01 = false). Each DC comes from
// modules/domainController.bicep: data disk for NTDS/SYSVOL, backup disk, nightly auto-shutdown.
// Secrets live in the Key Vault from keyvault.bicep: the admin password arrives as a Key Vault
// reference, and DC01 reads the DSRM password itself with its managed identity.
// Needs only the Contributor role on the resource group: no role assignments or policies.

targetScope = 'resourceGroup'

@description('Azure region. Must support Bastion Developer, e.g. westeurope, northeurope, germanywestcentral, swedencentral, switzerlandnorth.')
param location string = resourceGroup().location

@description('Short prefix used in resource names.')
@maxLength(10)
param prefix string = 'adlab'

@description('Windows Server image SKU for DC01. Start on 2016 and upgrade to 2025 in a later phase.')
@allowed([
  '2016-datacenter-gensecond'
  '2019-datacenter-gensecond'
  '2022-datacenter-g2'
  '2025-datacenter-g2'
])
param dc01OsSku string = '2016-datacenter-gensecond'

@description('VM size for the domain controllers.')
param vmSize string = 'Standard_B2s'

@description('Local administrator name. Becomes the first Domain Admin after promotion.')
param adminUsername string = 'labadmin'

@description('Local administrator password. Passed as a Key Vault reference by Deploy-ADLab.ps1; never stored in the repo.')
@secure()
param adminPassword string

@description('Name of the lab Key Vault (output of keyvault.bicep). DC01 gets read access to its secrets.')
param keyVaultName string

@description('Address space of the lab VNet.')
param vnetAddressPrefix string = '10.0.0.0/16'

@description('Tier 0 subnet (domain controllers).')
param tier0SubnetPrefix string = '10.0.1.0/24'

@description('Static private IP of DC01. Clients use it for DNS, so it must never change.')
param dc01PrivateIp string = '10.0.1.4'

@description('Set to true only after DC01 is promoted: the VNet then hands out DC01 as its DNS server.')
param useDcDns bool = false

@description('Deploy DC01. Set to false after Phase 5 retires it (resources are removed by the upgrade script).')
param deployDc01 bool = true

@description('Deploy DC02, the Windows Server 2025 domain controller added in Phase 5.')
param deployDc02 bool = false

@description('Windows Server image SKU for DC02.')
@allowed([
  '2019-datacenter-gensecond'
  '2022-datacenter-g2'
  '2025-datacenter-g2'
])
param dc02OsSku string = '2025-datacenter-g2'

@description('Static private IP of DC02.')
param dc02PrivateIp string = '10.0.1.5'

@description('DNS servers for the VNet. Overrides useDcDns when not empty (Phase 5 sets DC01 and DC02, then DC02 only).')
param dnsServers array = []

@description('Size of each DC\'s system state backup disk (LUN 1). 0 leaves it out.')
@minValue(0)
param backupDiskSizeGB int = 32

@description('Daily auto-shutdown time, HHmm.')
param shutdownTime string = '2300'

@description('Time zone for the auto-shutdown schedule (Windows time zone ID).')
param shutdownTimeZone string = 'Central European Standard Time'

param tags object = {
  project: 'AD_Engineering_Lab'
  environment: 'lab'
}

var vnetDnsServers = !empty(dnsServers) ? dnsServers : (useDcDns ? [ dc01PrivateIp ] : [])

// No inbound rule from the Internet: the default NSG rules deny it.
// Admin access is through Azure Bastion Developer only. No public IPs anywhere.
resource nsgTier0 'Microsoft.Network/networkSecurityGroups@2024-05-01' = {
  name: 'nsg-${prefix}-tier0'
  location: location
  tags: tags
  properties: {
    securityRules: []
  }
}

resource vnet 'Microsoft.Network/virtualNetworks@2024-05-01' = {
  name: 'vnet-${prefix}'
  location: location
  tags: tags
  properties: {
    addressSpace: {
      addressPrefixes: [
        vnetAddressPrefix
      ]
    }
    // Before promotion DC01 needs Azure DNS to install roles; afterwards every VM must use the DCs.
    dhcpOptions: {
      dnsServers: vnetDnsServers
    }
    subnets: [
      {
        name: 'snet-tier0'
        properties: {
          addressPrefix: tier0SubnetPrefix
          // Explicit: the DCs need outbound access for Windows Update, activation and Key Vault.
          defaultOutboundAccess: true
          networkSecurityGroup: {
            id: nsgTier0.id
          }
        }
      }
    ]
  }
}

// Bastion Developer: free, shared pool, no AzureBastionSubnet and no public IP needed.
// One RDP session at a time, browser only.
resource bastion 'Microsoft.Network/bastionHosts@2024-05-01' = {
  name: 'bas-${prefix}'
  location: location
  tags: tags
  sku: {
    name: 'Developer'
  }
  properties: {
    virtualNetwork: {
      id: vnet.id
    }
  }
}

module dc01 'modules/domainController.bicep' = if (deployDc01) {
  name: 'dc-DC01'
  params: {
    name: 'DC01'
    location: location
    subnetId: vnet.properties.subnets[0].id
    privateIp: dc01PrivateIp
    osSku: dc01OsSku
    vmSize: vmSize
    adminUsername: adminUsername
    adminPassword: adminPassword
    backupDiskSizeGB: backupDiskSizeGB
    shutdownTime: shutdownTime
    shutdownTimeZone: shutdownTimeZone
    tags: tags
  }
}

module dc02 'modules/domainController.bicep' = if (deployDc02) {
  name: 'dc-DC02'
  params: {
    name: 'DC02'
    location: location
    subnetId: vnet.properties.subnets[0].id
    privateIp: dc02PrivateIp
    osSku: dc02OsSku
    vmSize: vmSize
    adminUsername: adminUsername
    adminPassword: adminPassword
    backupDiskSizeGB: backupDiskSizeGB
    shutdownTime: shutdownTime
    shutdownTimeZone: shutdownTimeZone
    tags: tags
  }
}

resource vault 'Microsoft.KeyVault/vaults@2023-07-01' existing = {
  name: keyVaultName
}

// Read-only: each DC can get secrets, nothing else.
var secretsGet = {
  secrets: [
    'get'
  ]
}
var dc01Policy = deployDc01 ? [
  {
    tenantId: subscription().tenantId
    objectId: dc01!.outputs.principalId
    permissions: secretsGet
  }
] : []
var dc02Policy = deployDc02 ? [
  {
    tenantId: subscription().tenantId
    objectId: dc02!.outputs.principalId
    permissions: secretsGet
  }
] : []

// 'add' merges these entries into the vault's access policies. Contributor can do this;
// it is not an Azure role assignment.
resource dcVaultAccess 'Microsoft.KeyVault/vaults/accessPolicies@2023-07-01' = if (deployDc01 || deployDc02) {
  parent: vault
  name: 'add'
  properties: {
    accessPolicies: concat(dc01Policy, dc02Policy)
  }
}

output domainControllers array = concat(deployDc01 ? [ 'DC01' ] : [], deployDc02 ? [ 'DC02' ] : [])
output vnetDnsServers array = vnetDnsServers
output bastionName string = bastion.name

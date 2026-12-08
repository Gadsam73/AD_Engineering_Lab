// AD Engineering Lab - Phase 1
// Network (VNet, subnet, NSG), Azure Bastion Developer and the first domain controller (DC01),
// with a data disk for NTDS/SYSVOL and a nightly auto-shutdown.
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

@description('VM size for DC01.')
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

@description('Daily auto-shutdown time, HHmm.')
param shutdownTime string = '2300'

@description('Time zone for the auto-shutdown schedule (Windows time zone ID).')
param shutdownTimeZone string = 'Central European Standard Time'

param tags object = {
  project: 'AD_Engineering_Lab'
  environment: 'lab'
}

var dc01Name = 'DC01'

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
    // Before promotion DC01 needs Azure DNS to install roles; afterwards every VM must use DC01.
    dhcpOptions: {
      dnsServers: useDcDns ? [ dc01PrivateIp ] : []
    }
    subnets: [
      {
        name: 'snet-tier0'
        properties: {
          addressPrefix: tier0SubnetPrefix
          // Explicit: DC01 needs outbound access for Windows Update, activation and Key Vault.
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

resource dc01Nic 'Microsoft.Network/networkInterfaces@2024-05-01' = {
  name: 'nic-${dc01Name}'
  location: location
  tags: tags
  properties: {
    ipConfigurations: [
      {
        name: 'ipconfig1'
        properties: {
          subnet: {
            id: vnet.properties.subnets[0].id
          }
          // Static in Azure, DHCP inside Windows: never set a static IP in the guest OS on Azure.
          privateIPAllocationMethod: 'Static'
          privateIPAddress: dc01PrivateIp
        }
      }
    ]
  }
}

resource dc01 'Microsoft.Compute/virtualMachines@2024-07-01' = {
  name: dc01Name
  location: location
  tags: union(tags, { role: 'domain-controller', tier: '0' })
  // Managed identity: DC01 reads the DSRM password from Key Vault without any secret in a script.
  identity: {
    type: 'SystemAssigned'
  }
  properties: {
    hardwareProfile: {
      vmSize: vmSize
    }
    securityProfile: {
      securityType: 'TrustedLaunch'
      uefiSettings: {
        secureBootEnabled: true
        vTpmEnabled: true
      }
    }
    osProfile: {
      computerName: dc01Name
      adminUsername: adminUsername
      adminPassword: adminPassword
      windowsConfiguration: {
        enableAutomaticUpdates: true
        provisionVMAgent: true
        timeZone: shutdownTimeZone
      }
    }
    storageProfile: {
      imageReference: {
        publisher: 'MicrosoftWindowsServer'
        offer: 'WindowsServer'
        sku: dc01OsSku
        version: 'latest'
      }
      osDisk: {
        name: 'disk-${dc01Name}-os'
        createOption: 'FromImage'
        managedDisk: {
          storageAccountType: 'StandardSSD_LRS'
        }
      }
      dataDisks: [
        {
          lun: 0
          name: 'disk-${dc01Name}-ntds'
          createOption: 'Empty'
          diskSizeGB: 32
          // Microsoft guidance: host caching None for the disk holding NTDS.dit and SYSVOL.
          caching: 'None'
          managedDisk: {
            storageAccountType: 'StandardSSD_LRS'
          }
        }
      ]
    }
    networkProfile: {
      networkInterfaces: [
        {
          id: dc01Nic.id
        }
      ]
    }
    diagnosticsProfile: {
      bootDiagnostics: {
        enabled: true
      }
    }
  }
}

// The name format is required by Azure for VM auto-shutdown.
resource dc01Shutdown 'Microsoft.DevTestLab/schedules@2018-09-15' = {
  name: 'shutdown-computevm-${dc01Name}'
  location: location
  tags: tags
  properties: {
    status: 'Enabled'
    taskType: 'ComputeVmShutdownTask'
    dailyRecurrence: {
      time: shutdownTime
    }
    timeZoneId: shutdownTimeZone
    targetResourceId: dc01.id
    notificationSettings: {
      status: 'Disabled'
    }
  }
}

resource vault 'Microsoft.KeyVault/vaults@2023-07-01' existing = {
  name: keyVaultName
}

// 'add' merges this entry into the vault's access policies. Contributor can do this;
// it is not an Azure role assignment. Read-only: DC01 can get secrets, nothing else.
resource dc01VaultAccess 'Microsoft.KeyVault/vaults/accessPolicies@2023-07-01' = {
  parent: vault
  name: 'add'
  properties: {
    accessPolicies: [
      {
        tenantId: subscription().tenantId
        objectId: dc01.identity.principalId
        permissions: {
          secrets: [
            'get'
          ]
        }
      }
    ]
  }
}

output dc01Name string = dc01.name
output dc01PrivateIp string = dc01PrivateIp
output vnetDnsServers array = vnet.properties.dhcpOptions.dnsServers
output bastionName string = bastion.name

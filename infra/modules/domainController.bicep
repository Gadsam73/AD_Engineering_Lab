// One lab domain controller: NIC with a static IP, a Trusted Launch VM with a managed identity,
// an NTDS/SYSVOL data disk (LUN 0, caching None), a backup disk for system state (LUN 1) and a
// nightly auto-shutdown. Used by main.bicep for DC01 (Windows Server 2016) and DC02 (2025).
// Resource names match the Phase 1 names, so moving DC01 into this module changes nothing.

@description('Computer and resource name, e.g. DC01.')
@maxLength(15)
param name string

param location string

@description('Subnet the NIC joins.')
param subnetId string

@description('Static private IP. Clients use it for DNS, so it must never change.')
param privateIp string

@description('Windows Server image SKU (Gen2 images only, for Trusted Launch).')
@allowed([
  '2016-datacenter-gensecond'
  '2019-datacenter-gensecond'
  '2022-datacenter-g2'
  '2025-datacenter-g2'
])
param osSku string

param vmSize string = 'Standard_B2s'

param adminUsername string

@secure()
param adminPassword string

@description('Size of the system state backup disk (LUN 1). 0 leaves it out.')
@minValue(0)
param backupDiskSizeGB int = 32

param shutdownTime string = '2300'

param shutdownTimeZone string = 'Central European Standard Time'

param tags object = {}

var ntdsDisk = {
  lun: 0
  name: 'disk-${name}-ntds'
  createOption: 'Empty'
  diskSizeGB: 32
  // Microsoft guidance: host caching None for the disk holding NTDS.dit and SYSVOL.
  caching: 'None'
  deleteOption: 'Delete'
  managedDisk: {
    storageAccountType: 'StandardSSD_LRS'
  }
}

// Separate from the NTDS disk: wbadmin cannot write a system state backup to a critical volume.
var backupDisk = {
  lun: 1
  name: 'disk-${name}-backup'
  createOption: 'Empty'
  diskSizeGB: backupDiskSizeGB
  caching: 'None'
  deleteOption: 'Delete'
  managedDisk: {
    storageAccountType: 'StandardSSD_LRS'
  }
}

resource nic 'Microsoft.Network/networkInterfaces@2024-05-01' = {
  name: 'nic-${name}'
  location: location
  tags: tags
  properties: {
    ipConfigurations: [
      {
        name: 'ipconfig1'
        properties: {
          subnet: {
            id: subnetId
          }
          // Static in Azure, DHCP inside Windows: never set a static IP in the guest OS on Azure.
          privateIPAllocationMethod: 'Static'
          privateIPAddress: privateIp
        }
      }
    ]
  }
}

resource vm 'Microsoft.Compute/virtualMachines@2024-07-01' = {
  name: name
  location: location
  tags: union(tags, { role: 'domain-controller', tier: '0' })
  // Managed identity: the DC reads its secrets from Key Vault without any secret in a script.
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
      computerName: name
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
        sku: osSku
        version: 'latest'
      }
      osDisk: {
        name: 'disk-${name}-os'
        createOption: 'FromImage'
        // Removing a retired DC with 'az vm delete' also removes its disks and NIC.
        deleteOption: 'Delete'
        managedDisk: {
          storageAccountType: 'StandardSSD_LRS'
        }
      }
      dataDisks: backupDiskSizeGB > 0 ? [ ntdsDisk, backupDisk ] : [ ntdsDisk ]
    }
    networkProfile: {
      networkInterfaces: [
        {
          id: nic.id
          properties: {
            deleteOption: 'Delete'
          }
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
resource shutdown 'Microsoft.DevTestLab/schedules@2018-09-15' = {
  name: 'shutdown-computevm-${name}'
  location: location
  tags: tags
  properties: {
    status: 'Enabled'
    taskType: 'ComputeVmShutdownTask'
    dailyRecurrence: {
      time: shutdownTime
    }
    timeZoneId: shutdownTimeZone
    targetResourceId: vm.id
    notificationSettings: {
      status: 'Disabled'
    }
  }
}

output name string = vm.name
output privateIp string = privateIp
output principalId string = vm.identity.principalId

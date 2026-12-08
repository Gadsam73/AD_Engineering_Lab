// AD Engineering Lab - Key Vault for lab secrets (local admin and DSRM passwords).
// Uses the access policy permission model: with only the Contributor role you can manage access
// policies, but you cannot create the role assignments the RBAC model needs.
//
// Note: redeploying this file resets the vault's access policies to the list below.
// main.bicep adds DC01's policy again on every run, so always deploy both, in this order.

targetScope = 'resourceGroup'

param location string = resourceGroup().location

@description('Short prefix used in resource names.')
@maxLength(10)
param prefix string = 'adlab'

@description('Object ID of the person or identity that deploys the lab (az ad signed-in-user show --query id).')
param deployerObjectId string

@description('Days a deleted vault or secret is kept before it is purged (7 to 90).')
@minValue(7)
@maxValue(90)
param softDeleteRetentionInDays int = 7

param tags object = {
  project: 'AD_Engineering_Lab'
  environment: 'lab'
}

// Globally unique, at most 24 characters: 'kv-adlab-' + 13 characters.
var vaultName = 'kv-${prefix}-${uniqueString(resourceGroup().id)}'

resource vault 'Microsoft.KeyVault/vaults@2023-07-01' = {
  name: vaultName
  location: location
  tags: tags
  properties: {
    tenantId: subscription().tenantId
    sku: {
      family: 'A'
      name: 'standard'
    }
    enableRbacAuthorization: false
    // Lets ARM read secrets for Key Vault references in parameter files (needs .../vaults/deploy/action,
    // which Contributor has).
    enabledForTemplateDeployment: true
    enabledForDeployment: false
    enabledForDiskEncryption: false
    enableSoftDelete: true
    softDeleteRetentionInDays: softDeleteRetentionInDays
    // Purge protection stays off so you can tear the lab down and rebuild it. Turn it on in production.
    publicNetworkAccess: 'Enabled'
    accessPolicies: [
      {
        tenantId: subscription().tenantId
        objectId: deployerObjectId
        permissions: {
          secrets: [
            'get'
            'list'
            'set'
            'delete'
            'recover'
          ]
        }
      }
    ]
  }
}

output keyVaultName string = vault.name
output keyVaultId string = vault.id
output keyVaultUri string = vault.properties.vaultUri

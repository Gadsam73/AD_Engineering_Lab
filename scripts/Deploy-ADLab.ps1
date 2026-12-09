<#
.SYNOPSIS
    Deploys the lab end to end: Key Vault, network, Bastion Developer, DC01, new forest.

.DESCRIPTION
    Runs from your workstation (PowerShell 7 + Azure CLI with Bicep). Every step is idempotent,
    so you can run it again after a failure. Needs only Contributor on the subscription or the
    resource group: no Azure role assignments are made.

    No password is typed or passed on a command line:
      - The local admin and DSRM passwords are generated once and stored in the lab Key Vault.
      - ARM reads the admin password through a Key Vault reference at deployment time.
      - DC01 reads the DSRM password itself with its managed identity.

    Steps:
      1. Create the resource group (skipped if it exists).
      2. Deploy infra/keyvault.bicep with an access policy for you.
      3. Make sure the admin and DSRM secrets exist (generated if missing).
      4. Deploy infra/main.bicep with Azure DNS on the VNet.
      5. Promote DC01 to a new forest (Run Command), then restart it.
      6. Redeploy with useDcDns=true so the VNet hands out DC01 as DNS.
      7. Post-configuration: DNS forwarder, AD Recycle Bin, health summary.
    After the Phase 5 upgrade (DC02 exists) it only redeploys the current topology, so it never
    recreates DC01 or points DNS back at Azure.

.EXAMPLE
    ./scripts/Deploy-ADLab.ps1 -WhatIf
    ./scripts/Deploy-ADLab.ps1 -Location westeurope
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string] $ResourceGroup = 'rg-adlab',

    # Must support Bastion Developer (Poland Central does not).
    [string] $Location = 'westeurope',

    [ValidateSet('2016-datacenter-gensecond', '2019-datacenter-gensecond', '2022-datacenter-g2', '2025-datacenter-g2')]
    [string] $Dc01OsSku = '2016-datacenter-gensecond',

    # .internal is reserved for private use; avoid .local (clashes with mDNS).
    [string] $DomainName = 'corp.adlab.internal',

    [string] $NetbiosName = 'ADLAB',

    [string] $AdminUsername = 'labadmin',

    [string] $AdminSecretName = 'labadmin-password',

    [string] $SafeModeSecretName = 'dsrm-password'
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$repoRoot = Split-Path -Path $PSScriptRoot -Parent
$mainTemplate = Join-Path -Path $repoRoot -ChildPath 'infra/main.bicep'
$vaultTemplate = Join-Path -Path $repoRoot -ChildPath 'infra/keyvault.bicep'
$vmScripts = Join-Path -Path $PSScriptRoot -ChildPath 'vm'

function Invoke-Az {
    # Runs az with the given arguments and fails loudly on a non-zero exit code.
    # A simple function (no param block) so --long-options pass straight through in $args.
    $output = & az @args
    if ($LASTEXITCODE -ne 0) {
        throw "az $($args[0..2] -join ' ') failed with exit code $LASTEXITCODE."
    }
    $output
}

function New-LabPassword {
    # 24 random characters from a cryptographic generator, always meeting Windows complexity
    # rules. Characters that need escaping in shells or URLs are left out.
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Returns a string; changes no state.')]
    [CmdletBinding()]
    param([ValidateRange(16, 128)] [int] $Length = 24)
    $sets = @('ABCDEFGHJKLMNPQRSTUVWXYZ', 'abcdefghijkmnopqrstuvwxyz', '23456789', '!#%+-=?@^_')
    $all = -join $sets
    $chars = [System.Collections.Generic.List[char]]::new()
    foreach ($set in $sets) {
        $chars.Add($set[[System.Security.Cryptography.RandomNumberGenerator]::GetInt32($set.Length)])
    }
    while ($chars.Count -lt $Length) {
        $chars.Add($all[[System.Security.Cryptography.RandomNumberGenerator]::GetInt32($all.Length)])
    }
    # Shuffle so the guaranteed characters are not always first.
    for ($i = $chars.Count - 1; $i -gt 0; $i--) {
        $j = [System.Security.Cryptography.RandomNumberGenerator]::GetInt32($i + 1)
        $tmp = $chars[$i]; $chars[$i] = $chars[$j]; $chars[$j] = $tmp
    }
    -join $chars
}

function Set-LabSecretIfMissing {
    # Creates a Key Vault secret only when it does not exist yet. The value goes through a
    # temporary file, never through the command line, and the file is removed straight away.
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [string] $VaultName,
        [string] $SecretName,
        [scriptblock] $ValueFactory
    )
    $existing = az keyvault secret list --vault-name $VaultName --query "[?name=='$SecretName'].name" --output tsv
    if ($LASTEXITCODE -ne 0) {
        throw "Could not list secrets in $VaultName."
    }
    if ($existing) {
        Write-Host "Secret '$SecretName' already in $VaultName."
        return
    }
    if (-not $PSCmdlet.ShouldProcess("$VaultName/$SecretName", 'Create secret')) {
        return
    }
    $tempFile = [System.IO.Path]::GetTempFileName()
    try {
        [System.IO.File]::WriteAllText($tempFile, (& $ValueFactory))
        Invoke-Az keyvault secret set --vault-name $VaultName --name $SecretName --file $tempFile `
            --encoding utf-8 --content-type 'password' --output none | Out-Null
        Write-Host "Secret '$SecretName' created in $VaultName."
    }
    finally {
        Remove-Item -Path $tempFile -Force -ErrorAction SilentlyContinue
    }
}

function Invoke-LabRunCommand {
    # Runs a script from scripts/vm on DC01 and returns its stdout.
    param(
        [string] $ScriptName,
        [string[]] $Parameters = @()
    )
    $scriptPath = Join-Path -Path $vmScripts -ChildPath $ScriptName
    $runArgs = @(
        'vm', 'run-command', 'invoke',
        '--resource-group', $ResourceGroup,
        '--name', 'DC01',
        '--command-id', 'RunPowerShellScript',
        '--scripts', "@$scriptPath",
        '--output', 'json'
    )
    if ($Parameters.Count -gt 0) {
        $runArgs += '--parameters'
        $runArgs += $Parameters
    }
    $result = Invoke-Az @runArgs | ConvertFrom-Json
    $stdout = ($result.value | Where-Object -FilterScript { $_.code -like '*StdOut*' }).message
    $stderr = ($result.value | Where-Object -FilterScript { $_.code -like '*StdErr*' }).message
    if ($stdout -notmatch 'RESULT=') {
        throw "$ScriptName did not finish on DC01:`n$stdout`n$stderr"
    }
    if ($stderr) {
        Write-Warning "$ScriptName wrote to stderr on DC01:`n$stderr"
    }
    $stdout
}

function Invoke-LabDeployment {
    # Deploys main.bicep. The admin password is a Key Vault reference in a temporary parameters
    # file: ARM fetches it from the vault, so it never reaches this machine.
    param(
        [bool] $UseDcDns,
        [string] $VaultId,
        [string] $VaultName,
        [string] $OsSku,
        [hashtable] $Topology = @{}
    )
    $parameters = @{
        '$schema'      = 'https://schema.management.azure.com/schemas/2019-04-01/deploymentParameters.json#'
        contentVersion = '1.0.0.0'
        parameters     = @{
            location      = @{ value = $Location }
            dc01OsSku     = @{ value = $OsSku }
            adminUsername = @{ value = $AdminUsername }
            keyVaultName  = @{ value = $VaultName }
            useDcDns      = @{ value = $UseDcDns }
            adminPassword = @{ reference = @{ keyVault = @{ id = $VaultId }; secretName = $AdminSecretName } }
        }
    }
    foreach ($key in $Topology.Keys) { $parameters.parameters[$key] = @{ value = $Topology[$key] } }
    $paramFile = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "adlab-main.parameters.$PID.json"
    try {
        $parameters | ConvertTo-Json -Depth 10 | Set-Content -Path $paramFile -Encoding utf8
        Invoke-Az deployment group create `
            --resource-group $ResourceGroup `
            --name "adlab-main-$(Get-Date -Format 'yyyyMMdd-HHmmss')" `
            --template-file $mainTemplate `
            --parameters "@$paramFile" `
            --output none | Out-Null
    }
    finally {
        Remove-Item -Path $paramFile -Force -ErrorAction SilentlyContinue
    }
}

# Prerequisites.
if (-not (Get-Command -Name az -ErrorAction SilentlyContinue)) {
    throw "The Azure CLI is not installed. Install it, then run 'az bicep install'."
}
$account = Invoke-Az account show --output json | ConvertFrom-Json
Write-Host "Subscription: $($account.name) ($($account.id))"
$deployerObjectId = Invoke-Az ad signed-in-user show --query id --output tsv

# 1. Resource group.
if ($PSCmdlet.ShouldProcess($ResourceGroup, "Create resource group in $Location")) {
    Invoke-Az group create --name $ResourceGroup --location $Location --tags project=AD_Engineering_Lab --output none | Out-Null
}

# 2. Key Vault. Its outputs are needed even under -WhatIf, so read them from the last deployment then.
$vaultName = $null
$vaultId = $null
if ($PSCmdlet.ShouldProcess($ResourceGroup, 'Deploy Key Vault (access policy model)')) {
    Write-Host 'Deploying Key Vault...'
    $vaultOutputs = Invoke-Az deployment group create `
        --resource-group $ResourceGroup `
        --name 'adlab-keyvault' `
        --template-file $vaultTemplate `
        --parameters location=$Location deployerObjectId=$deployerObjectId `
        --query properties.outputs --output json | ConvertFrom-Json
    $vaultName = $vaultOutputs.keyVaultName.value
    $vaultId = $vaultOutputs.keyVaultId.value
    Write-Host "Key Vault: $vaultName"
}

# 3. Secrets. If DC01 already exists its admin password cannot change, so ask for the current one once.
if ($vaultName -and $PSCmdlet.ShouldProcess($vaultName, 'Create missing admin and DSRM secrets')) {
    $dcExists = az vm list --resource-group $ResourceGroup --query "[?name=='DC01'].name" --output tsv
    $adminFactory = if ($dcExists) {
        {
            $current = Read-Host -Prompt 'DC01 already exists. Enter its current admin password to store it in Key Vault' -AsSecureString
            ConvertFrom-SecureString -SecureString $current -AsPlainText
        }
    }
    else {
        { New-LabPassword }
    }
    Set-LabSecretIfMissing -VaultName $vaultName -SecretName $AdminSecretName -ValueFactory $adminFactory
    Set-LabSecretIfMissing -VaultName $vaultName -SecretName $SafeModeSecretName -ValueFactory { New-LabPassword }
}

# After the Phase 5 upgrade (DC02 exists) the forest is already running: redeploy the current
# topology with the DCs as DNS servers and stop. Never recreate a retired DC01.
$existingVms = @(az vm list --resource-group $ResourceGroup --query '[].name' --output tsv)
if ($existingVms -contains 'DC02') {
    $hasDc01 = $existingVms -contains 'DC01'
    $topology = @{
        deployDc01 = $hasDc01
        deployDc02 = $true
        dnsServers = @(if ($hasDc01) { '10.0.1.4' }) + @('10.0.1.5')
    }
    if ($vaultName -and $PSCmdlet.ShouldProcess($ResourceGroup, "Redeploy upgraded lab ($($existingVms -join ', '))")) {
        Write-Host 'Lab already upgraded (DC02 exists): redeploying the current topology only.'
        Invoke-LabDeployment -UseDcDns $true -VaultId $vaultId -VaultName $vaultName -OsSku $Dc01OsSku -Topology $topology
    }
    return
}

# 4. Infrastructure with Azure DNS.
if ($PSCmdlet.ShouldProcess($ResourceGroup, 'Deploy network, Bastion Developer and DC01')) {
    Write-Host 'Deploying infrastructure (about 5 minutes)...'
    Invoke-LabDeployment -UseDcDns $false -VaultId $vaultId -VaultName $vaultName -OsSku $Dc01OsSku
}

# 5. Promotion. DC01 reads the DSRM password from Key Vault itself.
if ($PSCmdlet.ShouldProcess('DC01', "Promote to new forest $DomainName")) {
    Write-Host 'Promoting DC01 (about 10 minutes)...'
    $promotion = Invoke-LabRunCommand -ScriptName 'Install-ADLabForest.ps1' -Parameters @(
        "DomainName=$DomainName",
        "NetbiosName=$NetbiosName",
        "KeyVaultName=$vaultName",
        "SafeModeSecretName=$SafeModeSecretName"
    )
    Write-Host $promotion
    if ($promotion -match 'RESULT=PromotedRestartRequired') {
        Write-Host 'Restarting DC01...'
        Invoke-Az vm restart --resource-group $ResourceGroup --name DC01 --output none | Out-Null
    }
}

# 6. Point the VNet DNS at DC01.
if ($PSCmdlet.ShouldProcess('vnet-adlab', 'Set DNS server to DC01')) {
    Write-Host 'Switching VNet DNS to DC01...'
    Invoke-LabDeployment -UseDcDns $true -VaultId $vaultId -VaultName $vaultName -OsSku $Dc01OsSku
}

# 7. Post-configuration and health summary.
if ($PSCmdlet.ShouldProcess('DC01', 'Post-configuration')) {
    Write-Host 'Running post-configuration...'
    Invoke-LabRunCommand -ScriptName 'Set-ADLabPostConfig.ps1' | Write-Host
}

if (-not $vaultName) { return }
Write-Host "Done. Connect: Azure portal > DC01 > Connect > Bastion, user $NetbiosName\$AdminUsername."
Write-Host "Password: az keyvault secret show --vault-name $vaultName --name $AdminSecretName --query value --output tsv"

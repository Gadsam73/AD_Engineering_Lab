<#
.SYNOPSIS
    Deploys Phase 1 of the lab end to end: network, Bastion Developer, DC01, new forest.

.DESCRIPTION
    Runs from your workstation (PowerShell 7 + Azure CLI with Bicep). Every step is idempotent,
    so you can run it again after a failure. Needs only Contributor on the subscription or the
    resource group: no role assignments are made.

    Steps:
      1. Create the resource group (skipped if it exists).
      2. Deploy infra/main.bicep with Azure DNS on the VNet.
      3. Promote DC01 to a new forest (Run Command), then restart it.
      4. Redeploy with useDcDns=true so the VNet hands out DC01 as DNS.
      5. Post-configuration: DNS forwarder, AD Recycle Bin, health summary.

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

    [securestring] $AdminPassword,

    [securestring] $SafeModePassword
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$repoRoot = Split-Path -Path $PSScriptRoot -Parent
$template = Join-Path -Path $repoRoot -ChildPath 'infra/main.bicep'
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
    param([bool] $UseDcDns)
    $plainAdmin = ConvertFrom-SecureString -SecureString $AdminPassword -AsPlainText
    Invoke-Az deployment group create `
        --resource-group $ResourceGroup `
        --name "adlab-phase1-$(Get-Date -Format 'yyyyMMdd-HHmmss')" `
        --template-file $template `
        --parameters location=$Location dc01OsSku=$Dc01OsSku adminUsername=$AdminUsername `
            "adminPassword=$plainAdmin" "useDcDns=$($UseDcDns.ToString().ToLower())" `
        --output none | Out-Null
}

# Prerequisites.
foreach ($tool in 'az') {
    if (-not (Get-Command -Name $tool -ErrorAction SilentlyContinue)) {
        throw "$tool is not installed. Install the Azure CLI, then run 'az bicep install'."
    }
}
$account = Invoke-Az account show --output json | ConvertFrom-Json
Write-Host "Subscription: $($account.name) ($($account.id))"

if (-not $AdminPassword) {
    $AdminPassword = Read-Host -Prompt 'Local admin / first Domain Admin password' -AsSecureString
}
if (-not $SafeModePassword) {
    $SafeModePassword = Read-Host -Prompt 'DSRM (Directory Services Restore Mode) password' -AsSecureString
}

# 1. Resource group.
if ($PSCmdlet.ShouldProcess($ResourceGroup, "Create resource group in $Location")) {
    Invoke-Az group create --name $ResourceGroup --location $Location --tags project=AD_Engineering_Lab --output none | Out-Null
}

# 2. Infrastructure with Azure DNS.
if ($PSCmdlet.ShouldProcess($ResourceGroup, 'Deploy network, Bastion Developer and DC01')) {
    Write-Host 'Deploying infrastructure (about 5 minutes)...'
    Invoke-LabDeployment -UseDcDns $false
}

# 3. Promotion.
if ($PSCmdlet.ShouldProcess('DC01', "Promote to new forest $DomainName")) {
    Write-Host 'Promoting DC01 (about 10 minutes)...'
    $plainDsrm = ConvertFrom-SecureString -SecureString $SafeModePassword -AsPlainText
    $promotion = Invoke-LabRunCommand -ScriptName 'Install-ADLabForest.ps1' -Parameters @(
        "DomainName=$DomainName",
        "NetbiosName=$NetbiosName",
        "SafeModePassword=$plainDsrm"
    )
    Write-Host $promotion
    if ($promotion -match 'RESULT=PromotedRestartRequired') {
        Write-Host 'Restarting DC01...'
        Invoke-Az vm restart --resource-group $ResourceGroup --name DC01 --output none | Out-Null
    }
}

# 4. Point the VNet DNS at DC01.
if ($PSCmdlet.ShouldProcess('vnet-adlab', 'Set DNS server to DC01')) {
    Write-Host 'Switching VNet DNS to DC01...'
    Invoke-LabDeployment -UseDcDns $true
}

# 5. Post-configuration and health summary.
if ($PSCmdlet.ShouldProcess('DC01', 'Post-configuration')) {
    Write-Host 'Running post-configuration...'
    Invoke-LabRunCommand -ScriptName 'Set-ADLabPostConfig.ps1' | Write-Host
}

Write-Host "Done. Connect with Bastion: Azure portal > DC01 > Connect > Bastion, user $NetbiosName\$AdminUsername."

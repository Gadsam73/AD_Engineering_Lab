<#
.SYNOPSIS
    Runs an ADLab operation on a lab domain controller from your workstation: apply or preview
    the directory configuration, run the tests, rotate krbtgt, run a recovery drill, back up,
    or one step of the Windows Server 2025 upgrade.

.DESCRIPTION
    1. Validates config/ locally with Import-ADLabConfig, so mistakes fail before Azure is touched.
    2. Zips src/ADLab, config/ and tests/integration, and embeds the zip in
       scripts/vm/Start-ADLabConfiguration.ps1 together with the mode and its arguments.
    3. Sends that script to the VM with Azure Run Command (no RDP, no file share, no secrets:
       the VM reads any password it needs from Key Vault with its managed identity).
    4. Prints the summary and fails if anything drifted, a test failed or a drill failed.

.PARAMETER Mode
    Apply (default), WhatIf, Test, RotateKrbtgt, RecoveryDrill, SystemStateBackup,
    PromoteReplica, MoveFsmo, DemoteDc, RaiseFunctionalLevel or UpgradeReport.
    RotateKrbtgt, RecoveryDrill, DemoteDc and RaiseFunctionalLevel ask for confirmation unless
    -Force is given.

.PARAMETER Preview
    Same as -Mode WhatIf (kept from Phase 2).

.PARAMETER RunTests
    Runs the Pester integration tests on the VM afterwards (installs Pester 5 there if needed).

.EXAMPLE
    ./scripts/Invoke-ADLabDirectory.ps1 -Mode WhatIf
    ./scripts/Invoke-ADLabDirectory.ps1 -RunTests
    ./scripts/Invoke-ADLabDirectory.ps1 -Mode RecoveryDrill -Scenario DeletedOU
    ./scripts/Invoke-ADLabDirectory.ps1 -Mode MoveFsmo -Target DC02
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string] $ResourceGroup = 'rg-adlab',
    # Default: DC01, or DC02 once DC01 has been retired (Phase 5).
    [string] $VmName = '',
    [ValidateSet('Apply', 'WhatIf', 'Test', 'RotateKrbtgt', 'RecoveryDrill', 'SystemStateBackup',
        'PromoteReplica', 'MoveFsmo', 'DemoteDc', 'RaiseFunctionalLevel', 'UpgradeReport')]
    [string] $Mode = 'Apply',
    [switch] $Preview,
    [switch] $RunTests,
    [ValidateSet('DeletedOU', 'GpoTamper')] [string] $Scenario = 'DeletedOU',
    [string] $Target = 'DC02',
    [ValidateSet('Windows2016', 'Windows2025')] [string] $Level = 'Windows2025',
    [string] $DomainName = 'corp.adlab.internal',
    [string] $NetbiosName = 'ADLAB',
    [string] $AdminSecretName = 'labadmin-password',
    [string] $SafeModeSecretName = 'dsrm-password',
    [switch] $Force
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

if ($Preview) { $Mode = 'WhatIf' }
if (-not $VmName) {
    $vms = @(az vm list --resource-group $ResourceGroup --query '[].name' --output tsv)
    if ($LASTEXITCODE -ne 0) { throw "Could not list VMs in $ResourceGroup." }
    $VmName = if ($vms -notcontains 'DC01' -and $vms -contains 'DC02') { 'DC02' } else { 'DC01' }
}
$repoRoot = Split-Path -Path $PSScriptRoot -Parent
$template = Join-Path -Path $PSScriptRoot -ChildPath 'vm/Start-ADLabConfiguration.ps1'

$destructive = @{
    RotateKrbtgt         = 'reset the krbtgt password (run twice, 10+ hours apart, for a full rotation)'
    RecoveryDrill        = "delete and restore real objects ($Scenario drill)"
    DemoteDc             = "demote $VmName (it stops being a domain controller)"
    RaiseFunctionalLevel = "raise the domain and forest functional level to $Level (cannot be lowered past the oldest DC)"
}
if ($destructive.ContainsKey($Mode) -and -not $Force -and
    -not $PSCmdlet.ShouldContinue("This will $($destructive[$Mode]).", "Run $Mode on $VmName?")) {
    return
}

# 1. Validate locally.
Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/ADLab/ADLab.psd1') -Force
$config = Import-ADLabConfig -Path (Join-Path -Path $repoRoot -ChildPath 'config')
Write-Host ("Config OK: {0} OUs, {1} groups, {2} users, {3} GPOs." -f $config.OUs.Count, $config.Groups.Count, $config.Users.Count, $config.Gpos.Count)

# The VM reads secrets itself; only the vault's name travels in the script.
$vaultName = & az keyvault list --resource-group $ResourceGroup --query '[0].name' --output tsv
if ($LASTEXITCODE -ne 0) { throw "Could not list Key Vaults in $ResourceGroup." }
$arguments = [ordered]@{
    VaultName          = "$vaultName".Trim()
    DomainName         = $DomainName
    NetbiosName        = $NetbiosName
    AdminSecretName    = $AdminSecretName
    SafeModeSecretName = $SafeModeSecretName
    Scenario           = $Scenario
    Target             = $Target
    Level              = $Level
    Force              = $Force.IsPresent
} | ConvertTo-Json -Compress

# 2. Bundle.
$staging = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "adlab-bundle-$PID"
$zip = "$staging.zip"
$script = "$staging.ps1"
$raw = $null
try {
    New-Item -Path "$staging/src", "$staging/tests" -ItemType Directory -Force | Out-Null
    Copy-Item -Path (Join-Path -Path $repoRoot -ChildPath 'src/ADLab') -Destination "$staging/src" -Recurse
    Copy-Item -Path (Join-Path -Path $repoRoot -ChildPath 'config') -Destination $staging -Recurse
    Copy-Item -Path (Join-Path -Path $repoRoot -ChildPath 'tests/integration') -Destination "$staging/tests" -Recurse
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::CreateFromDirectory($staging, $zip)
    $base64 = [System.Convert]::ToBase64String([System.IO.File]::ReadAllBytes($zip))
    (Get-Content -Path $template -Raw).
        Replace('__BUNDLE__', $base64).
        Replace('__MODE__', $Mode).
        Replace('__RUNTESTS__', $RunTests.IsPresent.ToString().ToLower()).
        Replace('__ARGS__', $arguments.Replace("'", "''")) |
        Set-Content -Path $script -Encoding utf8

    if ($PSCmdlet.ShouldProcess($VmName, "Run ADLab $Mode")) {
        Write-Host ("Bundle: {0:N0} KB. Running {1} on {2} (a few minutes)..." -f ((Get-Item -Path $script).Length / 1KB), $Mode, $VmName)
        # 3. Run on the VM.
        $raw = & az vm run-command invoke --resource-group $ResourceGroup --name $VmName `
            --command-id RunPowerShellScript --scripts "@$script" --output json
        if ($LASTEXITCODE -ne 0) { throw "az vm run-command invoke failed with exit code $LASTEXITCODE." }
    }
}
finally {
    Remove-Item -Path $staging, $zip, $script -Recurse -Force -ErrorAction SilentlyContinue
}
if (-not $raw) { return }

# 4. Report.
$result = $raw | ConvertFrom-Json
$stdout = ($result.value | Where-Object -FilterScript { $_.code -like '*StdOut*' }).message
$stderr = ($result.value | Where-Object -FilterScript { $_.code -like '*StdErr*' }).message
Write-Host $stdout
if ($stdout -notmatch 'RESULT=Done') {
    throw "$Mode did not finish on ${VmName}:`n$stderr"
}
if ($stderr) { Write-Warning "stderr on ${VmName}:`n$stderr" }
if ($stdout -match 'DRIFT_COUNT=([1-9]\d*)') { throw "$($Matches[1]) drift finding(s) remain. See the log on $VmName." }
if ($stdout -match 'TESTS passed=\d+ failed=([1-9]\d*)') { throw "$($Matches[1]) integration test(s) failed." }
if ($stdout -match 'DRILL_FAILED') { throw "The $Scenario recovery drill did not pass. See the log on $VmName." }

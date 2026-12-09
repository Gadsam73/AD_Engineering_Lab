<#
.SYNOPSIS
    Runs on a lab DC: unpacks the ADLab bundle, runs one operation (apply the configuration,
    test, rotate krbtgt, recovery drill, backup or an upgrade step), and prints a short summary.

.DESCRIPTION
    This file is a template. Invoke-ADLabDirectory.ps1 fills in the placeholders (the zipped
    module, config and tests as Base64, the mode, whether to run tests, and a JSON object of
    arguments) and sends it with Azure Run Command. Windows PowerShell 5.1.

    Run Command runs as SYSTEM. Steps that need a domain admin (schema update, promotion,
    demotion, FSMO transfer) read the labadmin password from Key Vault with the VM's managed
    identity; it is never part of the script. The full log stays in C:\ADLab\logs, because
    Run Command only returns the last 4 KB of output.

    Modes: Apply, WhatIf, Test, RotateKrbtgt, RecoveryDrill, SystemStateBackup, PromoteReplica,
    MoveFsmo, DemoteDc, RaiseFunctionalLevel, UpgradeReport.
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$bundle = '__BUNDLE__'
$mode = '__MODE__'
$runTests = '__RUNTESTS__' -eq 'true'
$arguments = '__ARGS__' | ConvertFrom-Json
$root = 'C:\ADLab'

function Get-Argument {
    param([string] $Name, $Default = $null)
    $property = $arguments.PSObject.Properties[$Name]
    if ($property -and $null -ne $property.Value -and "$($property.Value)" -ne '') { $property.Value } else { $Default }
}

function Get-LabAdminCredential {
    $vault = Get-Argument -Name 'VaultName'
    if (-not $vault) { throw "Mode $mode needs the Key Vault name." }
    $user = '{0}\{1}' -f (Get-Argument -Name 'NetbiosName' -Default 'ADLAB'), (Get-Argument -Name 'AdminUserName' -Default 'labadmin')
    Get-ADLabVaultCredential -VaultName $vault -SecretName (Get-Argument -Name 'AdminSecretName' -Default 'labadmin-password') -UserName $user
}

# 1. Unpack a fresh copy (old code and config are replaced; logs and backups are kept).
foreach ($folder in 'src', 'config', 'tests') {
    $target = Join-Path -Path $root -ChildPath $folder
    if (Test-Path -Path $target) { Remove-Item -Path $target -Recurse -Force }
}
New-Item -Path "$root\logs" -ItemType Directory -Force | Out-Null
$zip = Join-Path -Path $env:TEMP -ChildPath 'adlab-bundle.zip'
[System.IO.File]::WriteAllBytes($zip, [System.Convert]::FromBase64String($bundle))
Expand-Archive -Path $zip -DestinationPath $root -Force
Remove-Item -Path $zip -Force
$log = Join-Path -Path "$root\logs" -ChildPath ('{0}-{1:yyyyMMdd-HHmmss}.log' -f $mode.ToLower(), (Get-Date))
Import-Module -Name "$root\src\ADLab\ADLab.psd1" -Force

# 2. Run the operation. Every mode leaves change records in $changes; Apply also fills $drift.
$changes = @()
$drift = @()
$details = @()
$domainName = ''
switch ($mode) {
    { $_ -in 'Apply', 'WhatIf' } {
        # The credential is only needed for the LAPS schema update; skip it if no vault was given.
        $credential = if (Get-Argument -Name 'VaultName') { Get-LabAdminCredential } else { $null }
        $result = Invoke-ADLabConfiguration -ConfigPath "$root\config" -Credential $credential -WhatIf:($mode -eq 'WhatIf') -Confirm:$false
        $changes = @($result.Changes)
        $drift = @($result.Drift)
        $domainName = $result.Domain
        if ($mode -eq 'Apply') { & gpupdate.exe /target:computer /force | Out-Null }
    }
    'Test' {
        $domainName = (Get-ADDomain).DNSRoot
        $drift = @(Test-ADLabConfiguration -Config (Import-ADLabConfig -Path "$root\config"))
        # Make sure this DC has applied the latest GPOs before the effective-policy tests.
        & gpupdate.exe /target:computer /force | Out-Null
        $runTests = $true
    }
    'RotateKrbtgt' {
        $changes = @(Reset-ADLabKrbtgtPassword -Force:([bool](Get-Argument -Name 'Force' -Default $false)) -Confirm:$false)
    }
    'RecoveryDrill' {
        $config = Import-ADLabConfig -Path "$root\config"
        $drill = Invoke-ADLabRecoveryDrill -Scenario (Get-Argument -Name 'Scenario' -Default 'DeletedOU') -Config $config -Confirm:$false
        $details = @($drill.Steps | ForEach-Object -Process { 'STEP {0,-9} {1,7}s {2}' -f $_.Step, $_.Seconds, $_.Detail })
        $details += 'DRILL scenario={0} passed={1} seconds={2}' -f $drill.Scenario, $drill.Passed, $drill.TotalSeconds
        if (-not $drill.Passed) { $details += 'DRILL_FAILED' }
    }
    'SystemStateBackup' {
        $changes = @(Start-ADLabSystemStateBackup -Confirm:$false)
    }
    'PromoteReplica' {
        $dsrm = Get-ADLabVaultSecret -VaultName (Get-Argument -Name 'VaultName') -SecretName (Get-Argument -Name 'SafeModeSecretName' -Default 'dsrm-password')
        $changes = @(Install-ADLabDomainController -DomainName (Get-Argument -Name 'DomainName') -Credential (Get-LabAdminCredential) -SafeModeAdministratorPassword $dsrm -Confirm:$false)
    }
    'MoveFsmo' {
        $changes = @(Move-ADLabFsmoRole -Identity (Get-Argument -Name 'Target') -Credential (Get-LabAdminCredential) -Confirm:$false)
    }
    'DemoteDc' {
        $credential = Get-LabAdminCredential
        $changes = @(Uninstall-ADLabDomainController -Credential $credential -LocalAdministratorPassword $credential.Password -Confirm:$false)
    }
    'RaiseFunctionalLevel' {
        $changes = @(Set-ADLabFunctionalLevel -Level (Get-Argument -Name 'Level' -Default 'Windows2025') -Credential (Get-LabAdminCredential) -Confirm:$false)
    }
    'UpgradeReport' {
        $details = @(Get-ADLabUpgradeReport | ForEach-Object -Process {
                'DC {0} os="{1}" version="{2}" gc={3} fsmo="{4}" domainMode={5} forestMode={6}' -f $_.Name, $_.OperatingSystem, $_.Version, $_.GlobalCatalog, $_.FsmoRoles, $_.DomainMode, $_.ForestMode
            })
    }
    default { throw "Unknown mode '$mode'." }
}

$changes | Format-Table -Property Area, Action, Target, Detail -AutoSize -Wrap | Out-String -Width 250 | Set-Content -Path $log
$details | Add-Content -Path $log
if ($drift) {
    'DRIFT' | Add-Content -Path $log
    $drift | Format-Table -AutoSize | Out-String -Width 250 | Add-Content -Path $log
}

# 3. Optional integration tests (Pester 5; Windows Server 2016 ships Pester 3.4).
$testRun = $null
if ($runTests -and $mode -ne 'WhatIf') {
    $pester = Get-Module -Name Pester -ListAvailable | Where-Object -FilterScript { $_.Version -ge [version]'5.5.0' }
    if (-not $pester) {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force | Out-Null
        Install-Module -Name Pester -MinimumVersion 5.5.0 -Force -SkipPublisherCheck -Scope AllUsers
    }
    Import-Module -Name Pester -MinimumVersion 5.5.0 -Force
    $pesterConfig = New-PesterConfiguration
    $pesterConfig.Run.Path = "$root\tests\integration"
    $pesterConfig.Run.PassThru = $true
    $pesterConfig.Output.Verbosity = 'None'
    $pesterConfig.TestResult.Enabled = $true
    $pesterConfig.TestResult.OutputFormat = 'JUnitXml'
    $pesterConfig.TestResult.OutputPath = "$root\logs\integration-results.xml"
    # The tests read optional registry values and AD attributes, so they run without strict mode.
    Set-StrictMode -Off
    $testRun = Invoke-Pester -Configuration $pesterConfig
    Set-StrictMode -Version Latest
    $testRun.Failed | ForEach-Object -Process { "TEST_FAILED $($_.ExpandedPath): $($_.ErrorRecord)" } | Add-Content -Path $log
}

# 4. Summary (kept short: Run Command returns only the last 4 KB).
Write-Output "MODE=$mode HOST=$env:COMPUTERNAME DOMAIN=$domainName LOG=$log"
$changes | Group-Object -Property Area, Action | Sort-Object -Property Name |
    ForEach-Object -Process { Write-Output ('CHANGE {0,-28} {1,4}' -f $_.Name, $_.Count) }
$changes | Where-Object -FilterScript { $_.Area -in 'Upgrade', 'Kerberos', 'Backup', 'LAPS', 'Recovery' } | Select-Object -First 10 |
    ForEach-Object -Process { Write-Output "DETAIL $($_.Action) $($_.Target) $($_.Detail)" }
$details | Select-Object -First 15 | ForEach-Object -Process { Write-Output $_ }
Write-Output "DRIFT_COUNT=$($drift.Count)"
$drift | Select-Object -First 10 | ForEach-Object -Process { Write-Output "DRIFT $($_.Area) $($_.Item): $($_.Issue)" }
if ($testRun) {
    Write-Output "TESTS passed=$($testRun.PassedCount) failed=$($testRun.FailedCount) skipped=$($testRun.SkippedCount)"
    $testRun.Failed | Select-Object -First 10 | ForEach-Object -Process { Write-Output "TEST_FAILED $($_.ExpandedPath)" }
}
Write-Output 'RESULT=Done'

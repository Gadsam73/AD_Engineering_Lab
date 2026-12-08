<#
.SYNOPSIS
    Runs on DC01: unpacks the ADLab bundle, applies the directory configuration, optionally runs
    the integration tests, and prints a short summary.

.DESCRIPTION
    This file is a template. Invoke-ADLabDirectory.ps1 fills in the placeholders (the zipped
    module, config and tests as Base64, the mode, and whether to run tests) and sends it with
    Azure Run Command. Windows PowerShell 5.1. The full log stays on DC01 in C:\ADLab\logs,
    because Run Command only returns the last 4 KB of output.
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$bundle = '__BUNDLE__'
$mode = '__MODE__'
$runTests = '__RUNTESTS__' -eq 'true'
$root = 'C:\ADLab'

# 1. Unpack a fresh copy (old code and config are replaced; logs are kept).
foreach ($folder in 'src', 'config', 'tests') {
    $target = Join-Path -Path $root -ChildPath $folder
    if (Test-Path -Path $target) { Remove-Item -Path $target -Recurse -Force }
}
New-Item -Path "$root\logs" -ItemType Directory -Force | Out-Null
$zip = Join-Path -Path $env:TEMP -ChildPath 'adlab-bundle.zip'
[System.IO.File]::WriteAllBytes($zip, [System.Convert]::FromBase64String($bundle))
Expand-Archive -Path $zip -DestinationPath $root -Force
Remove-Item -Path $zip -Force
$log = Join-Path -Path "$root\logs" -ChildPath ('run-{0:yyyyMMdd-HHmmss}.log' -f (Get-Date))

# 2. Apply (or preview) the configuration.
Import-Module -Name "$root\src\ADLab\ADLab.psd1" -Force
$result = Invoke-ADLabConfiguration -ConfigPath "$root\config" -WhatIf:($mode -eq 'WhatIf') -Confirm:$false

$result.Changes | Format-Table -Property Area, Action, Target, Detail -AutoSize -Wrap | Out-String -Width 250 | Set-Content -Path $log
if ($result.Drift) {
    'DRIFT' | Add-Content -Path $log
    $result.Drift | Format-Table -AutoSize | Out-String -Width 250 | Add-Content -Path $log
}

# 3. Optional integration tests (Pester 5; Windows Server 2016 ships Pester 3.4).
$failedTests = 0
if ($runTests -and $mode -ne 'WhatIf') {
    $pester = Get-Module -Name Pester -ListAvailable | Where-Object -FilterScript { $_.Version -ge [version]'5.5.0' }
    if (-not $pester) {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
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
    $testRun = Invoke-Pester -Configuration $pesterConfig
    $failedTests = $testRun.FailedCount
}

# 4. Summary (kept short: Run Command returns only the last 4 KB).
Write-Output "MODE=$mode DOMAIN=$($result.Domain) LOG=$log"
$result.Changes | Group-Object -Property Area, Action | Sort-Object -Property Name |
    ForEach-Object -Process { Write-Output ('CHANGE {0,-28} {1,4}' -f $_.Name, $_.Count) }
Write-Output "DRIFT_COUNT=$(@($result.Drift).Count)"
$result.Drift | Select-Object -First 10 | ForEach-Object -Process { Write-Output "DRIFT $($_.Area) $($_.Item): $($_.Issue)" }
if ($runTests -and $mode -ne 'WhatIf') {
    Write-Output "TESTS passed=$($testRun.PassedCount) failed=$failedTests"
    $testRun.Failed | Select-Object -First 10 | ForEach-Object -Process { Write-Output "TEST_FAILED $($_.ExpandedPath)" }
}
Write-Output 'RESULT=Done'

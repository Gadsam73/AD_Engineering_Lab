<#
.SYNOPSIS
    Applies the directory configuration (src/ADLab + config/) to DC01 from your workstation.

.DESCRIPTION
    1. Validates config/ locally with Import-ADLabConfig, so mistakes fail before Azure is touched.
    2. Zips src/ADLab, config/ and tests/integration, and embeds the zip in
       scripts/vm/Start-ADLabConfiguration.ps1.
    3. Sends that script to DC01 with Azure Run Command (no RDP, no file share, no secrets).
    4. Prints the summary and fails if anything drifted or a test failed.

.PARAMETER Preview
    Runs Invoke-ADLabConfiguration -WhatIf on DC01: shows what would change, changes nothing.

.PARAMETER RunTests
    Runs the Pester integration tests on DC01 after applying (installs Pester 5 there if needed).

.EXAMPLE
    ./scripts/Invoke-ADLabDirectory.ps1 -Preview
    ./scripts/Invoke-ADLabDirectory.ps1 -RunTests
#>
[CmdletBinding()]
param(
    [string] $ResourceGroup = 'rg-adlab',
    [string] $VmName = 'DC01',
    [switch] $Preview,
    [switch] $RunTests
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$repoRoot = Split-Path -Path $PSScriptRoot -Parent
$template = Join-Path -Path $PSScriptRoot -ChildPath 'vm/Start-ADLabConfiguration.ps1'

# 1. Validate locally.
Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/ADLab/ADLab.psd1') -Force
$config = Import-ADLabConfig -Path (Join-Path -Path $repoRoot -ChildPath 'config')
Write-Host ("Config OK: {0} OUs, {1} groups, {2} users, {3} GPOs." -f $config.OUs.Count, $config.Groups.Count, $config.Users.Count, $config.Gpos.Count)

# 2. Bundle.
$staging = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "adlab-bundle-$PID"
$zip = "$staging.zip"
$script = "$staging.ps1"
try {
    New-Item -Path "$staging/src", "$staging/tests" -ItemType Directory -Force | Out-Null
    Copy-Item -Path (Join-Path -Path $repoRoot -ChildPath 'src/ADLab') -Destination "$staging/src" -Recurse
    Copy-Item -Path (Join-Path -Path $repoRoot -ChildPath 'config') -Destination $staging -Recurse
    Copy-Item -Path (Join-Path -Path $repoRoot -ChildPath 'tests/integration') -Destination "$staging/tests" -Recurse
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::CreateFromDirectory($staging, $zip)
    $base64 = [System.Convert]::ToBase64String([System.IO.File]::ReadAllBytes($zip))
    $mode = if ($Preview) { 'WhatIf' } else { 'Apply' }
    (Get-Content -Path $template -Raw).
        Replace('__BUNDLE__', $base64).
        Replace('__MODE__', $mode).
        Replace('__RUNTESTS__', $RunTests.IsPresent.ToString().ToLower()) |
        Set-Content -Path $script -Encoding utf8
    Write-Host ("Bundle: {0:N0} KB. Running in {1} mode on {2} (a few minutes)..." -f ((Get-Item -Path $script).Length / 1KB), $mode, $VmName)

    # 3. Run on DC01.
    $raw = & az vm run-command invoke --resource-group $ResourceGroup --name $VmName `
        --command-id RunPowerShellScript --scripts "@$script" --output json
    if ($LASTEXITCODE -ne 0) { throw "az vm run-command invoke failed with exit code $LASTEXITCODE." }
}
finally {
    Remove-Item -Path $staging, $zip, $script -Recurse -Force -ErrorAction SilentlyContinue
}

# 4. Report.
$result = $raw | ConvertFrom-Json
$stdout = ($result.value | Where-Object -FilterScript { $_.code -like '*StdOut*' }).message
$stderr = ($result.value | Where-Object -FilterScript { $_.code -like '*StdErr*' }).message
Write-Host $stdout
if ($stdout -notmatch 'RESULT=Done') {
    throw "The configuration run did not finish on ${VmName}:`n$stderr"
}
if ($stderr) { Write-Warning "stderr on ${VmName}:`n$stderr" }
if ($stdout -match 'DRIFT_COUNT=([1-9]\d*)') { throw "$($Matches[1]) drift finding(s) remain. See the log on $VmName." }
if ($stdout -match 'TESTS passed=\d+ failed=([1-9]\d*)') { throw "$($Matches[1]) integration test(s) failed." }

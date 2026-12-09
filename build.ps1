<#
.SYNOPSIS
    Builds the lab: lint, test and package. CI and the release pipeline call this same script,
    so a green local run means a green pipeline.

.DESCRIPTION
    Tasks:
      Lint     Bicep build of every template, then PSScriptAnalyzer over scripts/ and src/.
      Test     Pester unit and static tests (integration tests need a DC and are excluded),
               with JUnit results and code coverage.
      Package  Writes out/ADLab-<version>.zip (the module, version stamped) and
               out/ADLab-lab-<version>.zip (everything needed to deploy and run the lab).

.EXAMPLE
    ./build.ps1                       # Lint and Test
    ./build.ps1 -Task Package -Version 1.0.0
#>
[CmdletBinding()]
param(
    [ValidateSet('Lint', 'Test', 'Package')]
    [string[]] $Task = @('Lint', 'Test'),

    # Module version for Package, e.g. from a v1.2.3 tag. Defaults to the manifest's version.
    [ValidatePattern('^\d+\.\d+\.\d+$')]
    [string] $Version
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$root = $PSScriptRoot
$out = Join-Path -Path $root -ChildPath 'out'
$manifestPath = Join-Path -Path $root -ChildPath 'src/ADLab/ADLab.psd1'

if ($Task -contains 'Lint') {
    Write-Host '== Lint: Bicep'
    foreach ($template in Get-ChildItem -Path (Join-Path -Path $root -ChildPath 'infra') -Filter '*.bicep' -Recurse) {
        if (Get-Command -Name bicep -ErrorAction SilentlyContinue) {
            & bicep build $template.FullName --stdout | Out-Null
        }
        else {
            & az bicep build --file $template.FullName --stdout | Out-Null
        }
        if ($LASTEXITCODE -ne 0) { throw "Bicep build failed: $($template.Name)" }
        Write-Host "  ok $($template.Name)"
    }

    Write-Host '== Lint: PSScriptAnalyzer'
    $findings = @(foreach ($folder in 'scripts', 'src') {
            Invoke-ScriptAnalyzer -Path (Join-Path -Path $root -ChildPath $folder) -Recurse -Settings (Join-Path -Path $root -ChildPath 'PSScriptAnalyzerSettings.psd1')
        })
    $findings += @(Invoke-ScriptAnalyzer -Path (Join-Path -Path $root -ChildPath 'build.ps1') -Settings (Join-Path -Path $root -ChildPath 'PSScriptAnalyzerSettings.psd1'))
    if ($findings.Count -gt 0) {
        $findings | Format-Table -Property RuleName, Severity, ScriptName, Line, Message -AutoSize -Wrap | Out-String -Width 250 | Write-Host
        throw "$($findings.Count) PSScriptAnalyzer finding(s)."
    }
    Write-Host '  no findings'
}

if ($Task -contains 'Test') {
    Write-Host '== Test: Pester'
    $config = New-PesterConfiguration
    $config.Run.Path = Join-Path -Path $root -ChildPath 'tests'
    $config.Run.PassThru = $true
    # Integration tests need a domain controller; they run there via Invoke-ADLabDirectory.ps1.
    $config.Filter.ExcludeTag = 'Integration'
    $config.TestResult.Enabled = $true
    $config.TestResult.OutputFormat = 'JUnitXml'
    $config.TestResult.OutputPath = Join-Path -Path $root -ChildPath 'test-results.xml'
    $config.CodeCoverage.Enabled = $true
    $config.CodeCoverage.Path = Join-Path -Path $root -ChildPath 'src/ADLab'
    $config.CodeCoverage.OutputPath = Join-Path -Path $root -ChildPath 'coverage.xml'
    $config.Output.Verbosity = 'Detailed'
    $result = Invoke-Pester -Configuration $config
    if ($result.FailedCount -gt 0 -or $result.Result -ne 'Passed') {
        throw "$($result.FailedCount) test(s) failed."
    }
    Write-Host ('  {0} passed, coverage {1:N1}%' -f $result.PassedCount, $result.CodeCoverage.CoveragePercent)
}

if ($Task -contains 'Package') {
    if (-not $Version) { $Version = (Import-PowerShellDataFile -Path $manifestPath).ModuleVersion }
    Write-Host "== Package: $Version"
    if (Test-Path -Path $out) { Remove-Item -Path $out -Recurse -Force }
    $moduleOut = Join-Path -Path $out -ChildPath 'module/ADLab'
    New-Item -Path $moduleOut -ItemType Directory -Force | Out-Null
    Copy-Item -Path (Join-Path -Path $root -ChildPath 'src/ADLab/*') -Destination $moduleOut -Recurse
    $manifest = Join-Path -Path $moduleOut -ChildPath 'ADLab.psd1'
    (Get-Content -Path $manifest -Raw) -replace "ModuleVersion\s*=\s*'[^']+'", "ModuleVersion     = '$Version'" |
        Set-Content -Path $manifest -Encoding utf8
    Test-ModuleManifest -Path $manifest | Out-Null
    Compress-Archive -Path $moduleOut -DestinationPath (Join-Path -Path $out -ChildPath "ADLab-$Version.zip")

    $labOut = Join-Path -Path $out -ChildPath 'lab'
    New-Item -Path $labOut -ItemType Directory -Force | Out-Null
    foreach ($item in 'infra', 'scripts', 'config', 'docs', 'README.md', 'CHANGELOG.md', 'PSScriptAnalyzerSettings.psd1') {
        $source = Join-Path -Path $root -ChildPath $item
        if (Test-Path -Path $source) { Copy-Item -Path $source -Destination $labOut -Recurse }
    }
    New-Item -Path "$labOut/src", "$labOut/tests" -ItemType Directory -Force | Out-Null
    Copy-Item -Path $moduleOut -Destination "$labOut/src" -Recurse
    Copy-Item -Path (Join-Path -Path $root -ChildPath 'tests/integration') -Destination "$labOut/tests" -Recurse
    Compress-Archive -Path "$labOut/*" -DestinationPath (Join-Path -Path $out -ChildPath "ADLab-lab-$Version.zip")
    Get-ChildItem -Path $out -Filter '*.zip' | ForEach-Object -Process { Write-Host ('  {0} ({1:N0} KB)' -f $_.Name, ($_.Length / 1KB)) }
}

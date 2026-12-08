#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }
<#
    Static tests for Phase 1. They need no Azure access, so they run on any CI runner.
    Requires the Bicep CLI (bicep) or the Azure CLI (az bicep).
#>

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    $bicepFile = Join-Path -Path $repoRoot -ChildPath 'infra/main.bicep'
    $armFile = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath 'adlab-main.json'

    if (Get-Command -Name bicep -ErrorAction SilentlyContinue) {
        bicep build $bicepFile --outfile $armFile
    }
    else {
        az bicep build --file $bicepFile --outfile $armFile
    }
    $script:bicepExitCode = $LASTEXITCODE
    $script:arm = Get-Content -Path $armFile -Raw | ConvertFrom-Json
    # Bicep emits an array of resources, or an object keyed by symbolic name (languageVersion 2.0).
    $script:resources = if ($arm.resources -is [array]) {
        @($arm.resources)
    }
    else {
        @($arm.resources.PSObject.Properties.Value)
    }
}

Describe 'infra/main.bicep' {
    It 'compiles' {
        $bicepExitCode | Should -Be 0
    }

    It 'creates no public IP addresses' {
        $resources.type | Should -Not -Contain 'Microsoft.Network/publicIPAddresses'
    }

    It 'makes no role assignments (Contributor is enough)' {
        $resources.type | Should -Not -Contain 'Microsoft.Authorization/roleAssignments'
    }

    It 'uses Bastion Developer' {
        $bastion = $resources | Where-Object -FilterScript { $_.type -eq 'Microsoft.Network/bastionHosts' }
        $bastion.sku.name | Should -Be 'Developer'
    }

    It 'defaults DC01 to Windows Server 2016' {
        $arm.parameters.dc01OsSku.defaultValue | Should -Be '2016-datacenter-gensecond'
    }

    It 'puts NTDS on a data disk with host caching None' {
        $vm = $resources | Where-Object -FilterScript { $_.type -eq 'Microsoft.Compute/virtualMachines' }
        $vm.properties.storageProfile.dataDisks[0].caching | Should -Be 'None'
    }

    It 'gives DC01 a static private IP' {
        $nic = $resources | Where-Object -FilterScript { $_.type -eq 'Microsoft.Network/networkInterfaces' }
        $nic.properties.ipConfigurations[0].properties.privateIPAllocationMethod | Should -Be 'Static'
    }

    It 'schedules a nightly auto-shutdown' {
        $resources.type | Should -Contain 'Microsoft.DevTestLab/schedules'
    }
}

Describe 'PowerShell scripts' {
    BeforeDiscovery {
        $scripts = Get-ChildItem -Path (Join-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -ChildPath 'scripts') -Filter '*.ps1' -Recurse |
            ForEach-Object -Process { @{ Name = $_.Name; Path = $_.FullName } }
    }

    It '<Name> parses without errors' -ForEach $scripts {
        $errors = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$errors)
        $errors | Should -BeNullOrEmpty
    }

    It '<Name> has comment-based help' -ForEach $scripts {
        (Get-Content -Path $Path -Raw) | Should -Match '\.SYNOPSIS'
    }

    It '<Name> stops on errors' -ForEach $scripts {
        (Get-Content -Path $Path -Raw) | Should -Match "\`$ErrorActionPreference = 'Stop'"
    }

    It '<Name> contains no hard-coded password' -ForEach $scripts {
        (Get-Content -Path $Path -Raw) | Should -Not -Match '(?i)password\s*=\s*[''"][^''"]+[''"]'
    }
}

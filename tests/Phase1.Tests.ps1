#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }
<#
    Static tests for the infrastructure (Phases 1 and 5) and the scripts. They need no Azure
    access, so they run on any CI runner.
    Requires the Bicep CLI (bicep) or the Azure CLI (az bicep).
#>

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent

    function ConvertFrom-LabBicep {
        # Compiles a Bicep file to ARM JSON and returns the exit code, template and resources.
        param([string] $Path)
        $armFile = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath ("{0}.json" -f [System.IO.Path]::GetFileNameWithoutExtension($Path))
        if (Get-Command -Name bicep -ErrorAction SilentlyContinue) {
            bicep build $Path --outfile $armFile
        }
        else {
            az bicep build --file $Path --outfile $armFile
        }
        $exitCode = $LASTEXITCODE
        $template = Get-Content -Path $armFile -Raw | ConvertFrom-Json
        [pscustomobject]@{ ExitCode = $exitCode; Template = $template; Resources = @(Get-LabTemplateResource -Template $template) }
    }

    function Get-LabTemplateResource {
        # Every resource in a template, including those inside module (nested) deployments.
        # Bicep emits an array of resources, or an object keyed by symbolic name (languageVersion 2.0).
        param($Template)
        $list = if ($Template.resources -is [array]) { @($Template.resources) } else { @($Template.resources.PSObject.Properties.Value) }
        foreach ($resource in $list) {
            $resource
            if ($resource.type -eq 'Microsoft.Resources/deployments' -and $resource.properties.template) {
                Get-LabTemplateResource -Template $resource.properties.template
            }
        }
    }

    $main = ConvertFrom-LabBicep -Path (Join-Path -Path $repoRoot -ChildPath 'infra/main.bicep')
    $script:bicepExitCode = $main.ExitCode
    $script:arm = $main.Template
    $script:resources = $main.Resources
    $script:kv = ConvertFrom-LabBicep -Path (Join-Path -Path $repoRoot -ChildPath 'infra/keyvault.bicep')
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
        $module = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'infra/modules/domainController.bicep') -Raw
        $module | Should -Match "(?s)lun: 0\s+name: 'disk-\$\{name\}-ntds'.*?caching: 'None'"
    }

    It 'gives each DC a static private IP' {
        $nic = $resources | Where-Object -FilterScript { $_.type -eq 'Microsoft.Network/networkInterfaces' } | Select-Object -First 1
        $nic.properties.ipConfigurations[0].properties.privateIPAllocationMethod | Should -Be 'Static'
    }

    It 'schedules a nightly auto-shutdown' {
        $resources.type | Should -Contain 'Microsoft.DevTestLab/schedules'
    }

    It 'gives each DC a system-assigned managed identity' {
        $vm = $resources | Where-Object -FilterScript { $_.type -eq 'Microsoft.Compute/virtualMachines' } | Select-Object -First 1
        $vm.identity.type | Should -Be 'SystemAssigned'
    }

    It 'grants the DCs read-only (get) access to secrets' {
        $main = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'infra/main.bicep') -Raw
        $main | Should -Match "secrets: \[\s*'get'\s*\]"
        $main | Should -Not -Match "'(list|set|delete|purge)'"
    }

    It 'puts system state backups on their own disk (LUN 1)' {
        $module = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'infra/modules/domainController.bicep') -Raw
        $module | Should -Match 'lun: 1'
        $module | Should -Match "name: 'disk-\$\{name\}-backup'"
    }

    It 'keeps the Phase 1 resource names for DC01' {
        $module = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'infra/modules/domainController.bicep') -Raw
        foreach ($pattern in "'nic-\$\{name\}'", "'disk-\$\{name\}-os'", "'disk-\$\{name\}-ntds'", "'shutdown-computevm-\$\{name\}'") {
            $module | Should -Match $pattern
        }
    }
}

Describe 'infra/main.bicep Phase 5 upgrade' {
    It 'adds DC02 only when asked' {
        $arm.parameters.deployDc02.defaultValue | Should -BeFalse
        $arm.parameters.deployDc01.defaultValue | Should -BeTrue
    }

    It 'defaults DC02 to Windows Server 2025' {
        $arm.parameters.dc02OsSku.defaultValue | Should -Be '2025-datacenter-g2'
    }

    It 'gives DC02 its own static IP' {
        $arm.parameters.dc02PrivateIp.defaultValue | Should -Not -Be $arm.parameters.dc01PrivateIp.defaultValue
    }

    It 'deploys each DC through the same module' {
        $modules = @($resources | Where-Object -FilterScript { $_.type -eq 'Microsoft.Resources/deployments' })
        $modules.Count | Should -Be 2
    }

    It 'removes disks and NIC with the VM when a DC is retired' {
        $vm = $resources | Where-Object -FilterScript { $_.type -eq 'Microsoft.Compute/virtualMachines' } | Select-Object -First 1
        $vm.properties.storageProfile.osDisk.deleteOption | Should -Be 'Delete'
        $vm.properties.networkProfile.networkInterfaces[0].properties.deleteOption | Should -Be 'Delete'
    }

    It 'takes the admin password as a secure parameter' {
        $arm.parameters.adminPassword.type | Should -Be 'securestring'
    }
}

Describe 'infra/keyvault.bicep' {
    BeforeAll {
        $script:vault = $kv.Resources | Where-Object -FilterScript { $_.type -eq 'Microsoft.KeyVault/vaults' }
    }

    It 'compiles' {
        $kv.ExitCode | Should -Be 0
    }

    It 'uses the access policy model (Contributor cannot assign RBAC roles)' {
        $vault.properties.enableRbacAuthorization | Should -BeFalse
    }

    It 'allows Key Vault references in ARM deployments' {
        $vault.properties.enabledForTemplateDeployment | Should -BeTrue
    }

    It 'keeps soft delete on' {
        $vault.properties.enableSoftDelete | Should -BeTrue
    }

    It 'makes no role assignments' {
        $kv.Resources.type | Should -Not -Contain 'Microsoft.Authorization/roleAssignments'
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

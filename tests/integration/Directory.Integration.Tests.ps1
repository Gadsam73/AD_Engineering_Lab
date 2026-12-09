# Integration tests: run ON a domain controller after Invoke-ADLabConfiguration
# (Invoke-ADLabDirectory.ps1 -RunTests does this). Tagged so CI skips them.
# Health checks are in Health.Integration.Tests.ps1, security checks in Security.Integration.Tests.ps1.

BeforeDiscovery {
    $script:isDomainController = [bool](Get-Command -Name Get-ADDomain -ErrorAction SilentlyContinue)
}

BeforeAll {
    $root = Split-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -Parent
    Import-Module -Name ActiveDirectory, GroupPolicy
    Import-Module -Name (Join-Path -Path $root -ChildPath 'src/ADLab/ADLab.psd1') -Force
    $script:config = Import-ADLabConfig -Path (Join-Path -Path $root -ChildPath 'config')
    $script:domain = Get-ADDomain
    $script:forest = Get-ADForest
}

Describe 'Directory matches config' -Tag 'Integration' -Skip:(-not $isDomainController) {
    It 'has no drift' {
        $drift = @(Test-ADLabConfiguration -Config $config)
        ($drift | ForEach-Object -Process { "$($_.Area) $($_.Item): $($_.Issue)" }) | Should -BeNullOrEmpty
    }
}

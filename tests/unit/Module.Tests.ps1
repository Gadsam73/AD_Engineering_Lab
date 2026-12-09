# Consistency checks between the module, its manifest and the scripts that drive it.

BeforeDiscovery {
    $repoRoot = Split-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -Parent
    $script:publicFunctions = Get-ChildItem -Path (Join-Path -Path $repoRoot -ChildPath 'src/ADLab/Public') -Filter '*.ps1' |
        ForEach-Object -Process { @{ Name = $_.BaseName; Path = $_.FullName } }
}

BeforeAll {
    $repoRoot = Split-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -Parent
    $script:manifest = Import-PowerShellDataFile -Path (Join-Path -Path $repoRoot -ChildPath 'src/ADLab/ADLab.psd1')
    $script:launcher = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'scripts/Invoke-ADLabDirectory.ps1') -Raw
    $script:template = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'scripts/vm/Start-ADLabConfiguration.ps1') -Raw
    $script:upgrade = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'scripts/Invoke-ADLabUpgrade.ps1') -Raw
    $modeSet = [regex]::Match($launcher, "(?s)\[ValidateSet\(('Apply'.*?)\)\]").Groups[1].Value
    $script:modes = @([regex]::Matches($modeSet, "'(\w+)'") | ForEach-Object -Process { $_.Groups[1].Value })
}

Describe 'ADLab module manifest' {
    It 'exports <Name>' -ForEach $publicFunctions {
        $manifest.FunctionsToExport | Should -Contain $Name
    }

    It 'exports nothing that has no file in Public/' {
        foreach ($name in $manifest.FunctionsToExport) {
            Test-Path -Path (Join-Path -Path $repoRoot -ChildPath "src/ADLab/Public/$name.ps1") | Should -BeTrue -Because $name
        }
    }

    It '<Name> has comment-based help' -ForEach $publicFunctions {
        (Get-Content -Path $Path -Raw) | Should -Match '\.SYNOPSIS'
    }

    It 'stays compatible with Windows PowerShell 5.1 on the domain controllers' {
        $manifest.PowerShellVersion | Should -Be '5.1'
    }
}

Describe 'Run Command modes' {
    It 'the launcher offers the modes' {
        $modes.Count | Should -BeGreaterThan 5
    }

    It 'the DC-side template handles every mode the launcher offers' {
        foreach ($mode in $modes) {
            $template | Should -Match "'$mode'" -Because "Invoke-ADLabDirectory.ps1 offers -Mode $mode"
        }
    }

    It 'the upgrade script only uses modes that exist' {
        foreach ($used in [regex]::Matches($upgrade, '-Mode (\w+)')) {
            $modes | Should -Contain $used.Groups[1].Value
        }
    }

    It 'the template has every placeholder the launcher fills in' {
        foreach ($placeholder in '__BUNDLE__', '__MODE__', '__RUNTESTS__', '__ARGS__') {
            $template | Should -Match $placeholder
            $launcher | Should -Match $placeholder
        }
    }
}

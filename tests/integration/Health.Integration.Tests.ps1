# Phase 3: live health checks for every domain controller, run ON a DC
# (Invoke-ADLabDirectory.ps1 -Mode Test, or -RunTests after Apply). Tagged so CI skips them.
# Covers what an AD engineer checks each morning: replication, SYSVOL, DNS, FSMO, services, disk.

BeforeDiscovery {
    $script:isDomainController = [bool](Get-Command -Name Get-ADDomain -ErrorAction SilentlyContinue)
    $script:services = @('NTDS', 'DNS', 'Netlogon', 'Kdc', 'DFSR', 'W32Time', 'ADWS') | ForEach-Object -Process { @{ Name = $_ } }
}

BeforeAll {
    Import-Module -Name ActiveDirectory, GroupPolicy
    $script:domain = Get-ADDomain
    $script:forest = Get-ADForest
    $script:dcs = @(Get-ADDomainController -Filter *)
}

Describe 'Replication' -Tag 'Integration' -Skip:(-not $isDomainController) {
    It 'has no replication failures in the forest' {
        $failures = @(Get-ADReplicationFailure -Target $forest.Name -Scope Forest -ErrorAction SilentlyContinue |
                Where-Object -FilterScript { $_.FailureCount -gt 0 })
        ($failures | ForEach-Object -Process { "$($_.Server) <- $($_.Partner): $($_.LastError)" }) | Should -BeNullOrEmpty
    }

    It 'replicated every partition successfully on its last attempt' {
        if ($dcs.Count -lt 2) { Set-ItResult -Skipped -Because 'only one domain controller' }
        $bad = @(Get-ADReplicationPartnerMetadata -Target * -Scope Server -Partition * -ErrorAction SilentlyContinue |
                Where-Object -FilterScript { $_.LastReplicationResult -ne 0 })
        ($bad | ForEach-Object -Process { "$($_.Server) <- $($_.Partner) $($_.Partition): $($_.LastReplicationResult)" }) | Should -BeNullOrEmpty
    }

    It 'replicated within the last 24 hours on every link' {
        if ($dcs.Count -lt 2) { Set-ItResult -Skipped -Because 'only one domain controller' }
        $stale = @(Get-ADReplicationPartnerMetadata -Target * -Scope Server -ErrorAction SilentlyContinue |
                Where-Object -FilterScript { $_.LastReplicationSuccess -lt (Get-Date).AddHours(-24) })
        $stale.Server | Should -BeNullOrEmpty
    }
}

Describe 'SYSVOL' -Tag 'Integration' -Skip:(-not $isDomainController) {
    It 'shares SYSVOL and NETLOGON' {
        @(Get-SmbShare -Name SYSVOL, NETLOGON -ErrorAction SilentlyContinue | Sort-Object -Property Name).Name | Should -Be @('NETLOGON', 'SYSVOL')
    }

    It 'replicates SYSVOL with DFSR in the Normal state' {
        $info = Get-CimInstance -Namespace 'root/microsoftdfs' -ClassName DfsrReplicatedFolderInfo -Filter "ReplicatedFolderName = 'SYSVOL Share'"
        $info.State | Should -Be 4 -Because '4 means Normal; 2 is initial sync, 5 is in error'
    }

    It 'has a Policies folder for every GPO' {
        $policies = "\\$env:COMPUTERNAME\SYSVOL\$($domain.DNSRoot)\Policies"
        foreach ($gpo in (Get-GPO -All)) {
            Test-Path -LiteralPath (Join-Path -Path $policies -ChildPath "{$($gpo.Id)}") | Should -BeTrue -Because $gpo.DisplayName
        }
    }
}

Describe 'Domain controller services' -Tag 'Integration' -Skip:(-not $isDomainController) {
    It '<Name> is running and starts automatically' -ForEach $services {
        $service = Get-Service -Name $Name
        $service.Status | Should -Be 'Running'
        "$($service.StartType)" | Should -Be 'Automatic'
    }

    It 'passes dcdiag core tests' {
        $output = & dcdiag.exe /test:Advertising /test:Services /test:SysVolCheck /test:NetLogons /test:FsmoCheck /test:KccEvent /q
        $output | Should -BeNullOrEmpty -Because ($output -join "`n")
    }
}

Describe 'DNS' -Tag 'Integration' -Skip:(-not $isDomainController) {
    It 'publishes the <Record> SRV record' -ForEach @(
        @{ Record = '_ldap._tcp.dc._msdcs' }
        @{ Record = '_kerberos._tcp' }
        @{ Record = '_gc._tcp' }
        @{ Record = '_kpasswd._udp' }
    ) {
        $srv = @(Resolve-DnsName -Name "$Record.$($domain.DNSRoot)" -Type SRV -DnsOnly | Where-Object -FilterScript { $_.Type -eq 'SRV' })
        $srv.Count | Should -BeGreaterOrEqual $dcs.Count
    }

    It 'resolves every domain controller to its IP' {
        foreach ($dc in $dcs) {
            (Resolve-DnsName -Name $dc.HostName -Type A -DnsOnly).IPAddress | Should -Contain $dc.IPv4Address
        }
    }

    It 'forwards external names to the Azure resolver' {
        @((Get-DnsServerForwarder).IPAddress | ForEach-Object -Process { $_.IPAddressToString }) | Should -Contain '168.63.129.16'
    }

    It 'resolves an external name' {
        Resolve-DnsName -Name 'login.microsoftonline.com' -Server 127.0.0.1 -DnsOnly -QuickTimeout | Should -Not -BeNullOrEmpty
    }

    It 'stores the domain zone in AD' {
        (Get-DnsServerZone -Name $domain.DNSRoot).IsDsIntegrated | Should -BeTrue
    }
}

Describe 'FSMO roles and global catalog' -Tag 'Integration' -Skip:(-not $isDomainController) {
    It '<Role> is held by a live domain controller' -ForEach @(
        @{ Role = 'SchemaMaster' }
        @{ Role = 'DomainNamingMaster' }
        @{ Role = 'PDCEmulator' }
        @{ Role = 'RIDMaster' }
        @{ Role = 'InfrastructureMaster' }
    ) {
        $holder = if ($Role -in 'SchemaMaster', 'DomainNamingMaster') { $forest.$Role } else { $domain.$Role }
        $dcs.HostName | Should -Contain $holder
        { Get-ADDomainController -Identity $holder -Server $holder } | Should -Not -Throw
    }

    It 'every domain controller is a global catalog' {
        @($dcs | Where-Object -FilterScript { -not $_.IsGlobalCatalog }).HostName | Should -BeNullOrEmpty
    }

    It 'every domain controller runs at least Windows Server 2016' {
        foreach ($dc in $dcs) {
            [int]($dc.OperatingSystemVersion -replace '^.*\((\d+)\).*$', '$1') | Should -BeGreaterOrEqual 14393 -Because $dc.HostName
        }
    }
}

Describe 'Directory features' -Tag 'Integration' -Skip:(-not $isDomainController) {
    It 'runs at least the Windows Server 2016 functional level' {
        [int]$domain.DomainMode | Should -BeGreaterOrEqual 7
        [int]$forest.ForestMode | Should -BeGreaterOrEqual 7
    }

    It 'has the AD Recycle Bin enabled' {
        (Get-ADOptionalFeature -Filter "Name -eq 'Recycle Bin Feature'").EnabledScopes | Should -Not -BeNullOrEmpty
    }
}

Describe 'Storage' -Tag 'Integration' -Skip:(-not $isDomainController) {
    BeforeAll {
        $script:ntdsPath = (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\NTDS\Parameters').'DSA Database file'
        $script:ntdsDrive = $ntdsPath.Substring(0, 1)
    }

    It 'keeps NTDS.dit off the OS disk' {
        $ntdsDrive | Should -Not -Be 'C'
    }

    It 'has at least 20% free space on the NTDS volume' {
        $volume = Get-Volume -DriveLetter $ntdsDrive
        ($volume.SizeRemaining / $volume.Size) | Should -BeGreaterThan 0.2
    }

    It 'has at least 15% free space on C:' {
        $volume = Get-Volume -DriveLetter C
        ($volume.SizeRemaining / $volume.Size) | Should -BeGreaterThan 0.15
    }
}

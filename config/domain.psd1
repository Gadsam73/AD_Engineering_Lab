# Domain-wide settings.
@{
    # New computers land here instead of the CN=Computers container, where GPOs cannot be linked.
    ComputersContainer = 'Quarantine/Computers'

    # Fine-grained password policies (PSOs). Lower precedence wins.
    PasswordPolicies   = @(
        @{
            Name                        = 'PSO-Tier0-Admins'
            Precedence                  = 10
            AppliesTo                   = @('GG-T0-Admins')
            MinPasswordLength           = 20
            PasswordHistoryCount        = 24
            MaxPasswordAge              = '180.00:00:00'
            MinPasswordAge              = '1.00:00:00'
            LockoutThreshold            = 5
            LockoutDuration             = '00:30:00'
            LockoutObservationWindow    = '00:30:00'
            ComplexityEnabled           = $true
            ReversibleEncryptionEnabled = $false
        }
        @{
            Name                        = 'PSO-Standard-Users'
            Precedence                  = 100
            AppliesTo                   = @('Domain Users')
            MinPasswordLength           = 14
            PasswordHistoryCount        = 24
            MaxPasswordAge              = '365.00:00:00'
            MinPasswordAge              = '1.00:00:00'
            LockoutThreshold            = 10
            LockoutDuration             = '00:15:00'
            LockoutObservationWindow    = '00:15:00'
            ComplexityEnabled           = $true
            ReversibleEncryptionEnabled = $false
        }
    )

    # Delegations: least privilege instead of adding people to Account Operators or Domain Admins.
    Delegations        = @(
        @{ Group = 'GG-T2-Helpdesk'; Path = 'Corp/Users'; Right = 'ResetPasswordAndUnlock' }
    )

    # Phase 6 hardening. Ordinary users may not join computers to the domain (default is 10).
    MachineAccountQuota = 0

    # krbtgt: rotate at least this often (Reset-ADLabKrbtgtPassword, run twice per rotation).
    KrbtgtMaxPasswordAgeDays = 180

    # Windows LAPS. Needs a Windows Server 2019+ domain controller for the schema update, so it
    # is skipped on the Windows Server 2016 forest and applied after the Phase 5 upgrade.
    Laps = @{
        Enabled  = $true
        Scopes   = @(
            @{ Path = 'Corp/Workstations'; Readers = @('GG-T2-Helpdesk') }
            @{ Path = 'Admin/Tier1/Servers'; Readers = @('GG-T1-ServerAdmins') }
        )
    }
}

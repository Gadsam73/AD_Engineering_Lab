# GPO baseline as code. Each GPO is created if missing, its registry settings are enforced,
# and it is linked to the listed OUs (paths as in ous.psd1; 'Domain Controllers' is the built-in OU).
# Settings can be registry values (Settings), user rights (UserRights: right -> groups, written
# to the GPO's GptTmpl.inf) or advanced audit policy (AuditPolicy: subcategory -> Success,
# Failure or SuccessAndFailure, written to audit.csv).
@{
    Gpos = @(
        @{
            Name     = 'ADLab - Disable LLMNR'
            Comment  = 'Stops LLMNR name poisoning (Responder-style credential capture).'
            Links    = @('Domain Controllers', 'Admin/Tier0/Devices', 'Admin/Tier1/Servers', 'Corp/Workstations')
            Settings = @(
                @{ Key = 'HKLM\Software\Policies\Microsoft\Windows NT\DNSClient'; ValueName = 'EnableMulticast'; Type = 'DWord'; Value = 0 }
            )
        }
        @{
            Name     = 'ADLab - Require SMB Signing'
            Comment  = 'Blocks SMB relay attacks.'
            Links    = @('Domain Controllers', 'Admin/Tier0/Devices', 'Admin/Tier1/Servers', 'Corp/Workstations')
            Settings = @(
                @{ Key = 'HKLM\System\CurrentControlSet\Services\LanmanWorkstation\Parameters'; ValueName = 'RequireSecuritySignature'; Type = 'DWord'; Value = 1 }
                @{ Key = 'HKLM\System\CurrentControlSet\Services\LanmanServer\Parameters'; ValueName = 'RequireSecuritySignature'; Type = 'DWord'; Value = 1 }
            )
        }
        @{
            Name     = 'ADLab - Credential Protection'
            Comment  = 'No cleartext WDigest credentials in memory; LSASS runs as a protected process.'
            Links    = @('Domain Controllers', 'Admin/Tier0/Devices', 'Admin/Tier1/Servers', 'Corp/Workstations')
            Settings = @(
                @{ Key = 'HKLM\System\CurrentControlSet\Control\SecurityProviders\WDigest'; ValueName = 'UseLogonCredential'; Type = 'DWord'; Value = 0 }
                @{ Key = 'HKLM\System\CurrentControlSet\Control\Lsa'; ValueName = 'RunAsPPL'; Type = 'DWord'; Value = 1 }
            )
        }
        @{
            Name     = 'ADLab - PowerShell Script Block Logging'
            Comment  = 'Logs PowerShell script blocks (event 4104) for detection.'
            Links    = @('Domain Controllers', 'Admin/Tier0/Devices', 'Admin/Tier1/Servers', 'Corp/Workstations')
            Settings = @(
                @{ Key = 'HKLM\Software\Policies\Microsoft\Windows\PowerShell\ScriptBlockLogging'; ValueName = 'EnableScriptBlockLogging'; Type = 'DWord'; Value = 1 }
            )
        }
        @{
            Name       = 'ADLab - Tier 0 Logon Restrictions'
            Comment    = 'Tier 0 credentials never touch Tier 1 or Tier 2 machines, so they cannot be stolen there.'
            Links      = @('Admin/Tier1/Servers', 'Corp/Workstations')
            Settings   = @()
            UserRights = @{
                SeDenyNetworkLogonRight           = @('GG-T0-Admins', 'Domain Admins', 'Enterprise Admins', 'Schema Admins')
                SeDenyInteractiveLogonRight       = @('GG-T0-Admins', 'Domain Admins', 'Enterprise Admins', 'Schema Admins')
                SeDenyRemoteInteractiveLogonRight = @('GG-T0-Admins', 'Domain Admins', 'Enterprise Admins', 'Schema Admins')
                SeDenyBatchLogonRight             = @('GG-T0-Admins', 'Domain Admins', 'Enterprise Admins', 'Schema Admins')
                SeDenyServiceLogonRight           = @('GG-T0-Admins', 'Domain Admins', 'Enterprise Admins', 'Schema Admins')
            }
        }
        @{
            Name       = 'ADLab - Tier 1 Logon Restrictions'
            Comment    = 'Server admins do not log on to workstations.'
            Links      = @('Corp/Workstations')
            Settings   = @()
            UserRights = @{
                SeDenyNetworkLogonRight           = @('GG-T1-ServerAdmins')
                SeDenyInteractiveLogonRight       = @('GG-T1-ServerAdmins')
                SeDenyRemoteInteractiveLogonRight = @('GG-T1-ServerAdmins')
            }
        }
        @{
            Name       = 'ADLab - Tier 0 Asset Protection'
            Comment    = 'Lower tiers cannot sign in to domain controllers or Tier 0 devices. Network logon stays allowed so LDAP tools keep working.'
            Links      = @('Domain Controllers', 'Admin/Tier0/Devices')
            Settings   = @()
            UserRights = @{
                SeDenyInteractiveLogonRight       = @('GG-T1-ServerAdmins', 'GG-T2-Helpdesk')
                SeDenyRemoteInteractiveLogonRight = @('GG-T1-ServerAdmins', 'GG-T2-Helpdesk')
                SeDenyBatchLogonRight             = @('GG-T1-ServerAdmins', 'GG-T2-Helpdesk')
                SeDenyServiceLogonRight           = @('GG-T1-ServerAdmins', 'GG-T2-Helpdesk')
            }
        }
        @{
            Name        = 'ADLab - Advanced Audit Policy'
            Comment     = 'Events needed to detect credential attacks, privilege changes and DCSync.'
            Links       = @('Domain Controllers', 'Admin/Tier0/Devices', 'Admin/Tier1/Servers', 'Corp/Workstations')
            Settings    = @()
            AuditPolicy = @{
                'Credential Validation'              = 'SuccessAndFailure'
                'Kerberos Authentication Service'    = 'SuccessAndFailure'
                'Kerberos Service Ticket Operations' = 'SuccessAndFailure'
                'Computer Account Management'        = 'SuccessAndFailure'
                'Security Group Management'          = 'SuccessAndFailure'
                'User Account Management'            = 'SuccessAndFailure'
                'Directory Service Access'           = 'SuccessAndFailure'
                'Directory Service Changes'          = 'SuccessAndFailure'
                'Logon'                              = 'SuccessAndFailure'
                'Special Logon'                      = 'Success'
                'Account Lockout'                    = 'Failure'
                'Audit Policy Change'                = 'SuccessAndFailure'
                'Process Creation'                   = 'Success'
                'Sensitive Privilege Use'            = 'SuccessAndFailure'
            }
        }
        @{
            Name     = 'ADLab - Windows LAPS'
            Comment  = 'Unique, rotated local admin passwords, encrypted in AD. Takes effect once LAPS is enabled (Phase 6, after the 2025 upgrade).'
            Links    = @('Admin/Tier1/Servers', 'Corp/Workstations')
            Settings = @(
                @{ Key = 'HKLM\Software\Microsoft\Windows\CurrentVersion\Policies\LAPS'; ValueName = 'BackupDirectory'; Type = 'DWord'; Value = 2 }
                @{ Key = 'HKLM\Software\Microsoft\Windows\CurrentVersion\Policies\LAPS'; ValueName = 'PasswordAgeDays'; Type = 'DWord'; Value = 30 }
                @{ Key = 'HKLM\Software\Microsoft\Windows\CurrentVersion\Policies\LAPS'; ValueName = 'PasswordLength'; Type = 'DWord'; Value = 20 }
                @{ Key = 'HKLM\Software\Microsoft\Windows\CurrentVersion\Policies\LAPS'; ValueName = 'PasswordComplexity'; Type = 'DWord'; Value = 4 }
                @{ Key = 'HKLM\Software\Microsoft\Windows\CurrentVersion\Policies\LAPS'; ValueName = 'ADPasswordEncryptionEnabled'; Type = 'DWord'; Value = 1 }
            )
        }
    )
}

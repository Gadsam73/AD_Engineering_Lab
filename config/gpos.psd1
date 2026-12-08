# GPO baseline as code. Each GPO is created if missing, its registry settings are enforced,
# and it is linked to the listed OUs (paths as in ous.psd1; 'Domain Controllers' is the built-in OU).
# User rights assignments and advanced audit policy need security templates and come in Phase 6.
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
    )
}

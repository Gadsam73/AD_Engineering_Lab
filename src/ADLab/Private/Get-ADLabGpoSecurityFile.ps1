function Get-ADLabGpoSecurityFile {
    <#
    .SYNOPSIS
        Works out which security settings files a GPO should contain (path, content, encoding and
        the client-side extension each needs). Shared by Set-ADLabGpoSecurityPolicy and
        Test-ADLabConfiguration so both judge the GPO the same way.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)] [string] $GpoRoot,
        [hashtable] $UserRights = @{},
        [hashtable] $AuditPolicy = @{}
    )
    $securityCse = '[{827D319E-6EAC-11D2-A4EA-00C04F79F83A}{803E14A0-B4FB-11D0-A0D0-00A0C90F574B}]'
    $auditCse = '[{F3CCC681-B74C-4060-9F26-CD84525DCA2A}{0F3F3735-573D-9804-99E4-AB2A69BA5FD4}]'

    if ($UserRights.Count -gt 0 -or $AuditPolicy.Count -gt 0) {
        $rights = @{}
        foreach ($right in $UserRights.Keys) {
            $rights[$right] = @(foreach ($name in $UserRights[$right]) {
                    # -Filter returns nothing for a missing group; -Identity would throw an AD error.
                    $group = Get-ADGroup -Filter "SamAccountName -eq '$name'"
                    if (-not $group) { throw "Group '$name' (for $right) does not exist." }
                    $group.SID.Value
                })
        }
        $registry = @{}
        if ($AuditPolicy.Count -gt 0) {
            # Advanced audit policy only wins over legacy audit settings with this option on.
            $registry['MACHINE\System\CurrentControlSet\Control\Lsa\SCENoApplyLegacyAuditPolicy'] = '4,1'
        }
        @{
            Path     = [System.IO.Path]::Combine($GpoRoot, 'Machine', 'Microsoft', 'Windows NT', 'SecEdit', 'GptTmpl.inf')
            Content  = ConvertTo-ADLabGptTmpl -PrivilegeRight $rights -RegistryValue $registry
            Encoding = 'Unicode'
            Cse      = $securityCse
        }
    }
    if ($AuditPolicy.Count -gt 0) {
        @{
            Path     = [System.IO.Path]::Combine($GpoRoot, 'Machine', 'Microsoft', 'Windows NT', 'Audit', 'audit.csv')
            Content  = ConvertTo-ADLabAuditCsv -AuditPolicy $AuditPolicy
            Encoding = 'ASCII'
            Cse      = $auditCse
        }
    }
}

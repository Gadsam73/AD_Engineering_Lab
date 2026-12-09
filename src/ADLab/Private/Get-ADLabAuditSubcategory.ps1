function Get-ADLabAuditSubcategory {
    <#
    .SYNOPSIS
        Returns the advanced audit subcategories ADLab supports, keyed by name, with their GUIDs
        (MS-GPAC 2.2.1.2). The GUID is what Windows applies; the name is for people.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param()
    @{
        'Credential Validation'              = '{0CCE923F-69AE-11D9-BED3-505054503030}'
        'Kerberos Authentication Service'    = '{0CCE9242-69AE-11D9-BED3-505054503030}'
        'Kerberos Service Ticket Operations' = '{0CCE9240-69AE-11D9-BED3-505054503030}'
        'Computer Account Management'        = '{0CCE9236-69AE-11D9-BED3-505054503030}'
        'Security Group Management'          = '{0CCE9237-69AE-11D9-BED3-505054503030}'
        'User Account Management'            = '{0CCE9235-69AE-11D9-BED3-505054503030}'
        'Other Account Management Events'    = '{0CCE923A-69AE-11D9-BED3-505054503030}'
        'Directory Service Access'           = '{0CCE923B-69AE-11D9-BED3-505054503030}'
        'Directory Service Changes'          = '{0CCE923C-69AE-11D9-BED3-505054503030}'
        'Logon'                              = '{0CCE9215-69AE-11D9-BED3-505054503030}'
        'Special Logon'                      = '{0CCE921B-69AE-11D9-BED3-505054503030}'
        'Account Lockout'                    = '{0CCE9217-69AE-11D9-BED3-505054503030}'
        'Audit Policy Change'                = '{0CCE922F-69AE-11D9-BED3-505054503030}'
        'Process Creation'                   = '{0CCE922B-69AE-11D9-BED3-505054503030}'
        'Sensitive Privilege Use'            = '{0CCE9228-69AE-11D9-BED3-505054503030}'
    }
}

function ConvertTo-ADLabAuditCsv {
    <#
    .SYNOPSIS
        Builds the audit.csv that carries a GPO's advanced audit policy.

    .PARAMETER AuditPolicy
        Hashtable: subcategory name -> Success, Failure, SuccessAndFailure or None.

    .EXAMPLE
        ConvertTo-ADLabAuditCsv -AuditPolicy @{ 'Credential Validation' = 'SuccessAndFailure' }
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)] [hashtable] $AuditPolicy
    )
    $subcategories = Get-ADLabAuditSubcategory
    $settings = @{
        None              = @{ Text = 'No Auditing'; Value = 0 }
        Success           = @{ Text = 'Success'; Value = 1 }
        Failure           = @{ Text = 'Failure'; Value = 2 }
        SuccessAndFailure = @{ Text = 'Success and Failure'; Value = 3 }
    }
    $lines = New-Object -TypeName System.Collections.Generic.List[string]
    $lines.Add('Machine Name,Policy Target,Subcategory,Subcategory GUID,Inclusion Setting,Exclusion Setting,Setting Value')
    foreach ($name in ($AuditPolicy.Keys | Sort-Object)) {
        if (-not $subcategories.ContainsKey($name)) { throw "Unknown audit subcategory '$name'." }
        $setting = $settings[[string]$AuditPolicy[$name]]
        if (-not $setting) { throw "Audit setting for '$name' must be None, Success, Failure or SuccessAndFailure." }
        $lines.Add(",System,Audit $name,$($subcategories[$name].ToLower()),$($setting.Text),,$($setting.Value)")
    }
    ($lines -join "`r`n") + "`r`n"
}

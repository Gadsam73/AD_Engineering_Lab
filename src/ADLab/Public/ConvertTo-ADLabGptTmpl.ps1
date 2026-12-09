function ConvertTo-ADLabGptTmpl {
    <#
    .SYNOPSIS
        Builds the text of a GPO security template (GptTmpl.inf) for user rights and registry
        security options.

    .PARAMETER PrivilegeRight
        Hashtable: right name (for example SeDenyInteractiveLogonRight) -> array of SIDs.

    .PARAMETER RegistryValue
        Hashtable: registry path (MACHINE\...) -> 'type,value' as secedit writes it, for example
        'MACHINE\System\CurrentControlSet\Control\Lsa\SCENoApplyLegacyAuditPolicy' -> '4,1'.

    .EXAMPLE
        ConvertTo-ADLabGptTmpl -PrivilegeRight @{ SeDenyInteractiveLogonRight = @('S-1-5-32-548') }
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [hashtable] $PrivilegeRight = @{},
        [hashtable] $RegistryValue = @{}
    )
    $lines = New-Object -TypeName System.Collections.Generic.List[string]
    $lines.Add('[Unicode]')
    $lines.Add('Unicode=yes')
    $lines.Add('[Version]')
    $lines.Add('signature="$CHICAGO$"')
    $lines.Add('Revision=1')
    if ($PrivilegeRight.Count -gt 0) {
        $lines.Add('[Privilege Rights]')
        foreach ($right in ($PrivilegeRight.Keys | Sort-Object)) {
            if ($right -notmatch '^Se[A-Za-z]+(Right|Privilege)$') { throw "'$right' is not a user right name." }
            $sids = @($PrivilegeRight[$right] | ForEach-Object -Process { "*$_" } | Sort-Object -Unique)
            $lines.Add("$right = $($sids -join ',')")
        }
    }
    if ($RegistryValue.Count -gt 0) {
        $lines.Add('[Registry Values]')
        foreach ($path in ($RegistryValue.Keys | Sort-Object)) {
            $lines.Add("$path=$($RegistryValue[$path])")
        }
    }
    ($lines -join "`r`n") + "`r`n"
}

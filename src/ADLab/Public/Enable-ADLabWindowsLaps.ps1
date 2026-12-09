function Enable-ADLabWindowsLaps {
    <#
    .SYNOPSIS
        Prepares Active Directory for Windows LAPS: schema, computer self-permissions and
        read permissions for the listed groups.

    .DESCRIPTION
        Needs the LAPS PowerShell module, which ships with Windows Server 2019 and later, so on
        the Windows Server 2016 forest this reports a skip instead of failing. The schema update
        needs Schema Admins rights; pass -Credential when running as SYSTEM (Run Command).
        The client side (backup to AD, password age, encryption) comes from the
        'ADLab - Windows LAPS' GPO.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'LAPS is an acronym (Local Administrator Password Solution), not a plural.')]
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)] [object[]] $Scope,
        [Parameter(Mandatory)] [string] $DomainDN,
        [pscredential] $Credential
    )
    if (-not (Get-Command -Name Update-LapsADSchema -ErrorAction SilentlyContinue)) {
        New-ADLabChange -Area 'LAPS' -Action 'Skipped' -Target 'Windows LAPS' -Detail 'LAPS module not found: run on a Windows Server 2019+ domain controller'
        return
    }

    $schemaNC = (Get-ADRootDSE).schemaNamingContext
    $hasSchema = Get-ADObject -SearchBase $schemaNC -Filter "lDAPDisplayName -eq 'msLAPS-Password'"
    if (-not $hasSchema) {
        if ($PSCmdlet.ShouldProcess($schemaNC, 'Extend schema for Windows LAPS')) {
            Invoke-ADLabAsUser -Credential $Credential -ScriptBlock { Update-LapsADSchema -Confirm:$false }
        }
        New-ADLabChange -Area 'LAPS' -Action 'SchemaExtended' -Target $schemaNC
    }

    foreach ($item in $Scope) {
        $ouDN = ConvertTo-ADLabDistinguishedName -Path $item.Path -DomainDN $DomainDN
        if ($PSCmdlet.ShouldProcess($ouDN, "Allow computers to write LAPS passwords; readers: $($item.Readers -join ', ')")) {
            # Both cmdlets are idempotent: they add the access rules only if missing.
            Invoke-ADLabAsUser -Credential $Credential -ArgumentList $ouDN, $item.Readers -ScriptBlock {
                param($Ou, $Readers)
                Set-LapsADComputerSelfPermission -Identity $Ou | Out-Null
                Set-LapsADReadPasswordPermission -Identity $Ou -AllowedPrincipals $Readers | Out-Null
            }
        }
        New-ADLabChange -Area 'LAPS' -Action 'PermissionsSet' -Target $ouDN -Detail ($item.Readers -join ', ')
    }
}

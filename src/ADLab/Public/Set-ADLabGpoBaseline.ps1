function Set-ADLabGpoBaseline {
    <#
    .SYNOPSIS
        Creates the baseline GPOs, enforces their registry settings and links them.

    .DESCRIPTION
        GPO as code: the desired settings live in config/gpos.psd1. A setting is only written
        when its current value differs, so running it again creates no new GPO versions.
        Backup-ADLabGpo exports the result for review in Git.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]] $Gpo,
        [Parameter(Mandatory)] [string] $DomainDN,

        # Needed only for GPOs with UserRights or AuditPolicy (SYSVOL path).
        [string] $DnsRoot = ''
    )
    foreach ($item in $Gpo) {
        $existing = Get-ADLabGpo -Name $item.Name
        $isNew = -not $existing
        if ($isNew) {
            if ($PSCmdlet.ShouldProcess($item.Name, 'Create GPO')) {
                $existing = New-GPO -Name $item.Name -Comment $item.Comment
                # Computer settings only: skip user-side processing.
                $existing.GpoStatus = 'UserSettingsDisabled'
            }
            New-ADLabChange -Area 'GPO' -Action 'Created' -Target $item.Name
        }

        foreach ($setting in $item.Settings) {
            $current = $null
            if (-not $isNew) {
                $current = Get-GPRegistryValue -Name $item.Name -Key $setting.Key -ValueName $setting.ValueName -ErrorAction SilentlyContinue
            }
            if ($current -and "$($current.Value)" -eq "$($setting.Value)" -and "$($current.Type)" -eq "$($setting.Type)") { continue }
            if ($PSCmdlet.ShouldProcess($item.Name, "Set $($setting.Key)\$($setting.ValueName) = $($setting.Value)")) {
                Set-GPRegistryValue -Name $item.Name -Key $setting.Key -ValueName $setting.ValueName -Type $setting.Type -Value $setting.Value | Out-Null
            }
            New-ADLabChange -Area 'GPO' -Action 'SettingApplied' -Target $item.Name -Detail "$($setting.ValueName)=$($setting.Value)"
        }

        if ($item['UserRights'] -or $item['AuditPolicy']) {
            if (-not $DnsRoot) { throw "GPO '$($item.Name)' has security settings; pass -DnsRoot." }
            $securityParams = @{ GpoName = $item.Name; DnsRoot = $DnsRoot; DomainDN = $DomainDN }
            if ($item['UserRights']) { $securityParams.UserRights = $item['UserRights'] }
            if ($item['AuditPolicy']) { $securityParams.AuditPolicy = $item['AuditPolicy'] }
            Set-ADLabGpoSecurityPolicy @securityParams
        }

        foreach ($link in $item.Links) {
            $targetDN = ConvertTo-ADLabDistinguishedName -Path $link -DomainDN $DomainDN
            $linked = $false
            if (-not $isNew) {
                # The OU may not exist yet when previewing a fresh domain with -WhatIf.
                $inheritance = $null
                try { $inheritance = Get-GPInheritance -Target $targetDN -ErrorAction SilentlyContinue }
                catch { Write-Verbose "Cannot read links of $($targetDN): $($_.Exception.Message)" }
                if ($inheritance) {
                    $linked = @($inheritance.GpoLinks | Where-Object -FilterScript { $_.DisplayName -eq $item.Name }).Count -gt 0
                }
            }
            if ($linked) { continue }
            if ($PSCmdlet.ShouldProcess($targetDN, "Link GPO $($item.Name)")) {
                New-GPLink -Name $item.Name -Target $targetDN -LinkEnabled Yes | Out-Null
            }
            New-ADLabChange -Area 'GPO' -Action 'Linked' -Target $item.Name -Detail $targetDN
        }
    }
}

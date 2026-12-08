function Set-ADLabPasswordPolicy {
    <#
    .SYNOPSIS
        Creates or updates fine-grained password policies (PSOs) and their targets.

    .DESCRIPTION
        PSOs are used instead of editing the Default Domain Policy GPO, which would need its
        security template (GptTmpl.inf) changed. Tier 0 admins get a stricter policy than users.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]] $Policy
    )
    $settingNames = @('Precedence', 'MinPasswordLength', 'PasswordHistoryCount', 'MaxPasswordAge', 'MinPasswordAge',
        'LockoutThreshold', 'LockoutDuration', 'LockoutObservationWindow', 'ComplexityEnabled', 'ReversibleEncryptionEnabled')

    foreach ($item in $Policy) {
        $settings = @{}
        foreach ($name in $settingNames) {
            $value = $item[$name]
            if ($name -like '*Age' -or $name -like 'Lockout[DO]*') { $value = [timespan]$value }
            $settings[$name] = $value
        }

        $existing = Get-ADFineGrainedPasswordPolicy -Filter "Name -eq '$($item.Name)'"
        if (-not $existing) {
            if ($PSCmdlet.ShouldProcess($item.Name, 'Create password policy')) {
                New-ADFineGrainedPasswordPolicy -Name $item.Name -ProtectedFromAccidentalDeletion $true @settings
            }
            New-ADLabChange -Area 'PasswordPolicy' -Action 'Created' -Target $item.Name
        }
        else {
            $drift = @($settingNames | Where-Object -FilterScript { "$($existing.$_)" -ne "$($settings[$_])" })
            if ($drift.Count -gt 0) {
                if ($PSCmdlet.ShouldProcess($item.Name, "Update $($drift -join ', ')")) {
                    Set-ADFineGrainedPasswordPolicy -Identity $item.Name @settings
                }
                New-ADLabChange -Area 'PasswordPolicy' -Action 'Updated' -Target $item.Name -Detail ($drift -join ', ')
            }
        }

        $appliedTo = @()
        if ($existing) {
            $appliedTo = @(Get-ADFineGrainedPasswordPolicySubject -Identity $item.Name | ForEach-Object -Process { $_.Name })
        }
        foreach ($subject in $item.AppliesTo) {
            if ($appliedTo -contains $subject) { continue }
            if ($PSCmdlet.ShouldProcess($item.Name, "Apply to $subject")) {
                Add-ADFineGrainedPasswordPolicySubject -Identity $item.Name -Subjects $subject
            }
            New-ADLabChange -Area 'PasswordPolicy' -Action 'Applied' -Target $item.Name -Detail $subject
        }
    }
}

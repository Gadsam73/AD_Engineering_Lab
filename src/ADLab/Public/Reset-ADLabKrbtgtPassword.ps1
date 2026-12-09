function Reset-ADLabKrbtgtPassword {
    <#
    .SYNOPSIS
        Resets the krbtgt password once, safely. Run it twice, at least 10 hours apart, for a full
        rotation (or twice in a row during a compromise, accepting that tickets are invalidated).

    .DESCRIPTION
        krbtgt signs every Kerberos ticket. Its password keeps the current and the previous key,
        so one reset leaves old tickets valid and two resets invalidate them all.
        Safety checks before a reset:
          - every DC replicated successfully (a DC that misses the reset breaks authentication)
          - the last reset is older than the maximum ticket lifetime (default 10 hours), unless
            -Force is given
        After the reset it forces replication of the krbtgt object to every DC.
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    [OutputType([pscustomobject])]
    param(
        [ValidateRange(1, 168)]
        [int] $MinimumHoursSinceLastReset = 10,
        [switch] $Force,
        [pscredential] $Credential
    )
    $credentialParams = @{}
    if ($Credential) { $credentialParams.Credential = $Credential }

    $krbtgt = Get-ADUser -Identity 'krbtgt' -Properties PasswordLastSet
    $hoursSince = ((Get-Date) - $krbtgt.PasswordLastSet).TotalHours
    if ($hoursSince -lt $MinimumHoursSinceLastReset -and -not $Force) {
        throw ("krbtgt was reset {0:N1} hours ago. Wait until {1} hours have passed so existing tickets expire, or use -Force during an incident." -f $hoursSince, $MinimumHoursSinceLastReset)
    }

    $domainControllers = @(Get-ADDomainController -Filter *)
    $failures = @(Get-ADReplicationFailure -Target (Get-ADDomain).DNSRoot -Scope Domain -ErrorAction SilentlyContinue |
            Where-Object -FilterScript { $_.FailureCount -gt 0 })
    if ($failures.Count -gt 0) {
        throw "Replication failures on $(@($failures.Server | Sort-Object -Unique) -join ', '). Fix replication before resetting krbtgt."
    }

    if ($PSCmdlet.ShouldProcess('krbtgt', 'Reset password (invalidates the older Kerberos key)')) {
        Set-ADAccountPassword -Identity $krbtgt.DistinguishedName -Reset -NewPassword (New-ADLabRandomPassword -Length 64) @credentialParams
        foreach ($dc in $domainControllers) {
            if ($dc.HostName -eq $domainControllers[0].HostName) { continue }
            Sync-ADObject -Object $krbtgt.DistinguishedName -Source $domainControllers[0].HostName -Destination $dc.HostName @credentialParams
        }
    }
    New-ADLabChange -Area 'Kerberos' -Action 'KrbtgtReset' -Target 'krbtgt' -Detail ("previous reset {0:yyyy-MM-dd HH:mm}, replicated to {1} DC(s)" -f $krbtgt.PasswordLastSet, $domainControllers.Count)
}

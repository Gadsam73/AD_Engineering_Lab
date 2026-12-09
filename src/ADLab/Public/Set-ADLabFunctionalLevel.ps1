function Set-ADLabFunctionalLevel {
    <#
    .SYNOPSIS
        Raises the domain, then the forest functional level, after checking every DC runs an OS
        that supports it.

    .DESCRIPTION
        Raising the level is the last step of an upgrade and cannot be undone below the oldest
        level the new features need, so it checks first and asks for confirmation.
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)] [ValidateSet('Windows2016', 'Windows2025')] [string] $Level,
        [pscredential] $Credential
    )
    $credentialParams = @{}
    if ($Credential) { $credentialParams.Credential = $Credential }
    $minimumBuild = @{ Windows2016 = 14393; Windows2025 = 26100 }[$Level]

    $tooOld = @(Get-ADDomainController -Filter * | Where-Object -FilterScript {
            [int]($_.OperatingSystemVersion -replace '^.*\((\d+)\).*$', '$1') -lt $minimumBuild
        })
    if ($tooOld.Count -gt 0) {
        throw "These DCs run an older OS than $Level needs: $(@($tooOld.HostName) -join ', ')."
    }

    $domain = Get-ADDomain
    $forest = Get-ADForest
    $domainMode = "$($Level)Domain"
    $forestMode = "$($Level)Forest"
    if ("$($domain.DomainMode)" -ne $domainMode) {
        if ($PSCmdlet.ShouldProcess($domain.DNSRoot, "Raise domain functional level to $domainMode")) {
            Set-ADDomainMode -Identity $domain.DNSRoot -DomainMode $domainMode -Confirm:$false @credentialParams
        }
        New-ADLabChange -Area 'Upgrade' -Action 'DomainLevelRaised' -Target $domain.DNSRoot -Detail "$($domain.DomainMode) -> $domainMode"
    }
    if ("$($forest.ForestMode)" -ne $forestMode) {
        if ($PSCmdlet.ShouldProcess($forest.Name, "Raise forest functional level to $forestMode")) {
            Set-ADForestMode -Identity $forest.Name -ForestMode $forestMode -Confirm:$false @credentialParams
        }
        New-ADLabChange -Area 'Upgrade' -Action 'ForestLevelRaised' -Target $forest.Name -Detail "$($forest.ForestMode) -> $forestMode"
    }
}

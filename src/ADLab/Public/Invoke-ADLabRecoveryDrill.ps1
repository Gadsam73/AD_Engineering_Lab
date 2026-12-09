function Invoke-ADLabRecoveryDrill {
    <#
    .SYNOPSIS
        Breaks something on purpose, recovers it with ADLab, and reports how long it took.

    .DESCRIPTION
        Scenarios:
          DeletedOU  Deletes an OU tree (users included), restores it from the Recycle Bin with
                     Restore-ADLabDeletedObject, and checks nothing is missing.
          GpoTamper  Changes a baseline GPO setting by hand, shows Test-ADLabConfiguration
                     catching it, and reverts it with Set-ADLabGpoBaseline.
        Each run returns the timings and checks, which go straight into docs/rca and the README.
        Lab only: this deletes real objects.
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)] [ValidateSet('DeletedOU', 'GpoTamper')] [string] $Scenario,
        [Parameter(Mandatory)] [pscustomobject] $Config,
        [string] $OUPath = 'Corp/Users/Finance',
        [string] $GpoName = 'ADLab - Disable LLMNR'
    )
    $domain = Get-ADDomain
    $domainDN = $domain.DistinguishedName
    $steps = New-Object -TypeName System.Collections.Generic.List[object]
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    $mark = { param($Step, $Detail) $steps.Add([pscustomobject]@{ Step = $Step; Seconds = [math]::Round($clock.Elapsed.TotalSeconds, 1); Detail = $Detail }) }

    if (-not $PSCmdlet.ShouldProcess("$Scenario in $($domain.DNSRoot)", 'Run destructive recovery drill')) { return }

    switch ($Scenario) {
        'DeletedOU' {
            $ouDN = ConvertTo-ADLabDistinguishedName -Path $OUPath -DomainDN $domainDN
            $before = @(Get-ADObject -SearchBase $ouDN -Filter *).Count
            & $mark 'Baseline' "$before object(s) under $ouDN"

            Get-ADOrganizationalUnit -SearchBase $ouDN -Filter * | Set-ADObject -ProtectedFromAccidentalDeletion $false
            Remove-ADObject -Identity $ouDN -Recursive -Confirm:$false
            & $mark 'Deleted' $ouDN

            Restore-ADLabDeletedObject -DistinguishedName $ouDN -Confirm:$false | Out-Null
            Get-ADOrganizationalUnit -SearchBase $ouDN -Filter * | Set-ADObject -ProtectedFromAccidentalDeletion $true
            $after = @(Get-ADObject -SearchBase $ouDN -Filter *).Count
            & $mark 'Restored' "$after object(s) back"

            $drift = @(Test-ADLabConfiguration -Config $Config)
            & $mark 'Verified' "$($drift.Count) drift finding(s)"
            $passed = ($after -eq $before) -and ($drift.Count -eq 0)
        }
        'GpoTamper' {
            $gpo = $Config.Gpos | Where-Object -FilterScript { $_.Name -eq $GpoName } | Select-Object -First 1
            if (-not $gpo -or -not $gpo.Settings) { throw "GPO '$GpoName' with registry settings not found in config." }
            $setting = $gpo.Settings[0]
            Set-GPRegistryValue -Name $GpoName -Key $setting.Key -ValueName $setting.ValueName -Type $setting.Type -Value ([int]$setting.Value + 1) | Out-Null
            & $mark 'Tampered' "$($setting.ValueName) changed by hand"

            $detected = @(Test-ADLabConfiguration -Config $Config | Where-Object -FilterScript { $_.Area -eq 'GPO' -and $_.Item -eq $GpoName })
            & $mark 'Detected' "$($detected.Count) finding(s)"

            Set-ADLabGpoBaseline -Gpo @($gpo) -DomainDN $domainDN -DnsRoot $domain.DNSRoot -Confirm:$false | Out-Null
            $remaining = @(Test-ADLabConfiguration -Config $Config | Where-Object -FilterScript { $_.Area -eq 'GPO' -and $_.Item -eq $GpoName })
            & $mark 'Reverted' "$($remaining.Count) finding(s) left"
            $passed = ($detected.Count -gt 0) -and ($remaining.Count -eq 0)
        }
    }

    [pscustomobject]@{
        PSTypeName   = 'ADLab.DrillResult'
        Scenario     = $Scenario
        Passed       = $passed
        TotalSeconds = [math]::Round($clock.Elapsed.TotalSeconds, 1)
        Steps        = $steps.ToArray()
    }
}

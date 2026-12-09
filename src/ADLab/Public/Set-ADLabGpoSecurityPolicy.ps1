function Set-ADLabGpoSecurityPolicy {
    <#
    .SYNOPSIS
        Writes user rights (GptTmpl.inf) and advanced audit policy (audit.csv) into a GPO.

    .DESCRIPTION
        The GroupPolicy module has no cmdlets for these, so ADLab writes the files into the GPO's
        SYSVOL folder, registers the client-side extensions in gPCMachineExtensionNames and raises
        the GPO version in both AD and GPT.INI so clients pick up the change. A file is only
        rewritten when its content differs, so a second run changes nothing.
        Group names are resolved to SIDs at run time.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)] [string] $GpoName,
        [hashtable] $UserRights = @{},
        [hashtable] $AuditPolicy = @{},
        [Parameter(Mandatory)] [string] $DnsRoot,
        [Parameter(Mandatory)] [string] $DomainDN
    )
    $gpo = Get-ADLabGpo -Name $GpoName
    if (-not $gpo) {
        if ($WhatIfPreference) {
            New-ADLabChange -Area 'GPO' -Action 'SecurityPolicyApplied' -Target $GpoName -Detail 'after the GPO is created'
            return
        }
        throw "GPO '$GpoName' does not exist."
    }
    $root = Get-ADLabGpoSysvolPath -DnsRoot $DnsRoot -GpoId $gpo.Id

    try {
        $files = @(Get-ADLabGpoSecurityFile -GpoRoot $root -UserRights $UserRights -AuditPolicy $AuditPolicy)
    }
    catch {
        # Under -WhatIf on a fresh domain the groups are only planned, so their SIDs do not exist yet.
        if ($WhatIfPreference) {
            New-ADLabChange -Area 'GPO' -Action 'SecurityPolicyApplied' -Target $GpoName -Detail "after its groups exist ($($_.Exception.Message))"
            return
        }
        throw
    }
    if ($files.Count -eq 0) { return }
    $neededCse = @($files | ForEach-Object -Process { $_.Cse })

    $changed = $false
    foreach ($file in $files) {
        $current = if (Test-Path -LiteralPath $file.Path) { [System.IO.File]::ReadAllText($file.Path) } else { $null }
        if ($current -eq $file.Content) { continue }
        if ($PSCmdlet.ShouldProcess($file.Path, "Write $GpoName settings file")) {
            $folder = Split-Path -Path $file.Path -Parent
            if (-not (Test-Path -LiteralPath $folder)) { New-Item -Path $folder -ItemType Directory -Force | Out-Null }
            [System.IO.File]::WriteAllText($file.Path, $file.Content, [System.Text.Encoding]::($file.Encoding))
        }
        $changed = $true
        New-ADLabChange -Area 'GPO' -Action 'SecurityPolicyApplied' -Target $GpoName -Detail (Split-Path -Path $file.Path -Leaf)
    }

    # Register client-side extensions and raise the version so clients reapply.
    $gpoDN = "CN={$($gpo.Id.ToString().ToUpper())},CN=Policies,CN=System,$DomainDN"
    $adGpo = Get-ADObject -Identity $gpoDN -Properties gPCMachineExtensionNames, versionNumber
    $extensions = Merge-ADLabCseGuid -Existing $adGpo.gPCMachineExtensionNames -Add $neededCse
    $extensionsChanged = $extensions -ne $adGpo.gPCMachineExtensionNames
    if (-not ($changed -or $extensionsChanged)) { return }

    # versionNumber: user version in the high 16 bits, computer version in the low 16 bits.
    $version = [int]$adGpo.versionNumber + 1
    if ($PSCmdlet.ShouldProcess($gpoDN, "Register extensions and set version $version")) {
        Set-ADObject -Identity $gpoDN -Replace @{ gPCMachineExtensionNames = $extensions; versionNumber = $version }
        $gptIni = Join-Path -Path $root -ChildPath 'GPT.INI'
        $ini = if (Test-Path -LiteralPath $gptIni) { [System.IO.File]::ReadAllText($gptIni) } else { "[General]`r`nVersion=0`r`n" }
        $ini = [regex]::Replace($ini, '(?m)^Version=\d+', "Version=$version")
        [System.IO.File]::WriteAllText($gptIni, $ini, [System.Text.Encoding]::ASCII)
    }
    if ($extensionsChanged) {
        New-ADLabChange -Area 'GPO' -Action 'ExtensionsRegistered' -Target $GpoName -Detail $extensions
    }
}

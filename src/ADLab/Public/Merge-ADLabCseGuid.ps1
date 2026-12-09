function Merge-ADLabCseGuid {
    <#
    .SYNOPSIS
        Adds client-side extension GUID pairs to a gPCMachineExtensionNames value, sorted.

    .DESCRIPTION
        A GPO only processes a settings file if the matching client-side extension (CSE) is listed
        in gPCMachineExtensionNames, as [{CSE}{Tool}{Tool}][{CSE}{Tool}]. Windows expects the CSE
        groups, and the tool GUIDs inside each group, in ascending order.

    .EXAMPLE
        Merge-ADLabCseGuid -Existing '' -Add '[{827D319E-6EAC-11D2-A4EA-00C04F79F83A}{803E14A0-B4FB-11D0-A0D0-00A0C90F574B}]'
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowEmptyString()] [AllowNull()] [string] $Existing,
        [Parameter(Mandatory)] [string[]] $Add
    )
    $groups = @{}
    foreach ($value in @($Existing) + $Add) {
        if (-not $value) { continue }
        foreach ($match in [regex]::Matches($value, '\[(\{[0-9A-Fa-f-]{36}\})((?:\{[0-9A-Fa-f-]{36}\})*)\]')) {
            $cse = $match.Groups[1].Value.ToUpper()
            if (-not $groups.ContainsKey($cse)) { $groups[$cse] = New-Object -TypeName System.Collections.Generic.List[string] }
            foreach ($tool in [regex]::Matches($match.Groups[2].Value, '\{[0-9A-Fa-f-]{36}\}')) {
                $toolGuid = $tool.Value.ToUpper()
                if (-not $groups[$cse].Contains($toolGuid)) { $groups[$cse].Add($toolGuid) }
            }
        }
    }
    -join ($groups.Keys | Sort-Object | ForEach-Object -Process {
            '[' + $_ + (-join ($groups[$_] | Sort-Object)) + ']'
        })
}

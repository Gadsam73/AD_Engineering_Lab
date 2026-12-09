function Restore-ADLabDeletedObject {
    <#
    .SYNOPSIS
        Restores a deleted OU and everything that was inside it from the AD Recycle Bin, parents
        first.

    .DESCRIPTION
        Restore-ADObject on its own restores one object, and a child cannot come back before its
        parent. This function restores the named object, then repeatedly restores every deleted
        object whose last known parent is an object it has just restored, until nothing is left.
        This is the native version of what Semperis DSP's undo does in one click.

    .EXAMPLE
        Restore-ADLabDeletedObject -DistinguishedName 'OU=Finance,OU=Users,OU=Corp,DC=corp,DC=adlab,DC=internal'
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [ValidatePattern('^(OU|CN)=[^,]+,.+')]
        [string] $DistinguishedName
    )
    $rdn = $DistinguishedName.Substring(0, $DistinguishedName.IndexOf(','))
    $parentDN = $DistinguishedName.Substring($DistinguishedName.IndexOf(',') + 1)
    $name = $rdn.Substring($rdn.IndexOf('=') + 1)

    $deleted = @(Get-ADObject -Filter 'isDeleted -eq $true' -IncludeDeletedObjects -Properties lastKnownParent, msDS-LastKnownRDN, whenChanged)
    $root = $deleted |
        Where-Object -FilterScript { $_.'msDS-LastKnownRDN' -eq $name -and $_.lastKnownParent -eq $parentDN } |
        Sort-Object -Property whenChanged -Descending |
        Select-Object -First 1
    if (-not $root) {
        throw "No deleted object '$DistinguishedName' found in the Recycle Bin."
    }

    # Breadth-first over the deleted tree, using object GUIDs so renamed parents still match.
    $byParent = @{}
    foreach ($object in $deleted) {
        $parentKey = [string]$object.lastKnownParent
        if (-not $byParent.ContainsKey($parentKey)) { $byParent[$parentKey] = New-Object -TypeName System.Collections.Generic.List[object] }
        $byParent[$parentKey].Add($object)
    }
    $queue = New-Object -TypeName System.Collections.Generic.Queue[object]
    $queue.Enqueue($root)
    $restoredCount = 0
    while ($queue.Count -gt 0) {
        $object = $queue.Dequeue()
        if ($PSCmdlet.ShouldProcess($object.DistinguishedName, 'Restore from Recycle Bin')) {
            Restore-ADObject -Identity $object.ObjectGUID
        }
        $restoredCount++
        # Children recorded the parent's deleted DN as lastKnownParent.
        $children = $byParent[[string]$object.DistinguishedName]
        if ($children) { foreach ($child in $children) { $queue.Enqueue($child) } }
    }
    New-ADLabChange -Area 'Recovery' -Action 'Restored' -Target $DistinguishedName -Detail "$restoredCount object(s)"
}

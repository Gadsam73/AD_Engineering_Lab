function Initialize-ADLabDataDisk {
    <#
    .SYNOPSIS
        Formats the Azure data disk on a given LUN as an NTFS volume with the given letter, if it
        is not formatted yet. Azure LUNs map to the disk's SCSI target, so the right disk is found
        even when several are attached.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)] [ValidatePattern('^[F-Z]$')] [string] $DriveLetter,
        [Parameter(Mandatory)] [ValidateRange(0, 63)] [int] $Lun,
        [Parameter(Mandatory)] [string] $Label
    )
    if (Test-Path -Path "$($DriveLetter):\") { return }
    $disk = Get-Disk | Where-Object -FilterScript { $_.PartitionStyle -eq 'RAW' -and $_.Location -match "LUN $Lun\b" } | Select-Object -First 1
    if (-not $disk) {
        throw "Drive $DriveLetter is missing and no RAW data disk was found on LUN $Lun."
    }
    if ($PSCmdlet.ShouldProcess("disk $($disk.Number) (LUN $Lun)", "Format as $($DriveLetter): $Label")) {
        $disk |
            Initialize-Disk -PartitionStyle GPT -PassThru |
            New-Partition -DriveLetter $DriveLetter -UseMaximumSize |
            Format-Volume -FileSystem NTFS -NewFileSystemLabel $Label -Confirm:$false |
            Out-Null
    }
    New-ADLabChange -Area 'Disk' -Action 'Initialized' -Target "$($DriveLetter):" -Detail $Label
}

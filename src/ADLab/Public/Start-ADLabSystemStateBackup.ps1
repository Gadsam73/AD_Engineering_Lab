function Start-ADLabSystemStateBackup {
    <#
    .SYNOPSIS
        Takes a system state backup of this domain controller to its dedicated backup disk, and
        backs up the lab GPOs next to it.

    .DESCRIPTION
        System state includes the AD database, SYSVOL and the registry: what an authoritative or
        non-authoritative restore, or a forest recovery, starts from. The target must not be a
        critical volume, so the lab gives each DC a separate backup disk (LUN 1, drive G:).
        Copy the disk off the VM (Azure disk snapshot) to keep a copy outside the forest.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([pscustomobject])]
    param(
        [ValidatePattern('^[F-Z]$')] [string] $DriveLetter = 'G',
        [ValidateRange(0, 63)] [int] $Lun = 1
    )
    Initialize-ADLabDataDisk -DriveLetter $DriveLetter -Lun $Lun -Label 'ADBACKUP'

    if (-not (Get-WindowsFeature -Name Windows-Server-Backup).Installed) {
        if ($PSCmdlet.ShouldProcess(([System.Environment]::MachineName), 'Install Windows Server Backup')) {
            Install-WindowsFeature -Name Windows-Server-Backup | Out-Null
        }
        New-ADLabChange -Area 'Backup' -Action 'FeatureInstalled' -Target 'Windows-Server-Backup'
    }

    $started = Get-Date
    if ($PSCmdlet.ShouldProcess("$($DriveLetter):", 'System state backup')) {
        $output = & wbadmin.exe start systemstatebackup "-backupTarget:$($DriveLetter):" -quiet 2>&1
        if ($LASTEXITCODE -ne 0) { throw "wbadmin failed ($LASTEXITCODE): $($output -join ' ')" }
        Backup-ADLabGpo -Path ("{0}:\GPO\{1:yyyyMMdd-HHmmss}" -f $DriveLetter, $started) | Out-Null
    }
    New-ADLabChange -Area 'Backup' -Action 'SystemState' -Target "$($DriveLetter):" -Detail ("{0:N0} s" -f ((Get-Date) - $started).TotalSeconds)
}

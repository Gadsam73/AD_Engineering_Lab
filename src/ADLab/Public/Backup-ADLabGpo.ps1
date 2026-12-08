function Backup-ADLabGpo {
    <#
    .SYNOPSIS
        Backs up the lab GPOs and writes an XML report per GPO, for review and diff in Git.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)] [string] $Path,
        [string] $NamePrefix = 'ADLab - '
    )
    if (-not (Test-Path -Path $Path)) { New-Item -Path $Path -ItemType Directory | Out-Null }
    foreach ($gpo in (Get-GPO -All | Where-Object -FilterScript { $_.DisplayName -like "$NamePrefix*" })) {
        if ($PSCmdlet.ShouldProcess($gpo.DisplayName, "Back up to $Path")) {
            $backup = Backup-GPO -Guid $gpo.Id -Path $Path
            $safeName = $gpo.DisplayName -replace '[^\w-]+', '_'
            Get-GPOReport -Guid $gpo.Id -ReportType Xml -Path (Join-Path -Path $Path -ChildPath "$safeName.xml")
            New-ADLabChange -Area 'GPO' -Action 'BackedUp' -Target $gpo.DisplayName -Detail $backup.Id
        }
    }
}

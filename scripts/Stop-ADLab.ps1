<#
.SYNOPSIS
    Deallocates every VM in the lab so compute stops billing. Disks keep their data.

.EXAMPLE
    ./scripts/Stop-ADLab.ps1
    ./scripts/Stop-ADLab.ps1 -Start
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string] $ResourceGroup = 'rg-adlab',

    # Start the VMs instead (DCs first).
    [switch] $Start
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$vms = az vm list --resource-group $ResourceGroup --query '[].name' --output tsv
if ($LASTEXITCODE -ne 0) {
    throw "Could not list VMs in $ResourceGroup."
}
$vms = @($vms | Sort-Object -Property @{ Expression = { $_ -notlike 'DC*' } }, @{ Expression = { $_ } })

foreach ($vm in $vms) {
    $action = if ($Start) { 'start' } else { 'deallocate' }
    if ($PSCmdlet.ShouldProcess($vm, $action)) {
        Write-Host "$action $vm"
        az vm $action --resource-group $ResourceGroup --name $vm --output none
        if ($LASTEXITCODE -ne 0) {
            throw "az vm $action failed for $vm."
        }
    }
}

<#
.SYNOPSIS
    Phase 5: upgrades the lab forest from Windows Server 2016 to Windows Server 2025 with no
    downtime, one stage at a time.

.DESCRIPTION
    The supported path is "add new, move roles, retire old", never an in-place OS upgrade of a DC.
    Each stage is idempotent and stops with an error if a check fails, so you can rerun it.

      PreCheck   Report DC versions, roles and levels; run the drift check and integration
                 tests on DC01. Nothing changes.
      AddDc02    Deploy DC02 (Windows Server 2025) next to DC01, promote it as an additional DC
                 and global catalog, restart it, add it to the VNet DNS servers.
      MoveFsmo   Transfer all five FSMO roles from DC01 to DC02 (graceful transfer).
      DemoteDc01 Demote DC01 (asks first), restart it, make DC02 the only DNS server.
      RemoveDc01 Delete the DC01 VM, its disks, NIC and shutdown schedule, and its Key Vault
                 access policy (asks first).
      RaiseLevel Raise the domain and forest functional level to Windows2025 (asks first),
                 then apply the configuration on DC02 (Windows LAPS becomes available) and run
                 the integration tests.

    Cost: DC02 is a second Standard_B2s VM with three disks while both DCs run. It has the same
    23:00 auto-shutdown as DC01. Run ./scripts/Stop-ADLab.ps1 between sessions.

.EXAMPLE
    ./scripts/Invoke-ADLabUpgrade.ps1 -Stage PreCheck
    ./scripts/Invoke-ADLabUpgrade.ps1 -Stage AddDc02
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)]
    [ValidateSet('PreCheck', 'AddDc02', 'MoveFsmo', 'DemoteDc01', 'RemoveDc01', 'RaiseLevel')]
    [string] $Stage,

    [string] $ResourceGroup = 'rg-adlab',
    [string] $AdminUsername = 'labadmin',
    [string] $AdminSecretName = 'labadmin-password',
    [string] $Dc01Ip = '10.0.1.4',
    [string] $Dc02Ip = '10.0.1.5',
    [switch] $Force
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$repoRoot = Split-Path -Path $PSScriptRoot -Parent
$directory = Join-Path -Path $PSScriptRoot -ChildPath 'Invoke-ADLabDirectory.ps1'
$mainTemplate = Join-Path -Path $repoRoot -ChildPath 'infra/main.bicep'

function Invoke-Az {
    # Runs az with the given arguments and fails loudly on a non-zero exit code.
    $output = & az @args
    if ($LASTEXITCODE -ne 0) { throw "az $($args[0..2] -join ' ') failed with exit code $LASTEXITCODE." }
    $output
}

function Get-LabVm {
    @(Invoke-Az vm list --resource-group $ResourceGroup --query '[].name' --output tsv)
}

function Invoke-LabTopology {
    # Redeploys main.bicep with the given DCs and VNet DNS servers. The admin password is a
    # Key Vault reference, so it never reaches this machine.
    param([bool] $Dc01, [bool] $Dc02, [string[]] $DnsServers, [string] $UserName, [string] $SecretName)
    $vault = Invoke-Az keyvault list --resource-group $ResourceGroup --query '[0].{name:name,id:id}' --output json | ConvertFrom-Json
    $location = Invoke-Az group show --name $ResourceGroup --query location --output tsv
    $parameters = @{
        '$schema'      = 'https://schema.management.azure.com/schemas/2019-04-01/deploymentParameters.json#'
        contentVersion = '1.0.0.0'
        parameters     = @{
            location      = @{ value = $location }
            adminUsername = @{ value = $UserName }
            keyVaultName  = @{ value = $vault.name }
            deployDc01    = @{ value = $Dc01 }
            deployDc02    = @{ value = $Dc02 }
            dnsServers    = @{ value = $DnsServers }
            adminPassword = @{ reference = @{ keyVault = @{ id = $vault.id }; secretName = $SecretName } }
        }
    }
    $paramFile = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "adlab-upgrade.parameters.$PID.json"
    try {
        $parameters | ConvertTo-Json -Depth 10 | Set-Content -Path $paramFile -Encoding utf8
        Write-Host "Deploying: DC01=$Dc01 DC02=$Dc02 DNS=$($DnsServers -join ',')"
        Invoke-Az deployment group create --resource-group $ResourceGroup `
            --name "adlab-upgrade-$(Get-Date -Format 'yyyyMMdd-HHmmss')" `
            --template-file $mainTemplate --parameters "@$paramFile" --output none | Out-Null
    }
    finally {
        Remove-Item -Path $paramFile -Force -ErrorAction SilentlyContinue
    }
}

$vms = Get-LabVm
$account = @{ UserName = $AdminUsername; SecretName = $AdminSecretName }
Write-Host "VMs in ${ResourceGroup}: $($vms -join ', ')"

switch ($Stage) {
    'PreCheck' {
        if ($vms -notcontains 'DC01') { throw 'DC01 not found. Nothing to upgrade.' }
        & $directory -ResourceGroup $ResourceGroup -VmName DC01 -Mode UpgradeReport
        & $directory -ResourceGroup $ResourceGroup -VmName DC01 -Mode Test
        Write-Host 'PreCheck passed: no drift and all integration tests green. Next: -Stage AddDc02.'
    }
    'AddDc02' {
        if ($PSCmdlet.ShouldProcess('DC02', 'Deploy Windows Server 2025 VM and promote it')) {
            # DC02 must resolve the domain through DC01 while it joins.
            Invoke-LabTopology -Dc01 $true -Dc02 $true -DnsServers @($Dc01Ip) @account
            & $directory -ResourceGroup $ResourceGroup -VmName DC02 -Mode PromoteReplica
            Write-Host 'Restarting DC02 to finish the promotion...'
            Invoke-Az vm restart --resource-group $ResourceGroup --name DC02 --output none | Out-Null
            # DNS forwarder is per server, so DC02 needs its own.
            $post = Invoke-Az vm run-command invoke --resource-group $ResourceGroup --name DC02 --command-id RunPowerShellScript `
                --scripts "@$(Join-Path -Path $PSScriptRoot -ChildPath 'vm/Set-ADLabPostConfig.ps1')" --output json | ConvertFrom-Json
            ($post.value | Where-Object -FilterScript { $_.code -like '*StdOut*' }).message | Write-Host
            Invoke-LabTopology -Dc01 $true -Dc02 $true -DnsServers @($Dc01Ip, $Dc02Ip) @account
            & $directory -ResourceGroup $ResourceGroup -VmName DC02 -Mode Test
            Write-Host 'DC02 is a domain controller and global catalog. Next: -Stage MoveFsmo.'
        }
    }
    'MoveFsmo' {
        & $directory -ResourceGroup $ResourceGroup -VmName DC02 -Mode MoveFsmo -Target DC02
        & $directory -ResourceGroup $ResourceGroup -VmName DC02 -Mode UpgradeReport
        Write-Host 'All FSMO roles are on DC02. Next: -Stage DemoteDc01.'
    }
    'DemoteDc01' {
        if ($vms -notcontains 'DC01') { Write-Host 'DC01 is already gone.'; return }
        if (-not ($Force -or $PSCmdlet.ShouldContinue('DC01 will stop being a domain controller. DC02 must hold all FSMO roles.', "Run stage $Stage?"))) { return }
        & $directory -ResourceGroup $ResourceGroup -VmName DC01 -Mode DemoteDc -Force
        Write-Host 'Restarting DC01 to finish the demotion...'
        Invoke-Az vm restart --resource-group $ResourceGroup --name DC01 --output none | Out-Null
        Invoke-LabTopology -Dc01 $true -Dc02 $true -DnsServers @($Dc02Ip) @account
        & $directory -ResourceGroup $ResourceGroup -VmName DC02 -Mode Test
        Write-Host 'DC01 is a member server now. Next: -Stage RemoveDc01.'
    }
    'RemoveDc01' {
        if ($vms -notcontains 'DC01') { Write-Host 'DC01 is already gone.'; return }
        if (-not ($Force -or $PSCmdlet.ShouldContinue('This deletes the DC01 VM with its disks and NIC. It cannot be undone.', "Run stage $Stage?"))) { return }
        $principalId = Invoke-Az vm show --resource-group $ResourceGroup --name DC01 --query identity.principalId --output tsv
        $vaultName = Invoke-Az keyvault list --resource-group $ResourceGroup --query '[0].name' --output tsv
        Invoke-Az vm delete --resource-group $ResourceGroup --name DC01 --yes --output none | Out-Null
        $schedule = Invoke-Az resource list --resource-group $ResourceGroup --resource-type Microsoft.DevTestLab/schedules `
            --query "[?name=='shutdown-computevm-DC01'].id" --output tsv
        if ($schedule) { Invoke-Az resource delete --ids $schedule --output none | Out-Null }
        if ($principalId) { Invoke-Az keyvault delete-policy --name $vaultName --object-id $principalId --output none | Out-Null }
        Invoke-LabTopology -Dc01 $false -Dc02 $true -DnsServers @($Dc02Ip) @account
        Write-Host "DC01 removed. VMs left: $((Get-LabVm) -join ', '). Next: -Stage RaiseLevel."
    }
    'RaiseLevel' {
        if ($vms -contains 'DC01') { Write-Warning 'DC01 still exists. It must not be a domain controller any more.' }
        if (-not ($Force -or $PSCmdlet.ShouldContinue('Raising the functional level to Windows2025 cannot be undone while 2025 features are in use.', "Run stage $Stage?"))) { return }
        & $directory -ResourceGroup $ResourceGroup -VmName DC02 -Mode RaiseFunctionalLevel -Level Windows2025 -Force
        & $directory -ResourceGroup $ResourceGroup -VmName DC02 -Mode Apply -RunTests
        & $directory -ResourceGroup $ResourceGroup -VmName DC02 -Mode UpgradeReport
        Write-Host 'Upgrade complete: Windows Server 2025 forest. Windows LAPS is now configured.'
    }
}

# ADR 0001: Azure Run Command for automation

Status: accepted

## Context

The DCs have no public IP and no inbound NSG rule. Automation still has to apply configuration,
run tests and perform upgrade steps on them, from a workstation or a pipeline.

## Options

1. WinRM over a VPN or a jump host: more infrastructure, more cost, another Tier 0 system to protect.
2. Bastion Standard with native client tunnelling: paid SKU, and still interactive at heart.
3. Azure Run Command: the VM agent pulls the script through the Azure control plane; access is
   governed by Azure RBAC on the VM, logged in the Activity Log, and needs no network path.

## Decision

Run Command. `Invoke-ADLabDirectory.ps1` zips the module, config and tests, embeds them in one
script and sends it. The script runs as SYSTEM; steps that need a domain admin read the password
from Key Vault with the VM's managed identity.

## Consequences

- Output is cut to the last 4 KB, so the script prints a compact summary and keeps the full log on
  the DC (`C:\ADLab\logs`).
- Only one Run Command executes per VM at a time, and a run is capped at 90 minutes.
- Anyone with `Microsoft.Compute/virtualMachines/runCommand/action` on a DC is effectively Tier 0.
  In production that permission belongs only to the Tier 0 admin group and its use is alerted on.

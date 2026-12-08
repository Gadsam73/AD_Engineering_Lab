# AD Engineering Lab

Active Directory as code on Azure: automated deployment, configuration, testing and upgrade of
domain controllers with Bicep, PowerShell, Pester and GitHub Actions.

![CI](https://github.com/Gadsam73/AD_Engineering_Lab/actions/workflows/ci.yml/badge.svg)

## Phase 1: network and first domain controller

| Component | Choice | Why |
| --- | --- | --- |
| Forest | `corp.adlab.internal` (NetBIOS `ADLAB`) | `.internal` is reserved for private use; `.local` clashes with mDNS |
| DC01 | Windows Server 2016, functional level 2016 | Start on the oldest supported version and upgrade to 2025 later; 2016 is the minimum level a 2025 DC can join |
| Network | VNet `10.0.0.0/16`, Tier 0 subnet `10.0.1.0/24`, DC01 static at `10.0.1.4` | Clients use the DC for DNS, so its address must never change |
| Access | Azure Bastion Developer, no public IPs | Free; a DC is Tier 0 and should never face the Internet |
| NTDS / SYSVOL | Separate data disk, host caching None | Microsoft guidance for DCs on Azure |
| Cost | Auto-shutdown at 23:00 CET, `Stop-ADLab.ps1` to deallocate | Pay-as-you-go subscription |
| Permissions | Contributor only, no role assignments | Least privilege |

### Deploy

Prerequisites: PowerShell 7, Azure CLI (`az bicep install`), Contributor on the subscription.

```powershell
az login
./scripts/Deploy-ADLab.ps1 -WhatIf      # shows the five steps
./scripts/Deploy-ADLab.ps1              # prompts for the admin and DSRM passwords
```

The script is idempotent and runs five steps:

1. Create resource group `rg-adlab` in West Europe.
2. Deploy `infra/main.bicep`: NSG, VNet, Bastion Developer, DC01 with its data disk and auto-shutdown.
3. Promote DC01 to a new forest with `scripts/vm/Install-ADLabForest.ps1` (Azure Run Command), then restart.
4. Redeploy with `useDcDns=true` so the VNet hands out DC01 as its DNS server.
5. Run `scripts/vm/Set-ADLabPostConfig.ps1`: DNS forwarder to 168.63.129.16, AD Recycle Bin, health summary.

Connect: Azure portal, DC01, Connect, Bastion, user `ADLAB\labadmin`.

Stop paying for compute when you are done: `./scripts/Stop-ADLab.ps1` (start again with `-Start`).

### Region

Bastion Developer runs only in some regions. Poland Central is not one of them, so the default is
`westeurope`. Others that work: `northeurope`, `germanywestcentral`, `swedencentral`, `switzerlandnorth`.

### Known limitations (fixed in later phases)

- The admin and DSRM passwords are passed to `az` as command-line arguments. Phase 2 moves them to Azure Key Vault (access policy model, since Contributor cannot assign RBAC data roles).
- Deployment runs from a workstation. CI only lints and tests until the subscription Owner grants a managed identity Contributor on `rg-adlab`.

## Repository layout

```
infra/main.bicep                     Azure resources
scripts/Deploy-ADLab.ps1             end-to-end deployment (runs on your workstation)
scripts/Stop-ADLab.ps1               deallocate or start the lab
scripts/vm/Install-ADLabForest.ps1   runs on DC01: data disk + forest promotion
scripts/vm/Set-ADLabPostConfig.ps1   runs on DC01: DNS forwarder, Recycle Bin, health check
tests/Phase1.Tests.ps1               Pester tests (no Azure access needed)
.github/workflows/ci.yml             Bicep build, PSScriptAnalyzer, Pester
```

## Roadmap

- [x] Phase 1: network, Bastion, DC01 on Windows Server 2016, new forest
- [ ] Phase 2: directory as code (`ADLab` module: tiered OUs, groups, users, GPO baselines), Key Vault
- [ ] Phase 3: Pester health and security tests against the live domain
- [ ] Phase 4: release pipeline
- [ ] Phase 5: upgrade to Windows Server 2025 (DC02, FSMO transfer, demote DC01, raise functional level)
- [ ] Phase 6: security hardening, Purple Knight before/after, architecture doc and RCA

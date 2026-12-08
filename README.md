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
| Secrets | Key Vault, access policy model; passwords generated once | No password is typed, stored in Git or passed on a command line |

### Deploy

Prerequisites: PowerShell 7, Azure CLI (`az bicep install`), Contributor on the subscription.

```powershell
az login
./scripts/Deploy-ADLab.ps1 -WhatIf      # shows the steps
./scripts/Deploy-ADLab.ps1              # no prompts on a fresh deployment
```

The script is idempotent and runs seven steps:

1. Create resource group `rg-adlab` in West Europe.
2. Deploy `infra/keyvault.bicep`: a Key Vault with an access policy for you.
3. Create the `labadmin-password` and `dsrm-password` secrets if they are missing (24 random characters).
4. Deploy `infra/main.bicep`: NSG, VNet, Bastion Developer, DC01 with its data disk, managed identity and auto-shutdown.
5. Promote DC01 to a new forest with `scripts/vm/Install-ADLabForest.ps1` (Azure Run Command), then restart.
6. Redeploy with `useDcDns=true` so the VNet hands out DC01 as its DNS server.
7. Run `scripts/vm/Set-ADLabPostConfig.ps1`: DNS forwarder to 168.63.129.16, AD Recycle Bin, health summary.

Connect: Azure portal, DC01, Connect, Bastion, user `ADLAB\labadmin`. Get the password with:

```powershell
az keyvault secret show --vault-name <kv-adlab-...> --name labadmin-password --query value --output tsv
```

### How the secrets flow

| Secret | Created by | Read by | How |
| --- | --- | --- | --- |
| `labadmin-password` | `Deploy-ADLab.ps1` (random, via a temp file deleted at once) | Azure Resource Manager | Key Vault reference in a temporary parameters file; the value never reaches your machine during deployment |
| `dsrm-password` | `Deploy-ADLab.ps1` (random) | DC01 | DC01's system-assigned managed identity calls Key Vault directly; nothing secret is in the Run Command parameters |

Why the access policy model: Contributor cannot create role assignments, so it cannot grant the
Key Vault data roles the RBAC model needs. It can manage access policies. DC01 only gets `get` on secrets.

If DC01 already existed before Key Vault was added, the script asks once for its current admin
password and stores it, because an existing VM's admin password cannot be changed by redeploying.

Stop paying for compute when you are done: `./scripts/Stop-ADLab.ps1` (start again with `-Start`).

### Region

Bastion Developer runs only in some regions. Poland Central is not one of them, so the default is
`westeurope`. Others that work: `northeurope`, `germanywestcentral`, `swedencentral`, `switzerlandnorth`.

### Known limitations

- Soft delete keeps a deleted vault for 7 days. If you delete `rg-adlab` and redeploy within that time, recover or purge the vault first: `az keyvault list-deleted`, then `az keyvault recover` or `az keyvault purge`.
- Purge protection is off so the lab can be torn down. Turn it on in production.
- Deployment runs from a workstation. CI only lints and tests until the subscription Owner grants a managed identity Contributor on `rg-adlab`.

## Repository layout

```
infra/keyvault.bicep                 Key Vault for lab secrets (access policy model)
infra/main.bicep                     network, Bastion, DC01
scripts/Deploy-ADLab.ps1             end-to-end deployment (runs on your workstation)
scripts/Stop-ADLab.ps1               deallocate or start the lab
scripts/vm/Install-ADLabForest.ps1   runs on DC01: data disk + forest promotion
scripts/vm/Set-ADLabPostConfig.ps1   runs on DC01: DNS forwarder, Recycle Bin, health check
tests/Phase1.Tests.ps1               Pester tests (no Azure access needed)
.github/workflows/ci.yml             Bicep build, PSScriptAnalyzer, Pester
```

## Roadmap

- [x] Phase 1: network, Bastion, DC01 on Windows Server 2016, new forest
- [x] Key Vault for the admin and DSRM passwords
- [ ] Phase 2: directory as code (`ADLab` module: tiered OUs, groups, users, GPO baselines)
- [ ] Phase 3: Pester health and security tests against the live domain
- [ ] Phase 4: release pipeline
- [ ] Phase 5: upgrade to Windows Server 2025 (DC02, FSMO transfer, demote DC01, raise functional level)
- [ ] Phase 6: security hardening, Purple Knight before/after, architecture doc and RCA

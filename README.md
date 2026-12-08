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

## Phase 2: directory as code

The `ADLab` PowerShell module turns the files in `config/` into the directory. Change a file, open a
pull request, let CI validate it, then apply it. Every function is idempotent and supports `-WhatIf`.

| Config file | What it defines |
| --- | --- |
| `config/ous.psd1` | Tiered OU model: `Admin/Tier0-2`, `Corp` (users per department, workstations, groups), `ServiceAccounts`, `Quarantine` |
| `config/groups.psd1` | AGDLP groups: Global role groups (`GG-Role-*`) nested into Domain Local resource groups (`DL-FS-*`), plus tier admin groups |
| `config/users.csv` | 48 employees with department and status (`Active` or `Leaver`) |
| `config/admins.psd1` | Separate admin accounts per tier; Tier 0 in Protected Users and marked sensitive |
| `config/domain.psd1` | Fine-grained password policies, helpdesk delegation, redirect of new computers |
| `config/gpos.psd1` | GPO baseline: LLMNR off, SMB signing, WDigest off and LSA protection, PowerShell logging |

User lifecycle, driven by `users.csv`:

- **Joiner:** a new row creates the account in `Corp/Users/<Department>` with a random password that must be changed, and adds the department role group.
- **Mover:** changing the department moves the account and swaps the role group.
- **Leaver:** `Status = Leaver` disables the account, moves it to `Quarantine/DisabledUsers` and removes it from every managed group.

Only groups defined in config are ever removed from a user, so access granted outside the tool is
reported as drift, not silently deleted.

### Apply

```powershell
./scripts/Invoke-ADLabDirectory.ps1 -Preview     # -WhatIf on DC01: shows the plan, changes nothing
./scripts/Invoke-ADLabDirectory.ps1 -RunTests    # applies, then runs the integration tests on DC01
```

The script validates `config/` locally first, then zips the module, config and integration tests
and runs them on DC01 through Azure Run Command (no RDP, no file copy). It fails if any drift is
left or any test fails. The full log stays on DC01 in `C:\ADLab\logs`.

### Tests

| Suite | Where it runs | What it proves |
| --- | --- | --- |
| `tests/unit/Config.Tests.ps1` | CI | Config files are consistent; AGDLP and tier rules hold; bad config is rejected |
| `tests/unit/ADLab.Tests.ps1` | CI | Module logic with every AD cmdlet mocked: OU creation, nesting, joiner/mover/leaver, GPO drift fix, idempotence |
| `tests/integration/Directory.Integration.Tests.ps1` | DC01 | No drift; domain health (functional level, Recycle Bin, SRV records, dcdiag); security baseline (Domain Admins membership, helpdesk not privileged, Tier 0 protections, PSO resolution) |

Check for drift by hand on DC01:

```powershell
Import-Module C:\ADLab\src\ADLab\ADLab.psd1
Test-ADLabConfiguration -Config (Import-ADLabConfig C:\ADLab\config) | Format-Table
```

## Repository layout

```
infra/keyvault.bicep                 Key Vault for lab secrets (access policy model)
infra/main.bicep                     network, Bastion, DC01
scripts/Deploy-ADLab.ps1             end-to-end deployment (runs on your workstation)
scripts/Stop-ADLab.ps1               deallocate or start the lab
scripts/vm/Install-ADLabForest.ps1   runs on DC01: data disk + forest promotion
scripts/vm/Set-ADLabPostConfig.ps1   runs on DC01: DNS forwarder, Recycle Bin, health check
scripts/Invoke-ADLabDirectory.ps1    applies config/ to DC01 (runs on your workstation)
scripts/vm/Start-ADLabConfiguration.ps1  template that runs the module on DC01
src/ADLab/                           PowerShell module, one function per file (Public/, Private/)
config/                              OUs, groups, users, admins, domain settings, GPOs
tests/Phase1.Tests.ps1               static tests for infra and scripts
tests/unit/                          Pester unit tests (mocked, run in CI)
tests/integration/                   Pester integration tests (run on DC01)
tests/stubs/ADStubs.ps1              stand-ins for AD cmdlets so CI can mock them
.github/workflows/ci.yml             Bicep build, PSScriptAnalyzer, Pester with coverage
```

## Roadmap

- [x] Phase 1: network, Bastion, DC01 on Windows Server 2016, new forest
- [x] Key Vault for the admin and DSRM passwords
- [ ] Phase 2: directory as code (`ADLab` module: tiered OUs, groups, users, GPO baselines)
- [ ] Phase 3: Pester health and security tests against the live domain
- [ ] Phase 4: release pipeline
- [ ] Phase 5: upgrade to Windows Server 2025 (DC02, FSMO transfer, demote DC01, raise functional level)
- [ ] Phase 6: security hardening, Purple Knight before/after, architecture doc and RCA

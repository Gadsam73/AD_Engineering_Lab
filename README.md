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
| `config/domain.psd1` | Fine-grained password policies, helpdesk delegation, redirect of new computers, MachineAccountQuota, krbtgt rotation age, Windows LAPS scopes (Phase 6) |
| `config/gpos.psd1` | GPO baseline: LLMNR off, SMB signing, WDigest off and LSA protection, PowerShell logging; tier logon restrictions, advanced audit policy and Windows LAPS (Phase 6) |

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
| `tests/Phase1.Tests.ps1` | CI | Infra compiles; no public IPs or role assignments; Bastion Developer; DC disks, static IPs, identities, read-only vault access; DC02 off by default; scripts parse, stop on errors and hold no passwords |
| `tests/unit/Config.Tests.ps1` | CI | Config files are consistent; AGDLP and tier rules hold; hardening settings are sane; bad config is rejected |
| `tests/unit/ADLab.Tests.ps1` | CI | Module logic with every AD cmdlet mocked: OU creation, nesting, joiner/mover/leaver, GPO drift fix, idempotence |
| `tests/unit/Hardening.Tests.ps1` | CI | Security templates (GptTmpl.inf, audit.csv), extension registration and versioning, MachineAccountQuota, LAPS, krbtgt safety checks, Recycle Bin restore order, recovery drills |
| `tests/unit/Upgrade.Tests.ps1` | CI | Promotion, FSMO transfer, demotion guards (FSMO, last DC, last GC), functional level checks |
| `tests/unit/Module.Tests.ps1` | CI | Manifest exports every public function; the launcher, the DC-side template and the upgrade script agree on modes |
| `tests/integration/Directory.Integration.Tests.ps1` | DC | No drift between config and the live directory |
| `tests/integration/Health.Integration.Tests.ps1` | DC | Phase 3: replication, SYSVOL (DFSR), services, dcdiag, DNS records and forwarder, FSMO holders, global catalogs, NTDS disk space |
| `tests/integration/Security.Integration.Tests.ps1` | DC | Phase 3: privileged group membership, AdminSDHolder orphans, krbtgt age, delegation, Kerberoasting and AS-REP roasting exposure, reversible encryption, Guest, MachineAccountQuota, effective GPO settings, user rights and audit policy on the DC, LAPS |

Check for drift by hand on a DC:

```powershell
Import-Module C:\ADLab\src\ADLab\ADLab.psd1
Test-ADLabConfiguration -Config (Import-ADLabConfig C:\ADLab\config) | Format-Table
```

## Phase 3: live health and security tests

`./scripts/Invoke-ADLabDirectory.ps1 -Mode Test` runs the drift check and every integration test
on the DC without changing anything, after a `gpupdate` so the effective-policy checks see the
latest GPOs. Run it each morning, before a change and after one. JUnit results stay on the DC in
`C:\ADLab\logs\integration-results.xml`.

The security tests are the findings AD assessment tools (Purple Knight, PingCastle) report most
often, written as Pester tests so a regression fails loudly. A few only make sense once the lab
has more than one DC (replication) or a 2019+ DC (LAPS); they are skipped with a reason until then.

## Phase 4: build and release pipeline

`build.ps1` is the single entry point: `Lint` (Bicep build of every template, PSScriptAnalyzer),
`Test` (Pester unit and static tests with coverage) and `Package` (versioned module zip and a lab
bundle). CI and the release workflow call the same script, so a green local run means a green
pipeline.

```powershell
./build.ps1                                # Lint and Test
./build.ps1 -Task Package -Version 1.0.0   # out/ADLab-1.0.0.zip and out/ADLab-lab-1.0.0.zip
```

Release: push a tag `v1.0.0`. `.github/workflows/release.yml` lints, tests, packages with the tag's
version and publishes a GitHub release with both zips and `CHANGELOG.md` as notes.

An optional `preview-on-lab` job runs `Invoke-ADLabDirectory.ps1 -Mode WhatIf` against the lab
from GitHub Actions. It stays off until an Azure identity with OIDC exists (repository variables
`AZURE_CLIENT_ID`, `AZURE_TENANT_ID`, `AZURE_SUBSCRIPTION_ID`) and a `lab` environment with a
required reviewer. Granting that identity access to `rg-adlab` needs an Owner, so with Contributor
only the lab is still changed from a workstation; applying stays a human decision either way.

## Phase 5: upgrade to Windows Server 2025

The supported path is "add new, move roles, retire old", never an in-place upgrade of a DC.
`infra/modules/domainController.bicep` builds any DC (the Phase 1 resource names are kept, so
DC01 moved into the module without changes); `main.bicep` adds DC02 (`10.0.1.5`, Windows Server
2025) when `deployDc02=true`. `scripts/Invoke-ADLabUpgrade.ps1` runs one stage at a time:

| Stage | What happens | Check before the next stage |
| --- | --- | --- |
| `PreCheck` | Report DC versions, roles and levels; drift check and all integration tests on DC01 | All green |
| `AddDc02` | Deploy DC02 with DNS pointing at DC01, promote it (DSRM and labadmin read from Key Vault by DC02 itself), restart, set its DNS forwarder, add it to the VNet DNS servers | Replication and SYSVOL tests pass on DC02 |
| `MoveFsmo` | Transfer all five FSMO roles to DC02 | Upgrade report shows every role on DC02 |
| `DemoteDc01` | Demote DC01 (asks first), restart it, DC02 becomes the only DNS server | Tests pass on DC02 |
| `RemoveDc01` | Delete the DC01 VM, disks, NIC, shutdown schedule and its Key Vault access policy (asks first) | Only DC02 left |
| `RaiseLevel` | Raise domain and forest functional level to Windows2025 (asks first), apply the config (Windows LAPS now works), run the tests | Everything green |

Full runbook with rollback points: [docs/runbooks/upgrade-2016-to-2025.md](docs/runbooks/upgrade-2016-to-2025.md).
While both DCs run, the lab costs about twice as much; both have the 23:00 auto-shutdown.
After the upgrade, `Deploy-ADLab.ps1` sees DC02 and only redeploys the current topology.

## Phase 6: hardening and recovery

Phase 6 is hardening plus recovery: the two halves of keeping AD safe. Each item is in config or
in the module, tested in CI and checked live by the Phase 3 tests.

| Area | What the lab does | Where |
| --- | --- | --- |
| Tiering | Tier 0 accounts are denied logon to Tier 1 servers and workstations; Tier 1 to workstations; lower tiers cannot log on to DCs (network logon stays open for LDAP and Group Policy) | `config/gpos.psd1` user rights, written to `GptTmpl.inf` |
| Audit | Advanced audit policy for credential validation, Kerberos, account and group changes, directory service access and changes (DCSync), logons, process creation | `config/gpos.psd1`, written to `audit.csv` |
| Machine accounts | `ms-DS-MachineAccountQuota = 0`: only delegated admins create computer accounts | `Set-ADLabDomainHardening` |
| Local admin passwords | Windows LAPS: schema, computer self-permission, readers per tier, encrypted backup to AD | `Enable-ADLabWindowsLaps` (after Phase 5: needs a 2019+ DC) |
| krbtgt | Safe reset: refuses if replication fails or the last reset is under 10 hours old; replicates the change to every DC | `-Mode RotateKrbtgt`, [runbook](docs/runbooks/krbtgt-rotation.md) |
| Backup | System state backup to a dedicated disk (LUN 1, `G:`) plus a GPO backup | `-Mode SystemStateBackup` |
| Recovery drills | `DeletedOU`: delete an OU tree and restore it from the Recycle Bin, parents first. `GpoTamper`: change a GPO by hand, see drift detection catch it, revert it. Each returns timings | `-Mode RecoveryDrill -Scenario DeletedOU` |
| Forest recovery | Runbook for the worst case, mapped to what Semperis ADFR automates | [docs/runbooks/forest-recovery.md](docs/runbooks/forest-recovery.md) |

Measure it: run Purple Knight before and after (steps in [docs/purple-knight.md](docs/purple-knight.md))
and record drill results with [docs/rca/TEMPLATE.md](docs/rca/TEMPLATE.md). No results are claimed
here until they have been run.

Architecture and decisions: [docs/architecture.md](docs/architecture.md), [docs/adr/](docs/adr/).

### All operations

```powershell
./scripts/Invoke-ADLabDirectory.ps1 -Mode WhatIf                 # preview config changes
./scripts/Invoke-ADLabDirectory.ps1 -RunTests                    # apply config, then all tests
./scripts/Invoke-ADLabDirectory.ps1 -Mode Test                   # drift + health + security tests
./scripts/Invoke-ADLabDirectory.ps1 -Mode SystemStateBackup
./scripts/Invoke-ADLabDirectory.ps1 -Mode RecoveryDrill -Scenario GpoTamper
./scripts/Invoke-ADLabDirectory.ps1 -Mode RotateKrbtgt
./scripts/Invoke-ADLabUpgrade.ps1 -Stage PreCheck                # Phase 5, one stage at a time
```

The target VM is DC01, or DC02 once DC01 is gone; `-VmName` overrides it.

## Repository layout

```
build.ps1                            lint, test and package (used by CI and releases)
CHANGELOG.md                         release notes
infra/keyvault.bicep                 Key Vault for lab secrets (access policy model)
infra/main.bicep                     network, Bastion, the domain controllers, vault access
infra/modules/domainController.bicep one DC: NIC, VM, NTDS and backup disks, auto-shutdown
scripts/Deploy-ADLab.ps1             end-to-end deployment (runs on your workstation)
scripts/Stop-ADLab.ps1               deallocate or start the lab
scripts/Invoke-ADLabDirectory.ps1    runs any ADLab operation on a DC (apply, test, drill, upgrade step)
scripts/Invoke-ADLabUpgrade.ps1      Phase 5 upgrade, one stage at a time
scripts/vm/Install-ADLabForest.ps1   runs on DC01: data disk + forest promotion
scripts/vm/Set-ADLabPostConfig.ps1   runs on a DC: DNS forwarder, Recycle Bin, health check
scripts/vm/Start-ADLabConfiguration.ps1  template that runs the module on the DC
src/ADLab/                           PowerShell module, one function per file (Public/, Private/)
config/                              OUs, groups, users, admins, domain settings, GPOs
docs/                                architecture, decisions, runbooks, RCA template, Purple Knight
tests/Phase1.Tests.ps1               static tests for infra and scripts
tests/unit/                          Pester unit tests (mocked, run in CI)
tests/integration/                   Pester integration tests (run on the DC)
tests/stubs/ADStubs.ps1              stand-ins for AD cmdlets so CI can mock them
.github/workflows/ci.yml             runs build.ps1 (lint, test, package)
.github/workflows/release.yml        tag v*: build, GitHub release, optional gated lab preview
```

## Roadmap

Code for every phase is in the repo and tested in CI. "Run on the lab" means it has been executed
against the Azure lab and the results recorded.

- [x] Phase 1: network, Bastion, DC01 on Windows Server 2016, new forest (run on the lab)
- [x] Key Vault for the admin and DSRM passwords (run on the lab)
- [x] Phase 2: directory as code (`ADLab` module: tiered OUs, groups, users, GPO baselines)
- [x] Phase 3: Pester health and security tests against the live domain
- [x] Phase 4: build script and release pipeline
- [x] Phase 5: upgrade to Windows Server 2025 (DC02, FSMO transfer, demote DC01, raise functional level)
- [x] Phase 6: hardening and recovery (tiering, audit, LAPS, MachineAccountQuota, krbtgt, backup, drills, runbooks)
- [ ] Run phases 2 to 6 on the lab and record Purple Knight scores and drill timings

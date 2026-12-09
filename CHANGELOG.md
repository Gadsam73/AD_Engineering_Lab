# Changelog

All notable changes to the AD Engineering Lab. Versions follow semantic versioning; the module
version in `src/ADLab/ADLab.psd1` is stamped from the release tag.

## 1.0.0

### Phase 3: live tests
- Health integration tests: replication, SYSVOL (DFSR), services, dcdiag, DNS, FSMO, global catalogs, disk space.
- Security integration tests: privileged groups, AdminSDHolder orphans, krbtgt age, delegation, Kerberoasting and AS-REP exposure, reversible encryption, Guest, MachineAccountQuota, effective GPO settings, user rights, audit policy, LAPS.
- `Invoke-ADLabDirectory.ps1 -Mode Test` runs them without changing anything.

### Phase 4: pipeline
- `build.ps1` with Lint, Test and Package tasks; CI calls it.
- Release workflow on `v*` tags: build, GitHub release with module and lab zips, optional gated preview on the lab.

### Phase 5: upgrade to Windows Server 2025
- `infra/modules/domainController.bicep`; `main.bicep` can add DC02 and retire DC01 (Phase 1 names kept).
- Each DC gets a system state backup disk; disks and NIC are deleted with the VM.
- Module: `Install-ADLabDomainController`, `Move-ADLabFsmoRole`, `Uninstall-ADLabDomainController`, `Set-ADLabFunctionalLevel`, `Get-ADLabUpgradeReport`.
- `Invoke-ADLabUpgrade.ps1` runs the upgrade one stage at a time; runbook in `docs/runbooks`.
- `Deploy-ADLab.ps1` detects an upgraded lab and only redeploys its current topology.

### Phase 6: hardening and recovery
- GPO user rights (tier logon restrictions) and advanced audit policy as code, with drift detection.
- MachineAccountQuota, Windows LAPS, safe krbtgt rotation.
- System state backup, Recycle Bin tree restore, recovery drills (DeletedOU, GpoTamper).
- Architecture document, ADRs, runbooks (upgrade, krbtgt, forest recovery), RCA template, Purple Knight guide.

### Changed
- `Invoke-ADLabDirectory.ps1` takes `-Mode` (`-Preview` still works) and picks DC02 once DC01 is gone.
- Module version 1.0.0; 29 exported functions.

## 0.2.0

### Phase 2: directory as code
- `ADLab` module: tiered OUs, AGDLP groups, joiner/mover/leaver, delegation, PSOs, GPO baseline, drift check.
- Applied to DC01 through Run Command with `Invoke-ADLabDirectory.ps1`.

## 0.1.0

### Phase 1
- Network, Bastion Developer, DC01 on Windows Server 2016, new forest, Key Vault for secrets.

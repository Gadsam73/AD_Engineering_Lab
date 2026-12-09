# Runbook: upgrade the forest from Windows Server 2016 to 2025

Goal: replace DC01 (2016) with DC02 (2025) and raise the functional level, with no outage.
Every command runs from the repository root on your workstation after `az login`.

## Before you start

- [ ] CI is green on `main`.
- [ ] A system state backup from today: `./scripts/Invoke-ADLabDirectory.ps1 -Mode SystemStateBackup`
- [ ] The lab VMs are running: `./scripts/Stop-ADLab.ps1 -Start`
- [ ] You have about two hours, and accept the cost of a second VM while both DCs run.

## Stages

| # | Command | Expected result | Rollback |
| --- | --- | --- | --- |
| 1 | `./scripts/Invoke-ADLabUpgrade.ps1 -Stage PreCheck` | DC01 report, `DRIFT_COUNT=0`, all tests passed | Nothing changed |
| 2 | `./scripts/Invoke-ADLabUpgrade.ps1 -Stage AddDc02` | DC02 promoted, GC, in VNet DNS; tests pass on DC02 | Demote DC02 (`-Mode DemoteDc -VmName DC02`), delete it |
| 3 | `./scripts/Invoke-ADLabUpgrade.ps1 -Stage MoveFsmo` | Upgrade report: all five roles on DC02 | `-Mode MoveFsmo -VmName DC01 -Target DC01` |
| 4 | `./scripts/Invoke-ADLabUpgrade.ps1 -Stage DemoteDc01` | DC01 is a member server; DNS = DC02 only; tests pass on DC02 | Promote DC01 again (`-Mode PromoteReplica -VmName DC01`) |
| 5 | `./scripts/Invoke-ADLabUpgrade.ps1 -Stage RemoveDc01` | DC01 VM, disks, NIC, schedule and vault policy gone | None: restore from backup or rebuild |
| 6 | `./scripts/Invoke-ADLabUpgrade.ps1 -Stage RaiseLevel` | Domain and forest at Windows2025; LAPS configured; all tests pass | None once 2025 features are used |

## What to check between stages

- Replication: `repadmin /replsummary` shows 0 failures (also covered by the Health tests).
- SYSVOL: DFSR state 4 (Normal) on every DC.
- DNS: every DC resolves `_ldap._tcp.dc._msdcs.corp.adlab.internal` and points at a live DC.
- Clients pick up the new DNS servers after a DHCP renewal or restart.

## Interview notes

- Why not in place? See [ADR 0002](../adr/0002-upgrade-by-replacement.md).
- Transfer versus seize: a transfer asks the current holder to hand the role over and is safe;
  seizing is only for a holder that is gone for good, and that DC must never come back online.
- Windows Server 2025 DCs need forest functional level 2016 or higher, and 32k database pages
  become available only once every DC runs 2025 and the optional feature is enabled.

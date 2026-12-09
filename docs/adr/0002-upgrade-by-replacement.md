# ADR 0002: Upgrade domain controllers by replacement

Status: accepted

## Context

The forest starts on Windows Server 2016 and must end on Windows Server 2025 with no outage.

## Options

1. In-place OS upgrade of DC01: supported by Windows Setup, but it changes the one DC in place,
   carries over old state and has no clean rollback short of a restore.
2. Add a 2025 DC, move the FSMO roles, demote and remove the 2016 DC, then raise the functional
   level: the approach Microsoft recommends for domain controllers.

## Decision

Option 2, scripted as stages in `Invoke-ADLabUpgrade.ps1`, each one idempotent and verified by the
Phase 3 tests before the next.

## Consequences

- Both DCs run for a while, so the lab costs more during the upgrade.
- Rollback is possible until DC01 is demoted (move the roles back) and, for the functional level,
  until 2025-only features are used.
- Windows Server 2025 needs the forest at Windows Server 2016 functional level or higher, which is
  why Phase 1 created the forest at that level.
- Windows LAPS can only be configured once a 2019 or later DC exists, so it is applied after the
  upgrade; until then `Enable-ADLabWindowsLaps` reports a skip.

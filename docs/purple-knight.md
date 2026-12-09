# Measuring hardening with Purple Knight

Purple Knight is Semperis' free AD security assessment. Running it before and after Phase 6 turns
the hardening into a number you can show.

## Run it

1. Download Purple Knight from semperis.com on your own machine (registration needed).
2. Copy it to DC01 through the Bastion session (clipboard or a file share you control). Do not run
   unknown executables on a DC in production; in the lab, scan it first.
3. Run it as a domain user (it reads AD; it does not need admin rights for most checks).
4. Choose Active Directory only. Save the HTML and CSV reports under `reports/` locally.
   `reports/` is git-ignored: reports describe weaknesses and stay out of the repository.

## Record

| Run | Date | Overall score | AD Delegation | Account Security | AD Infrastructure | Group Policy | Kerberos |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Before Phase 6 | | | | | | | |
| After Phase 6 | | | | | | | |
| After Phase 5 upgrade | | | | | | | |

Only fill in numbers from real runs.

## Map findings to the lab

| Typical finding | Lab control |
| --- | --- |
| Users can add computers to the domain | `MachineAccountQuota = 0` |
| krbtgt password not changed recently | `-Mode RotateKrbtgt`, Security test "krbtgt was reset" |
| LAPS not deployed | `Enable-ADLabWindowsLaps` after the 2025 upgrade |
| Privileged users can log on to lower tiers | Tier logon restriction GPOs |
| Advanced audit policy not configured | `ADLab - Advanced Audit Policy` |
| Unconstrained delegation, Kerberoastable or AS-REP roastable accounts | Security integration tests fail if any appear |
| LLMNR, WDigest, SMB signing | Phase 2 GPO baseline |

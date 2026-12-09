# Runbook: rotate the krbtgt password

krbtgt's key signs every Kerberos ticket. AD keeps the current and the previous key, so:

- One reset: new tickets use the new key, existing tickets still validate with the old one.
- Two resets: the old key is gone, so every ticket signed before the first reset stops working.
  This is what invalidates a stolen krbtgt key (Golden Ticket).

## Routine rotation (every 180 days, `KrbtgtMaxPasswordAgeDays` in `config/domain.psd1`)

1. Check health first: `./scripts/Invoke-ADLabDirectory.ps1 -Mode Test` (no replication failures).
2. First reset: `./scripts/Invoke-ADLabDirectory.ps1 -Mode RotateKrbtgt`
3. Wait at least 10 hours (the maximum ticket lifetime) so every ticket has been renewed.
4. Second reset: run the same command again. It refuses if 10 hours have not passed.
5. Confirm with `-Mode Test`: the krbtgt age test passes.

## Incident (suspected Golden Ticket)

Run both resets back to back with `-Force`, accepting that users and services must get new tickets
(sign out and in, restart services). Then investigate how the key was obtained: DCSync rights,
a DC backup, or code running on a DC. The audit policy logs directory service access for DCSync.

## Safety checks built into `Reset-ADLabKrbtgtPassword`

- Stops if any DC reports a replication failure: a DC that misses the reset breaks authentication.
- Stops if the last reset was less than 10 hours ago, unless `-Force`.
- Replicates the krbtgt object to every other DC right after the reset.

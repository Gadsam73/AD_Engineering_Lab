# Runbook: Active Directory forest recovery

Use only when the whole forest is untrustworthy or unusable: ransomware on the DCs, a schema
corruption, or a compromise where attackers held Tier 0. For one deleted OU or a bad GPO, use the
Recycle Bin restore or the GPO revert instead (the recovery drills).

The steps follow Microsoft's "AD Forest Recovery Guide"; Semperis ADFR automates most of them.

## Decide

- [ ] Can the problem be fixed without a forest recovery? (Restore objects, revert GPOs, rebuild one DC.)
- [ ] Which backup is the last known good one, from before the compromise or corruption?
- [ ] Is the backup itself clean? Restoring a backup that contains the attacker's persistence brings it back.

## Recover (single-domain forest like this lab)

1. Isolate: shut down every DC (`./scripts/Stop-ADLab.ps1`) and keep them off the network.
2. Build a clean VM on an isolated network, same name and IP as the DC being restored.
3. Restore the system state from the backup disk: boot into Directory Services Restore Mode
   (DSRM password from Key Vault), then `wbadmin start systemstaterecovery -version:<id>`
   followed by an authoritative restore of SYSVOL (`msDFSR-Options = 1` on that DC's SYSVOL subscription).
4. On the restored DC, before reconnecting it:
   - Reset krbtgt twice (`Reset-ADLabKrbtgtPassword -Force` twice).
   - Reset the built-in Administrator, every Tier 0 account and every DC computer account twice.
   - Seize all FSMO roles to this DC; raise the RID pool by 100,000.
   - Remove metadata of every DC that will not come back (`ntdsutil` metadata cleanup).
   - Clean DNS of the removed DCs; make this DC a GC.
5. Bring the network back, then add new DCs by promotion (never restore more than one DC).
6. Re-apply the configuration and confirm with the tests: `-RunTests`, then `-Mode Test`.

## Afterwards

- Write an RCA with [the template](../rca/TEMPLATE.md).
- Review how Tier 0 was reached and close that path first.

## How ADLab helps

| Step | Native tool | ADLab |
| --- | --- | --- |
| Restore objects | Restore-ADObject (one at a time) | `Restore-ADLabDeletedObject` restores a whole tree, parents first |
| Find what changed | repadmin /showobjmeta | `Test-ADLabConfiguration` lists drift against config |
| Rebuild configuration | Manual | `Invoke-ADLabDirectory.ps1 -RunTests` reapplies everything and proves it |
| krbtgt | Script from Microsoft | `Reset-ADLabKrbtgtPassword` with replication and timing checks |

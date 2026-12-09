# ADR 0003: Enforce tiering with GPO user rights

Status: accepted

## Context

Tiering only works if a Tier 0 credential is never typed on, or cached by, a Tier 1 or Tier 2
machine. Separate admin accounts are a convention; something has to enforce it.

## Options

1. Authentication policies and silos: strong, but need claims support, Kerberos armoring and more
   moving parts than the lab warrants at the start.
2. Deny logon user rights in GPOs linked per tier: native, well understood, easy to audit with
   `secedit` and Purple Knight.

## Decision

Option 2. `config/gpos.psd1` holds the rights; `Set-ADLabGpoSecurityPolicy` writes them to the
GPO's `GptTmpl.inf` with group SIDs resolved at run time, registers the security client-side
extension and raises the GPO version. Drift is detected by comparing the file with config.

| GPO | Linked to | Denies |
| --- | --- | --- |
| Tier 0 Logon Restrictions | Tier 1 servers, workstations | Every logon type to Tier 0 groups |
| Tier 1 Logon Restrictions | Workstations | Network, interactive and RDP logon to Tier 1 admins |
| Tier 0 Asset Protection | Domain Controllers, Tier 0 devices | Interactive, RDP, batch and service logon to Tier 1 and Tier 2 admins |

## Consequences

- Network logon to DCs stays allowed for everyone, because LDAP and Group Policy need it.
- Rights are replaced, not merged, for the listed rights in these GPOs; other rights stay as the
  Default Domain Controllers Policy sets them.
- Authentication policies and silos are a natural next step once Tier 0 devices exist.

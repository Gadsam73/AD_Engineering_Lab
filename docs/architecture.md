# Architecture

The lab is a single-domain forest, `corp.adlab.internal`, on Azure. Everything is built from this
repository: Bicep for Azure, the `ADLab` PowerShell module for the directory, Pester for proof.

## Azure

```mermaid
flowchart LR
    subgraph rg["Resource group rg-adlab (West Europe)"]
        kv["Key Vault<br/>labadmin-password, dsrm-password<br/>access policies: you, DC identities (get)"]
        bas["Bastion Developer<br/>(no public IP)"]
        subgraph vnet["VNet 10.0.0.0/16, DNS = the DCs"]
            subgraph t0["snet-tier0 10.0.1.0/24, NSG: no inbound"]
                dc01["DC01 10.0.1.4<br/>Windows Server 2016<br/>F: NTDS/SYSVOL, G: backup"]
                dc02["DC02 10.0.1.5<br/>Windows Server 2025<br/>(Phase 5)"]
            end
        end
    end
    you["Your workstation<br/>az CLI + PowerShell 7"] -- "Run Command (ARM API)" --> dc01
    you -- "Run Command" --> dc02
    you -. "browser RDP" .-> bas -.-> dc01
    dc01 -- "managed identity, IMDS" --> kv
    dc02 -- "managed identity, IMDS" --> kv
    dc01 <-- "AD replication" --> dc02
```

- No public IPs and no inbound NSG rules. Administration is Azure Run Command (through the ARM API,
  with your Azure sign-in) or Bastion Developer for the odd interactive session.
- Secrets never leave Key Vault except into the VM that needs them: ARM reads the admin password
  through a Key Vault reference; each DC reads DSRM and labadmin with its own managed identity.
- Contributor is enough for everything: Key Vault uses access policies, not RBAC role assignments.

## Directory

```mermaid
flowchart TB
    root["corp.adlab.internal"]
    root --> admin["Admin"]
    admin --> t0["Tier0: Accounts, Groups, Devices"]
    admin --> t1["Tier1: Accounts, Groups, Servers"]
    admin --> t2["Tier2: Accounts, Groups"]
    root --> corp["Corp"]
    corp --> users["Users/&lt;Department&gt;"]
    corp --> ws["Workstations"]
    corp --> groups["Groups: Role (GG), Resource (DL)"]
    root --> svc["ServiceAccounts"]
    root --> q["Quarantine: Computers, DisabledUsers"]
    root --> dcou["Domain Controllers"]
```

Access follows AGDLP: accounts go into Global role groups, role groups into Domain Local resource
groups, and only resource groups get permissions. Admin accounts are separate per tier, and GPO
user rights stop credentials from crossing tiers (see [ADR 0003](adr/0003-tiering-with-user-rights.md)).

## Change flow

```mermaid
sequenceDiagram
    participant Dev as You
    participant GH as GitHub (CI)
    participant WS as Workstation
    participant DC as Domain controller
    Dev->>GH: pull request (config or code)
    GH->>GH: build.ps1: Bicep, PSScriptAnalyzer, Pester unit tests
    Dev->>WS: Invoke-ADLabDirectory.ps1 -Mode WhatIf
    WS->>DC: Run Command: module + config bundle
    DC-->>WS: planned changes
    Dev->>WS: Invoke-ADLabDirectory.ps1 -RunTests
    WS->>DC: apply, gpupdate, integration tests
    DC-->>WS: changes, drift (must be 0), test results
```

## Why these choices

| Decision | Record |
| --- | --- |
| Run Command instead of WinRM or RDP for automation | [ADR 0001](adr/0001-run-command-for-automation.md) |
| Upgrade by adding a new DC, not in place | [ADR 0002](adr/0002-upgrade-by-replacement.md) |
| Tiering enforced with GPO user rights | [ADR 0003](adr/0003-tiering-with-user-rights.md) |
| Key Vault access policies instead of RBAC | Phase 1 section of the README |

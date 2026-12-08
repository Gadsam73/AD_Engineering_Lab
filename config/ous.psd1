# Organizational units, as paths relative to the domain root ("Parent/Child").
# Parents must appear before children. Tier model: Admin/Tier0-2 hold privileged identities,
# Corp holds everyday users and machines, Quarantine catches new computers and leavers.
@{
    OUs = @(
        @{ Path = 'Admin'; Description = 'Privileged identities, split by tier' }
        @{ Path = 'Admin/Tier0'; Description = 'Tier 0: control of the identity plane (AD, PKI, DCs)' }
        @{ Path = 'Admin/Tier0/Accounts'; Description = 'Tier 0 admin accounts' }
        @{ Path = 'Admin/Tier0/Groups'; Description = 'Tier 0 admin groups' }
        @{ Path = 'Admin/Tier0/Devices'; Description = 'Tier 0 servers and privileged access workstations' }
        @{ Path = 'Admin/Tier1'; Description = 'Tier 1: servers and applications' }
        @{ Path = 'Admin/Tier1/Accounts'; Description = 'Tier 1 admin accounts' }
        @{ Path = 'Admin/Tier1/Groups'; Description = 'Tier 1 admin groups' }
        @{ Path = 'Admin/Tier1/Servers'; Description = 'Tier 1 member servers' }
        @{ Path = 'Admin/Tier2'; Description = 'Tier 2: workstations and helpdesk' }
        @{ Path = 'Admin/Tier2/Accounts'; Description = 'Tier 2 admin and helpdesk accounts' }
        @{ Path = 'Admin/Tier2/Groups'; Description = 'Tier 2 admin groups' }
        @{ Path = 'Corp'; Description = 'Everyday users, devices and access groups' }
        @{ Path = 'Corp/Users'; Description = 'Employees, one OU per department' }
        @{ Path = 'Corp/Users/Finance'; Description = 'Finance department' }
        @{ Path = 'Corp/Users/HR'; Description = 'Human Resources department' }
        @{ Path = 'Corp/Users/IT'; Description = 'IT department' }
        @{ Path = 'Corp/Users/Sales'; Description = 'Sales department' }
        @{ Path = 'Corp/Workstations'; Description = 'Domain-joined client computers' }
        @{ Path = 'Corp/Groups'; Description = 'Access groups (AGDLP)' }
        @{ Path = 'Corp/Groups/Role'; Description = 'Global role groups: who people are' }
        @{ Path = 'Corp/Groups/Resource'; Description = 'Domain local resource groups: what they can access' }
        @{ Path = 'ServiceAccounts'; Description = 'gMSA and service accounts' }
        @{ Path = 'Quarantine'; Description = 'Objects not yet placed, and leavers' }
        @{ Path = 'Quarantine/Computers'; Description = 'Default location for newly joined computers (redircmp)' }
        @{ Path = 'Quarantine/DisabledUsers'; Description = 'Leavers: disabled and stripped of access' }
    )
}

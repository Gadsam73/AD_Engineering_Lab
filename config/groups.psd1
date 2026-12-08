# Groups follow AGDLP: Accounts go into Global role groups, which nest into Domain Local
# resource groups, which get Permissions on resources.
# MemberOf may name groups defined here or built-in groups such as 'Domain Admins'.
@{
    Groups = @(
        # Tier admin groups
        @{ Name = 'GG-T0-Admins'; Path = 'Admin/Tier0/Groups'; Scope = 'Global'; Description = 'Tier 0 administrators'; MemberOf = @('Domain Admins') }
        @{ Name = 'GG-T1-ServerAdmins'; Path = 'Admin/Tier1/Groups'; Scope = 'Global'; Description = 'Tier 1 server administrators'; MemberOf = @() }
        @{ Name = 'GG-T2-Helpdesk'; Path = 'Admin/Tier2/Groups'; Scope = 'Global'; Description = 'Tier 2 helpdesk: password resets and unlocks in Corp/Users'; MemberOf = @() }

        # Role groups (Global)
        @{ Name = 'GG-Role-Finance'; Path = 'Corp/Groups/Role'; Scope = 'Global'; Description = 'Finance employees'; MemberOf = @('DL-FS-Finance-RW', 'DL-FS-Shared-RO') }
        @{ Name = 'GG-Role-HR'; Path = 'Corp/Groups/Role'; Scope = 'Global'; Description = 'HR employees'; MemberOf = @('DL-FS-HR-RW', 'DL-FS-Shared-RO') }
        @{ Name = 'GG-Role-IT'; Path = 'Corp/Groups/Role'; Scope = 'Global'; Description = 'IT employees'; MemberOf = @('DL-FS-Shared-RW') }
        @{ Name = 'GG-Role-Sales'; Path = 'Corp/Groups/Role'; Scope = 'Global'; Description = 'Sales employees'; MemberOf = @('DL-FS-Sales-RW', 'DL-FS-Finance-RO', 'DL-FS-Shared-RO') }

        # Resource groups (Domain Local), used for file share permissions on SRV01 later
        @{ Name = 'DL-FS-Finance-RW'; Path = 'Corp/Groups/Resource'; Scope = 'DomainLocal'; Description = 'Finance share: modify'; MemberOf = @() }
        @{ Name = 'DL-FS-Finance-RO'; Path = 'Corp/Groups/Resource'; Scope = 'DomainLocal'; Description = 'Finance share: read'; MemberOf = @() }
        @{ Name = 'DL-FS-HR-RW'; Path = 'Corp/Groups/Resource'; Scope = 'DomainLocal'; Description = 'HR share: modify'; MemberOf = @() }
        @{ Name = 'DL-FS-Sales-RW'; Path = 'Corp/Groups/Resource'; Scope = 'DomainLocal'; Description = 'Sales share: modify'; MemberOf = @() }
        @{ Name = 'DL-FS-Shared-RW'; Path = 'Corp/Groups/Resource'; Scope = 'DomainLocal'; Description = 'Shared share: modify'; MemberOf = @() }
        @{ Name = 'DL-FS-Shared-RO'; Path = 'Corp/Groups/Resource'; Scope = 'DomainLocal'; Description = 'Shared share: read'; MemberOf = @() }
    )

    # Every department in users.csv gets its OU (Corp/Users/<Department>) and this role group.
    DepartmentRoleGroups = @{
        Finance = 'GG-Role-Finance'
        HR      = 'GG-Role-HR'
        IT      = 'GG-Role-IT'
        Sales   = 'GG-Role-Sales'
    }
}

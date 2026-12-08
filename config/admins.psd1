# Separate admin accounts per tier: an admin never uses their everyday account for admin work.
# Sensitive = "Account is sensitive and cannot be delegated". Tier 0 also goes into Protected Users.
@{
    Admins = @(
        @{ SamAccountName = 't0-jdoe'; GivenName = 'Jordan'; Surname = 'Doe'; Tier = 0; Groups = @('GG-T0-Admins', 'Protected Users'); Sensitive = $true }
        @{ SamAccountName = 't1-jdoe'; GivenName = 'Jordan'; Surname = 'Doe'; Tier = 1; Groups = @('GG-T1-ServerAdmins'); Sensitive = $true }
        @{ SamAccountName = 't1-amensah'; GivenName = 'Ama'; Surname = 'Mensah'; Tier = 1; Groups = @('GG-T1-ServerAdmins'); Sensitive = $true }
        @{ SamAccountName = 't2-kuwase'; GivenName = 'Keza'; Surname = 'Uwase'; Tier = 2; Groups = @('GG-T2-Helpdesk'); Sensitive = $false }
        @{ SamAccountName = 't2-pnowak'; GivenName = 'Piotr'; Surname = 'Nowak'; Tier = 2; Groups = @('GG-T2-Helpdesk'); Sensitive = $false }
    )
}

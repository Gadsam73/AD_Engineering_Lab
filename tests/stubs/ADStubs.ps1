# Empty stand-ins for the ActiveDirectory and GroupPolicy cmdlets the ADLab module calls.
# Pester can only mock commands that exist, and CI runners (Linux) have neither module.
# Each stub declares the parameters the module uses, so Mock -ParameterFilter works.
# Unit tests always mock these; a stub that is called for real throws.

$stubs = @{
    'Get-ADOrganizationalUnit'                = 'param($Filter, $Identity)'
    'New-ADOrganizationalUnit'                = 'param($Name, $Path, $Description, $ProtectedFromAccidentalDeletion)'
    'Get-ADGroup'                             = 'param($Filter, $Identity, $Properties)'
    'New-ADGroup'                             = 'param($Name, $SamAccountName, $GroupScope, $GroupCategory, $Path, $Description)'
    'Get-ADGroupMember'                       = 'param($Identity)'
    'Add-ADGroupMember'                       = 'param($Identity, $Members)'
    'Remove-ADGroupMember'                    = 'param($Identity, $Members, [switch] $Confirm)'
    'Get-ADUser'                              = 'param($Filter, $Identity, $Properties)'
    'New-ADUser'                              = 'param($Name, $SamAccountName, $UserPrincipalName, $GivenName, $Surname, $DisplayName, $Title, $Department, $Path, $AccountPassword, $ChangePasswordAtLogon, $Enabled, $AccountNotDelegated)'
    'Set-ADUser'                              = 'param($Identity, $Description)'
    'Move-ADObject'                           = 'param($Identity, $TargetPath)'
    'Disable-ADAccount'                       = 'param($Identity)'
    'Get-ADDomain'                            = 'param()'
    'Get-ADFineGrainedPasswordPolicy'         = 'param($Filter, $Identity)'
    'New-ADFineGrainedPasswordPolicy'         = 'param($Name, $ProtectedFromAccidentalDeletion, $Precedence, $MinPasswordLength, $PasswordHistoryCount, $MaxPasswordAge, $MinPasswordAge, $LockoutThreshold, $LockoutDuration, $LockoutObservationWindow, $ComplexityEnabled, $ReversibleEncryptionEnabled)'
    'Set-ADFineGrainedPasswordPolicy'         = 'param($Identity, $Precedence, $MinPasswordLength, $PasswordHistoryCount, $MaxPasswordAge, $MinPasswordAge, $LockoutThreshold, $LockoutDuration, $LockoutObservationWindow, $ComplexityEnabled, $ReversibleEncryptionEnabled)'
    'Get-ADFineGrainedPasswordPolicySubject'  = 'param($Identity)'
    'Add-ADFineGrainedPasswordPolicySubject'  = 'param($Identity, $Subjects)'
    'Get-GPO'                                 = 'param($Name, $Guid, [switch] $All)'
    'New-GPO'                                 = 'param($Name, $Comment)'
    'Get-GPRegistryValue'                     = 'param($Name, $Key, $ValueName)'
    'Set-GPRegistryValue'                     = 'param($Name, $Key, $ValueName, $Type, $Value)'
    'Get-GPInheritance'                       = 'param($Target)'
    'New-GPLink'                              = 'param($Name, $Target, $LinkEnabled)'
    'Backup-GPO'                              = 'param($Guid, $Path)'
    'Get-GPOReport'                           = 'param($Guid, $ReportType, $Path)'
}

foreach ($name in $stubs.Keys) {
    if (Get-Command -Name $name -CommandType Cmdlet, Function -ErrorAction SilentlyContinue) { continue }
    $body = "[CmdletBinding()] $($stubs[$name]) throw 'Stub $name was called without a mock.'"
    Set-Item -Path "function:global:$name" -Value ([scriptblock]::Create($body))
}

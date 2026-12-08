@{
    Severity     = @('Error', 'Warning')
    ExcludeRules = @(
        # Deployment scripts talk to the person running them.
        'PSAvoidUsingWriteHost',
        # Run Command passes the DSRM and admin passwords as strings; Phase 2 moves them to Key Vault.
        'PSAvoidUsingConvertToSecureStringWithPlainText',
        'PSAvoidUsingPlainTextForPassword'
    )
}

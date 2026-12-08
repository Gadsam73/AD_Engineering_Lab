@{
    Severity     = @('Error', 'Warning')
    ExcludeRules = @(
        # Deployment scripts talk to the person running them.
        'PSAvoidUsingWriteHost',
        # DC01 turns the DSRM password it reads from Key Vault's REST API into a SecureString.
        'PSAvoidUsingConvertToSecureStringWithPlainText'
    )
}

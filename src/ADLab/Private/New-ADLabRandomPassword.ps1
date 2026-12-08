function New-ADLabRandomPassword {
    <#
    .SYNOPSIS
        Returns a random SecureString that meets Windows complexity rules. Nobody ever sees it:
        accounts get a fresh password from the helpdesk flow when someone needs to use them.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Builds an in-memory object; changes no system state.')]
    [CmdletBinding()]
    [OutputType([securestring])]
    param(
        [ValidateRange(16, 128)]
        [int] $Length = 24
    )
    $sets = @('ABCDEFGHJKLMNPQRSTUVWXYZ', 'abcdefghijkmnopqrstuvwxyz', '23456789', '!#%+-=?@^_')
    $all = -join $sets
    # RandomNumberGenerator.GetInt32 does not exist on .NET Framework (Windows PowerShell 5.1).
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    $buffer = New-Object -TypeName byte[] -ArgumentList 4
    $next = {
        param([int] $Max)
        $rng.GetBytes($buffer)
        [int]([System.BitConverter]::ToUInt32($buffer, 0) % [uint32]$Max)
    }
    $chars = New-Object -TypeName System.Collections.Generic.List[char]
    foreach ($set in $sets) { $chars.Add($set[(& $next $set.Length)]) }
    while ($chars.Count -lt $Length) { $chars.Add($all[(& $next $all.Length)]) }
    for ($i = $chars.Count - 1; $i -gt 0; $i--) {
        $j = & $next ($i + 1)
        $tmp = $chars[$i]; $chars[$i] = $chars[$j]; $chars[$j] = $tmp
    }
    $rng.Dispose()
    $secure = New-Object -TypeName System.Security.SecureString
    foreach ($c in $chars) { $secure.AppendChar($c) }
    $secure.MakeReadOnly()
    $secure
}

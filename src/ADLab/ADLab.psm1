# Loads private helpers, then public functions (one function per file).
# Compatible with Windows PowerShell 5.1, which is what runs on the domain controllers.
$ErrorActionPreference = 'Stop'

foreach ($folder in 'Private', 'Public') {
    $path = Join-Path -Path $PSScriptRoot -ChildPath $folder
    if (Test-Path -Path $path) {
        Get-ChildItem -Path $path -Filter '*.ps1' | ForEach-Object -Process { . $_.FullName }
    }
}

$ErrorActionPreference = 'Stop'
foreach ($file in Get-ChildItem (Split-Path $PSScriptRoot) -Filter '*.ps1') {
    $errorsFound = $null
    $tokens = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tokens, [ref]$errorsFound)
    if ($errorsFound.Count) { throw ($errorsFound -join [Environment]::NewLine) }
}

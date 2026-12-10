# amxmlc-container.ps1: amxmlc-container for PowerShell. Takes amxmlc's
# arguments.
. (Join-Path $PSScriptRoot "lib/common.ps1")
Invoke-FlashContainer -Image adl -Tool amxmlc -Arguments $args

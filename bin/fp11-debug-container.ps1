# fp11-debug-container.ps1: fp11-debug-container for PowerShell. Takes the projector's arguments.
. (Join-Path $PSScriptRoot "lib/common.ps1")
Invoke-FlashContainer -Image fp11 -Tool debug -Arguments $args

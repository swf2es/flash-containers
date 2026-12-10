# fp32-debug-container.ps1: fp32-debug-container for PowerShell. Takes the projector's arguments.
. (Join-Path $PSScriptRoot "lib/common.ps1")
Invoke-FlashContainer -Image fp32 -Tool debug -Arguments $args

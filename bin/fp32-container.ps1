# fp32-container.ps1: fp32-container for PowerShell. Takes the projector's arguments.
. (Join-Path $PSScriptRoot "lib/common.ps1")
Invoke-FlashContainer -Image fp32 -Tool release -Arguments $args

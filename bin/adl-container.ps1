# adl-container.ps1: adl-container for PowerShell (Windows, with Docker
# Desktop or Podman Desktop; or pwsh anywhere). Takes adl's arguments; write
# adl's "--" quoted, '--', as PowerShell takes a bare one for itself.
. (Join-Path $PSScriptRoot "lib/common.ps1")
Invoke-FlashContainer -Image adl -Tool adl -Arguments $args

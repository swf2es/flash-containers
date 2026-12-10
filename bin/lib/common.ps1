# Dot-sourced by the bin/*-container.ps1 wrappers: Invoke-FlashContainer runs
# a tool of images/<image> in a container of its own, with podman or docker
# (Docker Desktop or Podman Desktop on Windows, which run the same Linux
# image in WSL2), and exits with its status. The environment variables and
# the --build and --shell flags are those of bin/lib/common.sh.
#
# Paths: the current directory is mounted at /work and the tool runs there,
# so relative paths work as they are; an absolute path in an argument (or
# after "=" in one) is mounted and rewritten to the container's path.

$ErrorActionPreference = "Stop"

$FcRoot = (Resolve-Path (Join-Path $PSScriptRoot "../..")).Path

function Stop-FlashContainers([string] $Message) {
    [Console]::Error.WriteLine("flash-containers: $Message")
    exit 125
}

function Get-FlashContainersEngine {
    if (-not [string]::IsNullOrWhiteSpace($env:FLASH_CONTAINERS_ENGINE)) {
        return $env:FLASH_CONTAINERS_ENGINE
    }
    foreach ($candidate in @("podman", "docker")) {
        if (Get-Command $candidate -ErrorAction SilentlyContinue) {
            return $candidate
        }
    }
    Stop-FlashContainers "neither podman nor docker is installed"
}

# The image an image builds FROM, if it is one of these (see common.sh).
function Get-FlashContainersBase([string] $Image) {
    $line = Select-String -LiteralPath (Join-Path $FcRoot "images/$Image/Containerfile") `
        -Pattern "^ARG BASE=localhost/flash-containers-([a-z0-9-]+)" | Select-Object -First 1
    if ($line) { return $line.Matches[0].Groups[1].Value }
    return $null
}

# The same tag as common.sh gives: a hash of "<sha256>  <path>`n" lines, one
# a file of images/<image>, its bases' and images/common, sorted by path.
function Get-FlashContainersImageRef([string] $Image) {
    $images = Join-Path $FcRoot "images"
    $dirs = @($Image)
    $base = Get-FlashContainersBase $Image
    while ($base) {
        $dirs += $base
        $base = Get-FlashContainersBase $base
    }
    $lines = foreach ($dir in ($dirs + "common")) {
        Get-ChildItem -Path (Join-Path $images $dir) -Recurse -File | ForEach-Object {
            $relative = $_.FullName.Substring($images.Length + 1).Replace("\", "/")
            $hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $_.FullName).Hash.ToLowerInvariant()
            [pscustomobject]@{ Path = $relative; Line = "$hash  $relative`n" }
        }
    }
    $sorted = [System.Collections.Generic.List[object]]::new()
    $sorted.AddRange([object[]] $lines)
    $sorted.Sort([System.Comparison[object]] { param($a, $b) [string]::CompareOrdinal($a.Path, $b.Path) })
    $text = -join ($sorted | ForEach-Object { $_.Line })
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $digest = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($text))
    $hex = -join ($digest | ForEach-Object { $_.ToString("x2") })
    return "localhost/flash-containers-${Image}:$($hex.Substring(0, 12))"
}

# Builds an image, its base first if that is missing.
function Build-FlashContainersImage([string] $Engine, [string] $Image, [string] $Ref) {
    Confirm-FlashContainersLicenses $Image
    $extra = @()
    $base = Get-FlashContainersBase $Image
    if ($base) {
        $baseRef = Get-FlashContainersImageRef $base
        & $Engine image inspect $baseRef *> $null
        if ($LASTEXITCODE -ne 0) {
            Build-FlashContainersImage $Engine $base $baseRef
        }
        $extra += @("--build-arg", "BASE=$baseRef")
    }
    [Console]::Error.WriteLine("flash-containers: building $Ref (once; it downloads its runtime)")
    if ($env:FLASH_CONTAINERS_BUILD_ARGS) {
        $extra += -split $env:FLASH_CONTAINERS_BUILD_ARGS
    }
    # The build's output on stderr: stdout is the tool's.
    & $Engine build -t $Ref --build-arg ACCEPT_LICENSE=yes @extra `
        -f (Join-Path $FcRoot "images/$Image/Containerfile") (Join-Path $FcRoot "images") |
        ForEach-Object { [Console]::Error.WriteLine($_) }
    if ($LASTEXITCODE -ne 0) {
        Stop-FlashContainers "building $Ref failed"
    }
}

$script:FcAccepted = $false

function Confirm-FlashContainersLicenses([string] $Image) {
    if ($script:FcAccepted -or
        @("yes", "1", "true") -contains "$env:FLASH_CONTAINERS_ACCEPT_LICENSES".ToLowerInvariant()) {
        $script:FcAccepted = $true
        return
    }
    if (-not [Console]::IsInputRedirected) {
        Write-Host "flash-containers: building the $Image image downloads a runtime under"
        Write-Host "its owner's licence (see README.md, `"Licences`")."
        $answer = Read-Host "Do you accept it? [y/N]"
        if ($answer -match "^[yY]") {
            $script:FcAccepted = $true
            return
        }
    }
    Stop-FlashContainers ("the $Image image downloads a runtime under its owner's licence: set " +
        "FLASH_CONTAINERS_ACCEPT_LICENSES=yes to accept it (see README.md)")
}

function Get-FlashContainersZone {
    $id = [System.TimeZoneInfo]::Local.Id
    if ($id -match "/") {
        return $id
    }
    $iana = $null
    $convert = [System.TimeZoneInfo].GetMethod("TryConvertWindowsIdToIanaId", [type[]] @([string], [string].MakeByRefType()))
    if ($convert -and [System.TimeZoneInfo]::TryConvertWindowsIdToIanaId($id, [ref] $iana)) {
        return $iana
    }
    return "UTC"
}

function Invoke-FlashContainer([string] $Image, [string] $Tool, [string[]] $Arguments) {
    if ($null -eq $Arguments) {
        $Arguments = @()
    }

    $rebuild = $false
    $shell = $false
    while ($Arguments.Count -gt 0 -and @("--build", "--shell") -contains $Arguments[0]) {
        if ($Arguments[0] -eq "--build") { $rebuild = $true } else { $shell = $true }
        $Arguments = @($Arguments | Select-Object -Skip 1)
    }

    $engine = Get-FlashContainersEngine
    if (-not [string]::IsNullOrWhiteSpace($env:FLASH_CONTAINERS_IMAGE)) {
        $ref = $env:FLASH_CONTAINERS_IMAGE
    } else {
        $ref = Get-FlashContainersImageRef $Image
        & $engine image inspect $ref *> $null
        if ($rebuild -or $LASTEXITCODE -ne 0) {
            Build-FlashContainersImage $engine $Image $ref
        }
    }

    if ($rebuild -and -not $shell -and $Arguments.Count -eq 0) {
        exit 0
    }

    $work = $PWD.ProviderPath
    $runArguments = @(
        "run", "--rm", "--network", "host",
        "-e", "TZ=$(if ($env:TZ) { $env:TZ } else { Get-FlashContainersZone })",
        "--mount", "type=bind,source=$work,target=/work",
        "--workdir", "/work"
    )

    # Filled by $translate, which sees them by dynamic scope.
    $mounted = @{}
    $mounts = [System.Collections.Generic.List[string]]::new()
    $translate = {
        param([string] $path)
        if (-not [System.IO.Path]::IsPathRooted($path) -or $path.StartsWith("/")) {
            return $path
        }
        $full = [System.IO.Path]::GetFullPath($path)
        if ($full.StartsWith($work, [System.StringComparison]::OrdinalIgnoreCase)) {
            return "/work" + $full.Substring($work.Length).Replace("\", "/")
        }
        $dir = if (Test-Path -LiteralPath $full -PathType Container) { $full } else { Split-Path -Parent $full }
        while ($dir -and -not (Test-Path -LiteralPath $dir -PathType Container)) {
            $dir = Split-Path -Parent $dir
        }
        if (-not $dir) {
            return $path
        }
        if (-not $mounted.ContainsKey($dir)) {
            $mounted[$dir] = "/mnt/fc$($mounted.Count)"
            $mounts.Add("--mount")
            $mounts.Add("type=bind,source=$dir,target=$($mounted[$dir])")
        }
        return $mounted[$dir] + $full.Substring($dir.Length).Replace("\", "/")
    }

    $toolArguments = foreach ($argument in $Arguments) {
        if ($argument -match "^(-[^=]+=)(.+)$" -and [System.IO.Path]::IsPathRooted($Matches[2])) {
            $Matches[1] + (& $translate $Matches[2])
        } else {
            & $translate $argument
        }
    }
    $toolArguments = @($toolArguments)
    $runArguments += $mounts

    foreach ($name in @("FLASH_CONTAINERS_TIMEOUT", "FLASH_CONTAINERS_SCREEN", "FLASH_CONTAINERS_CAPTURE",
            "FLASH_CONTAINERS_VNC", "FLASH_CONTAINERS_DIALOGS")) {
        $value = [Environment]::GetEnvironmentVariable($name)
        if ($value) {
            $runArguments += @("-e", "$name=$value")
        }
    }
    if ($env:FLASH_CONTAINERS_RUN_ARGS) {
        $runArguments += -split $env:FLASH_CONTAINERS_RUN_ARGS
    }

    if ($shell) {
        if (-not [Console]::IsInputRedirected -and -not [Console]::IsOutputRedirected) {
            $runArguments += "-it"
        }
        & $engine @runArguments $ref shell @toolArguments
    } else {
        & $engine @runArguments $ref $Tool @toolArguments
    }
    exit $LASTEXITCODE
}

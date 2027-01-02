[CmdletBinding()]
param(
    [string]$OutputZip = ""
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$RepoRoot = Split-Path -Parent $PSScriptRoot
$AddonRoot = Join-Path $RepoRoot "addons"
. (Join-Path $PSScriptRoot "release-modules.ps1")
$DistDir = Join-Path $RepoRoot "dist"
$StagingDir = Join-Path $DistDir "_staging"

if ([string]::IsNullOrWhiteSpace($OutputZip)) {
    $OutputZip = Join-Path $DistDir "Agio-Release.zip"
}

$Modules = @(Get-AgioReleaseModules -AddonRoot $AddonRoot)

# Development-only addons: never in the release. The QA tester carries sample data for the windows (Agio_QA) and
# Agio_LiveTests runs in-game development checks; the staging folder is checked for them below, so a future change to
# $Modules cannot ship them by accident.
$ExcludedModules = @(
    "Agio_QA",
    "Agio_LiveTests"
)

$stopwatch = [System.Diagnostics.Stopwatch]::StartNew()

try {
    foreach ($mod in $Modules) {
        $src = Join-Path $AddonRoot $mod
        if (-not (Test-Path -LiteralPath $src -PathType Container)) {
            throw "Required module not found: $src"
        }
    }

    if (Test-Path -LiteralPath $StagingDir) {
        Remove-Item -LiteralPath $StagingDir -Recurse -Force
    }
    New-Item -ItemType Directory -Path $StagingDir -Force | Out-Null

    foreach ($mod in $Modules) {
        $src = Join-Path $AddonRoot $mod
        $dst = Join-Path $StagingDir $mod
        Copy-Item -LiteralPath $src -Destination $dst -Recurse -Force
    }

    $outputParent = Split-Path -Parent $OutputZip
    if (-not (Test-Path -LiteralPath $outputParent)) {
        New-Item -ItemType Directory -Path $outputParent -Force | Out-Null
    }
    if (Test-Path -LiteralPath $OutputZip) {
        Remove-Item -LiteralPath $OutputZip -Force
    }

    foreach ($mod in $ExcludedModules) {
        $excludedDir = Join-Path $StagingDir $mod
        if (Test-Path -LiteralPath $excludedDir) {
            throw "Development-only module in the release staging folder: $excludedDir"
        }
    }

    # The development flag never ships: a DevMode.lua left in the repo folder is removed from the staging copy.
    $devModeFile = Join-Path $StagingDir "Agio\DevMode.lua"
    if (Test-Path -LiteralPath $devModeFile) {
        Remove-Item -LiteralPath $devModeFile -Force
        Write-Host "Excluded Agio\DevMode.lua (development build flag) from the release."
    }
    if (Test-Path -LiteralPath $devModeFile) {
        throw "DevMode.lua is still in the release staging folder: $devModeFile"
    }

    # The licence and the credits of other projects travel with the addon.
    Copy-Item -LiteralPath (Join-Path $RepoRoot "LICENSE") -Destination (Join-Path $StagingDir "Agio/LICENSE.txt")
    Copy-Item -LiteralPath (Join-Path $RepoRoot "docs/third-party-notices.md") -Destination (Join-Path $StagingDir "Agio/THIRD-PARTY-NOTICES.txt")

    & (Join-Path $PSScriptRoot "write-manifest.ps1") -AddOnsDir $StagingDir

    Compress-Archive -Path (Join-Path $StagingDir "*") -DestinationPath $OutputZip -Force
    $zipInfo = Get-Item -LiteralPath $OutputZip
    $stopwatch.Stop()

    Write-Host ("Release built: {0} ({1:N1} KB) in {2} ms" -f $zipInfo.FullName, ($zipInfo.Length / 1KB), $stopwatch.ElapsedMilliseconds)
}
finally {
    if (Test-Path -LiteralPath $StagingDir) {
        Remove-Item -LiteralPath $StagingDir -Recurse -Force
    }
}

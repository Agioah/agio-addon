param(
    [string]$TargetAddOns = '',
    # Development build: deploys every module (the QA tester included) and writes DevMode.lua (Agio.DEV_MODE = true)
    # into the deployed Agio folder only. Without the switch the deploy is a player build: exactly the release modules
    # (scripts/release-modules.txt), no QA tester and no DevMode.lua.
    [switch]$Dev
)

$ErrorActionPreference = 'Stop'
$ToolsDir = $PSScriptRoot
$AddonRoot = Join-Path (Split-Path -Parent $ToolsDir) 'addons'
. (Join-Path $ToolsDir 'release-modules.ps1')

# The WoW AddOns folder is never written in the repo. It comes from -TargetAddOns, then the environment variable
# AGIO_WOW_DIR, then the untracked scripts/local.ps1 ($AgioWowDir). See scripts/local.example.ps1.
if (-not $TargetAddOns -and $env:AGIO_WOW_DIR) {
    $TargetAddOns = $env:AGIO_WOW_DIR
}
$LocalConfig = Join-Path $ToolsDir 'local.ps1'
if (-not $TargetAddOns -and (Test-Path -LiteralPath $LocalConfig -PathType Leaf)) {
    . $LocalConfig
    if ($AgioWowDir) {
        $TargetAddOns = $AgioWowDir
    }
}
if (-not $TargetAddOns) {
    throw ('No WoW AddOns folder configured. Set the environment variable AGIO_WOW_DIR to the folder ' +
        '(...\_forever_\Interface\AddOns), or create scripts/local.ps1 with $AgioWowDir = ''<wow-dir>'' ' +
        '(copy scripts/local.example.ps1; that file is untracked).')
}
if (-not (Test-Path -LiteralPath $TargetAddOns -PathType Container)) {
    throw "Target AddOns directory not found: $TargetAddOns"
}
Write-Output ('TARGET: ' + $TargetAddOns)

# Every module this repo can deploy, and the QA tester (development only).
$DeployableModules = @(
    'Agio',
    'Agio_AH',
    'Agio_Accounting',
    'Agio_Mail',
    'Agio_Tooltips',
    'Agio_Professions',
    'Agio_Farm',
    'Agio_Deals',
    'Agio_History',
    'Agio_HistoryCopy',
    'Agio_Prices',
    'Agio_Houses',
    'Agio_Realms',
    'Agio_Import'
)
$DevOnlyModules = @('Agio_QA')
# Development addons installed by -Dev but never removed by a plain deploy (deploy:release leaves them intact).
$KeepDevModules = @('Agio_LiveTests')
# Retired modules (not installed any more). Any installed copy is removed. Agio_HistorySeed was retired in 0.10.0; the
# Dashboard is part of the core since 0.18.0 and Agio_Backup was removed in the same change. Agio_Arbitrage became Agio_Deals.
$DisabledModules = @('Agio_HistorySeed', 'Agio_Dashboard', 'Agio_Backup', 'Agio_Arbitrage')
# Files the Agio Sync app writes into an installed module (sync/core writer.rs and bridge.rs); a deploy keeps them. The
# pricebook files live in Agio_Prices, Agio_History, Agio_Houses and Agio_Realms: every module folder is protected the same way.
$SyncOwnedPatterns = @('.etag-state.json', 'pricebook_*.lua', 'pricebook_*.json')

# Dev: everything. Player build: the release list only. Only the Agio modules this script manages are ever removed;
# nothing else in the AddOns folder is touched.
if ($Dev) {
    $Wanted = @($DeployableModules + $DevOnlyModules) + $KeepDevModules
} else {
    $Wanted = @(Get-AgioReleaseModules -AddonRoot $AddonRoot)
}

foreach ($mod in $DisabledModules) {
    $installed = Join-Path $TargetAddOns $mod
    if (Test-Path -LiteralPath $installed) {
        Remove-Item -LiteralPath $installed -Recurse -Force
        Write-Output ('REMOVED_DISABLED: ' + $installed)
    }
}

# A managed module that this build does not ship (the QA tester in a player build, or a module left out of the release
# list) is removed if an earlier deploy installed it.
foreach ($mod in @($DeployableModules + $DevOnlyModules)) {
    if ($Wanted -contains $mod) {
        continue
    }
    $installed = Join-Path $TargetAddOns $mod
    if (Test-Path -LiteralPath $installed) {
        Remove-Item -LiteralPath $installed -Recurse -Force
        Write-Output ('REMOVED_NOT_IN_BUILD: ' + $installed)
    }
}

foreach ($mod in $Wanted) {
    $src = Join-Path $AddonRoot $mod
    $dst = Join-Path $TargetAddOns $mod
    if (-not (Test-Path -LiteralPath $src -PathType Container)) {
        throw "Source module missing: $src"
    }
    # The Agio Sync app writes its own files into the installed module (sync/core: writer.rs and bridge.rs): the market
    # data (pricebook_*.lua, pricebook_history_*.json and the other pricebook_*.json) and the sync state
    # (.etag-state.json). The repo ships only placeholders for the pricebook Lua files. The files are kept across the
    # deploy, so an update never wipes the player's market data or the sync state:
    #  - a real pricebook_*.lua (not the "Placeholder overwritten by agio-sync" stub) is kept over the repo copy;
    #  - any other Sync file that the repo does not ship is kept as it is.
    $kept = @{}
    if (Test-Path -LiteralPath $dst) {
        Get-ChildItem -LiteralPath $dst -File | Where-Object {
            $name = $_.Name
            $owned = $false
            foreach ($pattern in $SyncOwnedPatterns) {
                if ($name -like $pattern) { $owned = $true }
            }
            $owned
        } | ForEach-Object {
            $bytes = [System.IO.File]::ReadAllBytes($_.FullName)
            if ($_.Name -like 'pricebook_*.lua') {
                $head = [System.Text.Encoding]::UTF8.GetString($bytes, 0, [Math]::Min(120, $bytes.Length))
                if (-not $head.Contains('Placeholder overwritten by agio-sync')) {
                    $kept[$_.Name] = $bytes
                }
            } elseif (-not (Test-Path -LiteralPath (Join-Path $src $_.Name) -PathType Leaf)) {
                $kept[$_.Name] = $bytes
            }
        }
        Remove-Item -LiteralPath $dst -Recurse -Force
    }
    Copy-Item -LiteralPath $src -Destination $dst -Recurse -Force
    foreach ($name in $kept.Keys) {
        [System.IO.File]::WriteAllBytes((Join-Path $dst $name), $kept[$name])
        Write-Output ('KEPT_SYNC_FILE: ' + $mod + '\' + $name)
    }
    if ($DevOnlyModules -contains $mod -or $KeepDevModules -contains $mod) {
        Write-Output ('DEPLOYED_DEV: ' + $mod + ' -> ' + $dst)
    } else {
        Write-Output ('DEPLOYED: ' + $mod + ' -> ' + $dst)
    }
}

# The development flag is written into the deployed core only; it is never in the repo (.gitignore) or in the release ZIP.
# WoW Forever errors on missing TOC entries, so DevMode.lua is injected into the deployed Agio.toc only with -Dev.
$DevModeDst = Join-Path $TargetAddOns 'Agio\DevMode.lua'
$DeployedToc = Join-Path $TargetAddOns 'Agio\Agio.toc'
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
if ($Dev) {
    $devModeLua = @'
-- Written by scripts/deploy.ps1 -Dev into the WoW folder only. A development build: the log settings exist.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.DEV_MODE = true
'@
    [System.IO.File]::WriteAllText($DevModeDst, $devModeLua, $utf8NoBom)
    $tocText = [System.IO.File]::ReadAllText($DeployedToc, $utf8NoBom)
    if ($tocText -notmatch '(?m)^DevMode\.lua\r?$') {
        $eol = if ($tocText.Contains("`r`n")) { "`r`n" } else { "`n" }
        $updatedToc = $tocText -replace '(?m)^(Core\\Strings\.lua)(\r?)$', ('$1' + $eol + 'DevMode.lua')
        if ($updatedToc -eq $tocText) {
            throw "Core\Strings.lua not found in deployed TOC: $DeployedToc"
        }
        [System.IO.File]::WriteAllText($DeployedToc, $updatedToc, $utf8NoBom)
    }
    Write-Output ('DEV_MODE_WRITTEN: ' + $DevModeDst)
} elseif (Test-Path -LiteralPath $DevModeDst) {
    Remove-Item -LiteralPath $DevModeDst -Force
    Write-Output ('REMOVED_DEV_MODE: ' + $DevModeDst)
} else {
    Write-Output 'PLAYER_BUILD: no DevMode.lua deployed'
}

& (Join-Path $ToolsDir 'write-manifest.ps1') -AddOnsDir $TargetAddOns

Write-Output ('DEPLOY_OK: ' + $Wanted.Count + ' modules copied to ' + $TargetAddOns)

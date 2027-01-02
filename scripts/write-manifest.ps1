param(
    [Parameter(Mandatory = $true)]
    [string]$AddOnsDir,

    [string[]]$Modules,

    [string]$MinSyncVersion = '0.1.0',

    [string]$SupportedUntil = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if (-not (Test-Path -LiteralPath $AddOnsDir)) {
    throw "AddOnsDir not found: $AddOnsDir"
}

if (-not $Modules -or $Modules.Count -eq 0) {
    $Modules = @(
        Get-ChildItem -LiteralPath $AddOnsDir -Directory |
            Where-Object { $_.Name -eq 'Agio' -or $_.Name -like 'Agio_*' } |
            Select-Object -ExpandProperty Name
    )
}

$coreToc = Join-Path (Join-Path $AddOnsDir 'Agio') 'Agio.toc'
if (-not (Test-Path -LiteralPath $coreToc)) {
    throw "Core TOC not found: $coreToc"
}

$addonVersion = $null
foreach ($line in Get-Content -LiteralPath $coreToc -Encoding UTF8) {
    if ($line -match '^##\s*Version:\s*(.+?)\s*$') {
        $addonVersion = $Matches[1].Trim()
        break
    }
}
if (-not $addonVersion) {
    throw "Could not read ## Version from $coreToc"
}

$resolvedRoot = (Resolve-Path -LiteralPath $AddOnsDir).Path.TrimEnd('\', '/')
$files = [ordered]@{}

foreach ($mod in ($Modules | Sort-Object)) {
    $modDir = Join-Path $resolvedRoot $mod
    if (-not (Test-Path -LiteralPath $modDir)) {
        continue
    }
    $entries = Get-ChildItem -LiteralPath $modDir -File -Recurse | Sort-Object FullName
    foreach ($entry in $entries) {
        $name = $entry.Name
        if ($name -eq 'manifest.json' -or $name -eq '.etag-state.json' -or $name -like 'pricebook_*.lua' -or $name -like 'pricebook_*.json') {
            continue
        }
        $rel = $entry.FullName.Substring($resolvedRoot.Length + 1).Replace('\', '/')
        # The development flag changes after the deploy: the viewer leaves its capture request in it. With its hash here,
        # Agio Sync would take the install for a mixed one, stop writing prices and turn its features off in the game.
        if ($rel -eq 'Agio/DevMode.lua') {
            continue
        }
        $hash = (Get-FileHash -LiteralPath $entry.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
        $files[$rel] = $hash
    }
}

$manifest = [ordered]@{
    schema_version   = 1
    addon_version    = $addonVersion
    min_sync_version = $MinSyncVersion
    formats          = [ordered]@{
        pricebook = [ordered]@{ min = 1; max = 2 }
        houses    = [ordered]@{ min = 1; max = 2 }
        history   = [ordered]@{ min = 1; max = 2 }
    }
    # The compact price files this addon reads (docs/spec/02, "Compact format 1"). Without it Agio Sync writes the raw ones.
    packed_format    = 1
    files            = $files
}

if ($SupportedUntil -and $SupportedUntil.Trim().Length -gt 0) {
    $manifest['supported_until'] = $SupportedUntil.Trim()
}

$outPath = Join-Path (Join-Path $resolvedRoot 'Agio') 'manifest.json'
$json = $manifest | ConvertTo-Json -Depth 5
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($outPath, $json + "`n", $utf8NoBom)

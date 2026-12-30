# Shared by deploy.ps1 and build-release-zip.ps1: the modules of the player (release) build, read from
# scripts/release-modules.txt. Every listed module must have a TOC, must not be the development-only QA tester, and every
# module it requires (TOC Dependencies / RequiredDeps that is a folder of addons/) must be listed too.

function Get-AgioReleaseModules {
    param(
        [Parameter(Mandatory = $true)][string]$AddonRoot
    )

    $listPath = Join-Path $PSScriptRoot 'release-modules.txt'
    if (-not (Test-Path -LiteralPath $listPath -PathType Leaf)) {
        throw "Release module list not found: $listPath"
    }

    $modules = @(Get-Content -LiteralPath $listPath |
            ForEach-Object { ($_ -replace '#.*$', '').Trim() } |
            Where-Object { $_ -ne '' })
    if ($modules.Count -eq 0) {
        throw "The release module list is empty: $listPath"
    }
    if ($modules -contains 'Agio_QA') {
        throw 'Agio_QA is development-only and cannot be listed in scripts/release-modules.txt.'
    }
    if ($modules -contains 'Agio_LiveTests') {
        throw 'Agio_LiveTests is development-only and cannot be listed in scripts/release-modules.txt.'
    }

    foreach ($mod in $modules) {
        $toc = Join-Path (Join-Path $AddonRoot $mod) "$mod.toc"
        if (-not (Test-Path -LiteralPath $toc -PathType Leaf)) {
            throw "Release module '$mod' has no TOC at $toc"
        }

        $required = @()
        foreach ($line in (Get-Content -LiteralPath $toc)) {
            if ($line -match '^##\s*(Dependencies|RequiredDeps)\s*:\s*(.+)$') {
                $required += @($Matches[2] -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
            }
        }

        foreach ($dep in $required) {
            $isAddonFolder = Test-Path -LiteralPath (Join-Path $AddonRoot $dep) -PathType Container
            if ($isAddonFolder -and ($modules -notcontains $dep)) {
                throw "Release module '$mod' requires '$dep', which is not listed in scripts/release-modules.txt"
            }
        }
    }

    return $modules
}

# C:\Workspace V2\IPA VIEWER\scripts\install-ipa.ps1
# Extracts CFBundleIdentifier from an unsigned .ipa, installs it via vphoned (auto ad-hoc signed), unlocks, and launches to foreground.
param(
    [Parameter(Mandatory = $true)][string]$IpaPath,
    [string]$BundleId = '',
    [int]$Port = 4456
)
$ErrorActionPreference = 'Stop'

$resolvedIpa = (Resolve-Path -LiteralPath $IpaPath).Path
if (-not $BundleId) {
    $BundleId = (& python -c "
import zipfile, plistlib, sys
with zipfile.ZipFile(sys.argv[1], 'r') as z:
    plists = [n for n in z.namelist() if n.startswith('Payload/') and n.endswith('.app/Info.plist') and n.count('/') == 2]
    if not plists: sys.exit(1)
    info = plistlib.loads(z.read(plists[0]))
    print(info['CFBundleIdentifier'])
" $resolvedIpa).Trim()
}

if (-not $BundleId) {
    throw "Could not determine CFBundleIdentifier from $resolvedIpa"
}

$ctl = Join-Path $env:LOCALAPPDATA 'Programs\vphone-windows\vphone-ctl.ps1'
if (-not (Test-Path -LiteralPath $ctl)) {
    throw "vphone-ctl.ps1 not found at $ctl"
}

$sw = [Diagnostics.Stopwatch]::StartNew()
Write-Host "[install-ipa] Installing $resolvedIpa (BundleId: $BundleId)..."
& $ctl -Port $Port -Install $resolvedIpa -Launch $BundleId
$sw.Stop()
Write-Host ("[install-ipa] Completed in {0:N2}s" -f $sw.Elapsed.TotalSeconds)

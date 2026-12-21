# C:\Workspace V2\IPA VIEWER\scripts\start-vphone-tuned.ps1
# Launches vphone-windows 0.5.50 with performance & AMD Radeon RX 9070 XT Vulkan tuning:
# - VK_LOADER_LAYERS_DISABLE=~implicit~ (prevents OBS/Steam/Rockstar/RenderDoc Vulkan hooks from corrupting metal2vulkan)
# - VPHONE_DISK_CACHE=unsafe (eliminates Windows FlushFileBuffers stalls on iOS APFS/SQLite writes)
# - VPHONE_TB_SIZE=8192 (8 GiB ARM64->x64 TCG JIT code cache on 32 GB RAM hosts)
param(
    [string]$VM = (Join-Path $env:LOCALAPPDATA 'vphone-windows\phone'),
    [switch]$SafeMode
)
$ErrorActionPreference = 'Stop'

$vphoneDir = Join-Path $env:LOCALAPPDATA 'Programs\vphone-windows'
$vphonePs1 = Join-Path $vphoneDir 'vphone.ps1'
if (-not (Test-Path -LiteralPath $vphonePs1)) {
    throw "vphone-windows launcher not found at $vphonePs1"
}

$env:VK_LOADER_LAYERS_DISABLE = '~implicit~'
$env:VPHONE_DISK_CACHE = 'unsafe'
$env:VPHONE_TB_SIZE = '8192'

$argsList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $vphonePs1, '-VM', $VM)
if ($SafeMode) { $argsList += '-Safe' }

Write-Host "[vphone-tuned] Launching VM: $VM"
Write-Host "[vphone-tuned] VK_LOADER_LAYERS_DISABLE=$($env:VK_LOADER_LAYERS_DISABLE) | VPHONE_DISK_CACHE=$($env:VPHONE_DISK_CACHE) | VPHONE_TB_SIZE=$($env:VPHONE_TB_SIZE)"
& powershell.exe @argsList

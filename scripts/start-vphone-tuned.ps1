# C:\Workspace V2\IPA VIEWER\scripts\start-vphone-tuned.ps1
# Launches vphone-windows 0.5.50 with performance & AMD Radeon RX 9070 XT Vulkan tuning:
# - VK_LOADER_LAYERS_DISABLE=~implicit~ (prevents OBS/Steam/Rockstar/RenderDoc Vulkan hooks from corrupting metal2vulkan)
# - VPHONE_DISK_CACHE=unsafe (eliminates Windows FlushFileBuffers stalls on iOS APFS/SQLite writes)
# - Dynamic VPHONE_TB_SIZE sized safely within Windows commit limit (ram0=8GB + 2.5GB Vulkan headroom)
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

$os = Get-CimInstance Win32_OperatingSystem
$freeCommitMB = [int]($os.FreeVirtualMemory / 1024)
# Reserve 10,752 MB (8,192 MB guest RAM + 2,560 MB QEMU/Vulkan commit overhead)
$safeTbMB = [Math]::Min(6144, [Math]::Max(2048, $freeCommitMB - 10752))

$env:VK_LOADER_LAYERS_DISABLE = '~implicit~'
$env:VPHONE_DISK_CACHE = 'unsafe'
$env:VPHONE_TB_SIZE = "$safeTbMB"

$argsList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $vphonePs1, '-VM', $VM)
if ($SafeMode) { $argsList += '-Safe' }

Write-Host "[vphone-tuned] Launching VM: $VM (FreeCommit=${freeCommitMB}MB -> TB_SIZE=${safeTbMB}MB)"
Write-Host "[vphone-tuned] VK_LOADER_LAYERS_DISABLE=$($env:VK_LOADER_LAYERS_DISABLE) | VPHONE_DISK_CACHE=$($env:VPHONE_DISK_CACHE)"
& powershell.exe @argsList

# IpaViewerStudio/build.ps1
# Compiles IpaViewerStudio.exe directly from auditable C# source using Microsoft's installed Roslyn/Framework csc.exe (zero external downloads).
$ErrorActionPreference = 'Stop'

$projDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$outDir = Join-Path $projDir 'bin\Release'
New-Item -ItemType Directory -Path $outDir -Force | Out-Null
$outExe = Join-Path $outDir 'IpaViewerStudio.exe'

$roslynCsc = 'C:\Program Files\Microsoft Visual Studio\18\Community\MSBuild\Current\Bin\Roslyn\csc.exe'
$fxDir = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319'
$fxCsc = Join-Path $fxDir 'csc.exe'

$csc = if (Test-Path -LiteralPath $roslynCsc) { $roslynCsc } elseif (Test-Path -LiteralPath $fxCsc) { $fxCsc } else { throw 'No Microsoft C# compiler (csc.exe) found on system.' }

$refs = @(
    (Join-Path $fxDir 'System.dll'),
    (Join-Path $fxDir 'System.Core.dll'),
    (Join-Path $fxDir 'System.Net.Http.dll'),
    (Join-Path $fxDir 'System.Web.Extensions.dll'),
    (Join-Path $fxDir 'System.Xaml.dll'),
    (Join-Path $fxDir 'System.Xml.dll'),
    (Join-Path $fxDir 'WPF\WindowsBase.dll'),
    (Join-Path $fxDir 'WPF\PresentationCore.dll'),
    (Join-Path $fxDir 'WPF\PresentationFramework.dll')
) | ForEach-Object { "/reference:$_" }

$xamlRes = '/resource:' + (Join-Path $projDir 'MainWindow.xaml') + ',IpaViewerStudio.MainWindow.xaml'
$sources = @(
    (Join-Path $projDir 'App.xaml.cs'),
    (Join-Path $projDir 'MainWindow.xaml.cs')
)

$cscArgs = @(
    '/nologo',
    '/target:winexe',
    '/optimize+',
    '/platform:anycpu',
    "/out:$outExe",
    $xamlRes
) + $refs + $sources

Write-Host "[build] Compiling IpaViewerStudio.exe with $csc..."
& $csc @cscArgs
if ($LASTEXITCODE -ne 0) {
    throw "csc.exe failed with exit code $LASTEXITCODE"
}
$info = Get-Item -LiteralPath $outExe
Write-Host "[build] Built $($info.FullName) ($($info.Length) bytes)"

<#
.SYNOPSIS
    Builds SpotiSaver for Windows 11 (unpackaged, self-contained WinUI 3 app + native Win32 .scr stub).
.EXAMPLE
    .\scripts\build.ps1
    .\scripts\build.ps1 -Configuration Release -Arch x64
    .\scripts\build.ps1 -Arch arm64
#>
[CmdletBinding()]
param(
    [ValidateSet("Debug", "Release")]
    [string]$Configuration = "Release",

    [ValidateSet("auto", "x64", "arm64")]
    [string]$Arch = "auto"
)

$ErrorActionPreference = "Stop"

if ($Arch -eq "auto") {
    $Arch = if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64") { "arm64" } else { "x64" }
}

$Platform = if ($Arch -eq "arm64") { "ARM64" } else { "x64" }
$Rid = "win-$Arch"

$RepoWinRoot = Split-Path -Parent $PSScriptRoot
$AppProj = Join-Path $RepoWinRoot "src\SpotiSaver.App\SpotiSaver.App.csproj"
$StubDir = Join-Path $RepoWinRoot "src\SpotiSaver.ScrStub"
$DistDir = Join-Path $RepoWinRoot "dist\SpotiSaver"

Write-Host "==> Building SpotiSaver WinUI 3 ($Configuration | $Rid)" -ForegroundColor Cyan

if (Test-Path $DistDir) {
    Remove-Item -Recurse -Force $DistDir
}
New-Item -ItemType Directory -Force -Path $DistDir | Out-Null

# 1. Publish unpackaged self-contained WinUI 3 app
dotnet publish $AppProj `
    -c $Configuration `
    -r $Rid `
    -p:Platform=$Platform `
    -p:WindowsPackageType=None `
    -p:WindowsAppSDKSelfContained=true `
    -p:SelfContained=true `
    -o $DistDir

if ($LASTEXITCODE -ne 0) {
    throw "dotnet publish failed with exit code $LASTEXITCODE"
}

# 2. Compile tiny native Win32 .scr stub (supports System32 dropdown + /p <HWND> desk.cpl preview)
$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
$vcVars = $null

if (Test-Path $vswhere) {
    $vsPath = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
    if ($vsPath) {
        $candidate = Join-Path $vsPath "VC\Auxiliary\Build\vcvarsall.bat"
        if (Test-Path $candidate) {
            $vcVars = $candidate
        }
    }
}

$scrOut = Join-Path $DistDir "SpotiSaver.scr"
if ($vcVars) {
    Write-Host "==> Compiling native Win32 SpotiSaver.scr stub ($Arch)" -ForegroundColor Cyan
    $vcArch = if ($Arch -eq "arm64") { "amd64_arm64" } else { "amd64" }
    $objDir = Join-Path $RepoWinRoot "obj\ScrStub\$Arch"
    New-Item -ItemType Directory -Force -Path $objDir | Out-Null

    $rcFile = Join-Path $StubDir "SpotiSaver.ScrStub.rc"
    $resFile = Join-Path $objDir "SpotiSaver.ScrStub.res"
    $cppFile = Join-Path $StubDir "main.cpp"

    $buildCmd = "`"$vcVars`" $vcArch && rc /nologo /fo `"$resFile`" `"$rcFile`" && cl /nologo /O2 /EHsc /std:c++17 /MT /DUNICODE /D_UNICODE `"$cppFile`" `"$resFile`" /Fe:`"$scrOut`" /Fo:`"$objDir\\`" /link /SUBSYSTEM:WINDOWS"
    cmd.exe /c $buildCmd
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to compile SpotiSaver.scr stub (exit $LASTEXITCODE)"
    }
    Write-Host "==> Native SpotiSaver.scr compiled: $scrOut" -ForegroundColor Green
}
else {
    Write-Warning "MSVC C++ Build Tools not found via vswhere. Creating per-user SpotiSaver.scr copy of SpotiSaver.exe instead."
    Write-Warning "For System32 + Windows Screen Saver Settings preview (/p), install 'Desktop development with C++' in Visual Studio Installer and re-run build.ps1."
    Copy-Item (Join-Path $DistDir "SpotiSaver.exe") $scrOut -Force
}

Write-Host ""
Write-Host "Build complete! Output folder:" -ForegroundColor Green
Write-Host "  $DistDir"
Write-Host ""
Write-Host "Next steps:" -ForegroundColor Cyan
Write-Host "  1. Launch app:         $DistDir\SpotiSaver.exe"
Write-Host "  2. Install saver:      .\scripts\install-screensaver.ps1"
Write-Host "  3. Test fullscreen:    $DistDir\SpotiSaver.exe --screensaver"

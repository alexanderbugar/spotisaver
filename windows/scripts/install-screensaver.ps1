<#
.SYNOPSIS
    Installs SpotiSaver to %LocalAppData%\SpotiSaver\App and activates it as your Windows 11 screen saver.
.PARAMETER PerUser
    Skip copying SpotiSaver.scr to C:\Windows\System32 (requires no UAC elevation; works on idle,
    though the classic desk.cpl dropdown only enumerates System32).
#>
[CmdletBinding()]
param(
    [switch]$PerUser,
    [int]$TimeoutSeconds = 300
)

$ErrorActionPreference = "Stop"

$RepoWinRoot = Split-Path -Parent $PSScriptRoot
$DistDir = Join-Path $RepoWinRoot "dist\SpotiSaver"
$InstallDir = Join-Path $env:LOCALAPPDATA "SpotiSaver\App"

if (-not (Test-Path (Join-Path $DistDir "SpotiSaver.exe"))) {
    throw "Build output not found in $DistDir. Run .\scripts\build.ps1 first."
}

Write-Host "==> Copying SpotiSaver to $InstallDir" -ForegroundColor Cyan
New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
Copy-Item -Path (Join-Path $DistDir "*") -Destination $InstallDir -Recurse -Force

$exePath = Join-Path $InstallDir "SpotiSaver.exe"
$localScr = Join-Path $InstallDir "SpotiSaver.scr"

# Record exe location so SpotiSaver.scr in System32 always finds SpotiSaver.exe
New-Item -Path "HKCU:\Software\SpotiSaver" -Force | Out-Null
Set-ItemProperty -Path "HKCU:\Software\SpotiSaver" -Name "AppExePath" -Value $exePath

$activeScrPath = $localScr

if (-not $PerUser) {
    $scrInfo = Get-Item $localScr
    # Native stub is < 500 KB; if fallback copied the managed launcher, keep it in InstallDir next to DLLs.
    if ($scrInfo.Length -lt 1MB) {
        $sysScr = Join-Path $env:SystemRoot "System32\SpotiSaver.scr"
        Write-Host "==> Installing SpotiSaver.scr into $sysScr" -ForegroundColor Cyan
        try {
            Copy-Item -LiteralPath $localScr -Destination $sysScr -Force
            $activeScrPath = $sysScr
        }
        catch [System.UnauthorizedAccessException] {
            Write-Host "Requesting administrator permission to copy SpotiSaver.scr to System32..." -ForegroundColor Yellow
            Start-Process powershell.exe -Verb RunAs -Wait -ArgumentList @(
                "-NoProfile", "-WindowStyle", "Hidden", "-Command",
                "Copy-Item -LiteralPath '$($localScr.Replace("'", "''"))' -Destination '$($sysScr.Replace("'", "''"))' -Force"
            )
            if (Test-Path $sysScr) {
                $activeScrPath = $sysScr
            }
        }
    }
    else {
        Write-Warning "SpotiSaver.scr is not the standalone native stub; registering per-user next to WinUI DLLs."
    }
}

Write-Host "==> Activating screen saver in HKCU\Control Panel\Desktop" -ForegroundColor Cyan
$desktopKey = "HKCU:\Control Panel\Desktop"
Set-ItemProperty -Path $desktopKey -Name "SCRNSAVE.EXE" -Value $activeScrPath
Set-ItemProperty -Path $desktopKey -Name "ScreenSaveActive" -Value "1"
Set-ItemProperty -Path $desktopKey -Name "ScreenSaveTimeOut" -Value "$TimeoutSeconds"

# Notify Windows immediately via SystemParametersInfo
Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class WinSpi {
    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool SystemParametersInfo(uint uiAction, uint uiParam, IntPtr pvParam, uint fWinIni);
}
"@
[WinSpi]::SystemParametersInfo(0x0011, 1, [IntPtr]::Zero, 3) | Out-Null
[WinSpi]::SystemParametersInfo(0x000F, [uint32]$TimeoutSeconds, [IntPtr]::Zero, 3) | Out-Null

Write-Host ""
Write-Host "SpotiSaver is installed and active!" -ForegroundColor Green
Write-Host "  App:          $exePath"
Write-Host "  Screen Saver: $activeScrPath"
Write-Host "  Idle Timeout: $TimeoutSeconds seconds"
Write-Host ""
Write-Host "Tip: Run 'control.exe desk.cpl,,@screensaver' to adjust wait time or lock-on-resume." -ForegroundColor Cyan

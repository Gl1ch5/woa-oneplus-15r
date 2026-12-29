<#
.SYNOPSIS
    Fast parallel Ultra-Nano Windows 11 ARM64 stripper for RAM-disk / OnePlus 15R (macan).
#>

param(
    [Parameter(Mandatory=$true)][string]$WimPath,
    [string]$WorkDir = "C:\woa_ultra",
    [string]$EditionMatch = "Pro",
    [string]$OutputFile = "Win11_ARM64_macan_ultranano.esd",
    [string]$WimlibExe = ""
)

$ErrorActionPreference = "Stop"
$sw = [System.Diagnostics.Stopwatch]::StartNew()

New-Item -ItemType Directory -Force -Path $WorkDir | Out-Null
$mountDir = Join-Path $WorkDir "mount"
New-Item -ItemType Directory -Force -Path $mountDir | Out-Null
$outPath = Join-Path $WorkDir $OutputFile

# 1. Select Windows 11 Pro index
$imgs = Get-WindowsImage -ImagePath "$WimPath"
$target = $imgs | Where-Object { $_.ImageName -eq "Windows 11 $EditionMatch" } | Select-Object -First 1
if (-not $target) { $target = $imgs | Where-Object { $_.ImageName -like "Windows 11*" } | Select-Object -First 1 }
$idx = [int]$target.ImageIndex
Write-Host "[1/6] Exporting index $idx ($($target.ImageName))..." -ForegroundColor Cyan

$workingWim = Join-Path $WorkDir "work.wim"
if (Test-Path $workingWim) { Remove-Item -Force $workingWim }
if ($WimlibExe -and (Test-Path $WimlibExe)) {
    & "$WimlibExe" export "$WimPath" $idx "$workingWim" --compress=none --threads=4
} else {
    & dism /Export-Image /SourceImageFile:"$WimPath" /SourceIndex:$idx /DestinationImageFile:"$workingWim" /Compress:none
}
if ($LASTEXITCODE -ne 0) { throw "Export failed ($LASTEXITCODE)" }

Write-Host "[2/6] Mounting WIM to $mountDir ($($sw.Elapsed.ToString('mm\:ss')))..." -ForegroundColor Cyan
& dism /Mount-Wim /WimFile:"$workingWim" /Index:1 /MountDir:"$mountDir"
if ($LASTEXITCODE -ne 0) { throw "Mount-Wim failed ($LASTEXITCODE)" }

# 3. Remove provisioned Appx packages
Write-Host "[3/6] Stripping Appx bloat ($($sw.Elapsed.ToString('mm\:ss')))..." -ForegroundColor Cyan
$keepAppx = @("Microsoft.VCLibs","Microsoft.UI.Xaml","Microsoft.NET.Native","Microsoft.WindowsAppRuntime","Microsoft.WindowsTerminal")
foreach ($pkg in (Get-AppxProvisionedPackage -Path $mountDir)) {
    $keep = $false
    foreach ($k in $keepAppx) { if ($pkg.PackageName -like "*$k*") { $keep = $true; break } }
    if (-not $keep) {
        try { Remove-AppxProvisionedPackage -Path $mountDir -PackageName $pkg.PackageName -ErrorAction Stop | Out-Null } catch {}
    }
}

# 4. Parallel heavy directory & driver cleanup
Write-Host "[4/6] Parallel strip of WinRE, Edge, OneDrive, Defender, Speech/IME, DriverStore bloat ($($sw.Elapsed.ToString('mm\:ss')))..." -ForegroundColor Cyan
$deadTargets = @(
    "Windows\System32\Recovery\Winre.wim",
    "Windows\System32\OneDriveSetup.exe",
    "Windows\SysWOW64\OneDriveSetup.exe",
    "Program Files (x86)\Microsoft\Edge",
    "Program Files (x86)\Microsoft\EdgeCore",
    "Program Files (x86)\Microsoft\EdgeUpdate",
    "Program Files (x86)\Microsoft\EdgeWebView",
    "Program Files\Windows Defender",
    "Program Files (x86)\Windows Defender",
    "ProgramData\Microsoft\Windows Defender",
    "Windows\Speech",
    "Windows\Speech_OneCore",
    "Windows\IME",
    "Windows\Help",
    "Windows\Web\4K",
    "Windows\Web\TouchKeyboard",
    "Windows\System32\InputMethod",
    "Windows\System32\migwiz",
    "Windows\SoftwareDistribution",
    "Windows\WinSxS\Backup",
    "Windows\WinSxS\Temp",
    "Windows\WinSxS\ManifestCache"
) | ForEach-Object { Join-Path $mountDir $_ }

$repo = Join-Path $mountDir "Windows\System32\DriverStore\FileRepository"
if (Test-Path $repo) {
    $deadTargets += (Get-ChildItem $repo -Directory | Where-Object {
        $_.Name -like "prn*" -or $_.Name -like "mdm*" -or $_.Name -like "scn*" -or $_.Name -like "bth*" -or $_.Name -like "fax*"
    }).FullName
}

$deadTargets | ForEach-Object -Parallel {
    if (Test-Path $_) {
        & takeown /F "$_" /R /A /D Y 2>$null | Out-Null
        & icacls "$_" /grant "*S-1-5-32-544:(F)" /T /C /Q 2>$null | Out-Null
        if ((Get-Item $_ -Force).PSIsContainer) {
            & cmd /c "rmdir /s /q `"$_`"" 2>$null
        } else {
            Remove-Item -LiteralPath $_ -Force -ErrorAction SilentlyContinue
        }
    }
} -ThrottleLimit 8

# 4b. Aggressive WinSxS strip (keeps only essential SxS GUI/CRT assemblies so Explorer & Win32 apps work)
Write-Host "  Stripping redundant WinSxS assemblies in parallel ($($sw.Elapsed.ToString('mm\:ss')))..." -ForegroundColor Cyan
$winsxs = Join-Path $mountDir "Windows\WinSxS"
if (Test-Path $winsxs) {
    $keepSxsPatterns = @(
        "Manifests", "Catalogs", "FileMaps", "InstallTemp",
        "*common-controls*", "*gdiplus*", "*microsoft.vc*", "*crt*",
        "*msxml*", "*mfc*", "*atl*", "*system.windows.forms*",
        "*windows-uac*", "*fusion*"
    )
    $sxsDirs = Get-ChildItem $winsxs -Directory | Where-Object {
        $name = $_.Name
        $match = $false
        foreach ($p in $keepSxsPatterns) {
            if ($name -like $p) { $match = $true; break }
        }
        -not $match
    }
    Write-Host "  Removing $($sxsDirs.Count) WinSxS folders in parallel..." -ForegroundColor Cyan
    $sxsDirs.FullName | ForEach-Object -Parallel {
        & takeown /F "$_" /R /A /D Y 2>$null | Out-Null
        & icacls "$_" /grant "*S-1-5-32-544:(F)" /T /C /Q 2>$null | Out-Null
        & cmd /c "rmdir /s /q `"$_`"" 2>$null
    } -ThrottleLimit 8
}

# 5. Offline Registry tweaks
Write-Host "[5/6] Patching offline registry ($($sw.Elapsed.ToString('mm\:ss')))..." -ForegroundColor Cyan
& reg load HKLM\WOA_SYS (Join-Path $mountDir "Windows\System32\config\SYSTEM") | Out-Null
& reg load HKLM\WOA_SW  (Join-Path $mountDir "Windows\System32\config\SOFTWARE") | Out-Null
& reg load HKLM\WOA_DEF (Join-Path $mountDir "Users\Default\NTUSER.DAT") | Out-Null
try {
    foreach ($k in @("BypassTPMCheck","BypassSecureBootCheck","BypassRAMCheck","BypassCPUCheck","BypassStorageCheck")) {
        & reg add "HKLM\WOA_SYS\Setup\LabConfig" /v $k /t REG_DWORD /d 1 /f | Out-Null
    }
    & reg add "HKLM\WOA_SW\Microsoft\Windows\CurrentVersion\OOBE" /v BypassNRO /t REG_DWORD /d 1 /f | Out-Null
    & reg add "HKLM\WOA_SYS\ControlSet001\Control\Power" /v HibernateEnabled /t REG_DWORD /d 0 /f | Out-Null
    & reg add "HKLM\WOA_SYS\ControlSet001\Control\Session Manager\Power" /v HiberbootEnabled /t REG_DWORD /d 0 /f | Out-Null
    & reg add "HKLM\WOA_SYS\ControlSet001\Control\Session Manager\Memory Management" /v PagingFiles /t REG_MULTI_SZ /d "" /f | Out-Null
    & reg add "HKLM\WOA_SYS\ControlSet001\Control\Session Manager\Memory Management\PrefetchParameters" /v EnablePrefetcher /t REG_DWORD /d 0 /f | Out-Null
    & reg add "HKLM\WOA_SYS\ControlSet001\Control\Session Manager\Memory Management\PrefetchParameters" /v EnableSuperfetch /t REG_DWORD /d 0 /f | Out-Null
    & reg add "HKLM\WOA_SW\Policies\Microsoft\Windows\DataCollection" /v AllowTelemetry /t REG_DWORD /d 0 /f | Out-Null
    & reg add "HKLM\WOA_SW\Policies\Microsoft\Dsh" /v AllowNewsAndInterests /t REG_DWORD /d 0 /f | Out-Null
    & reg add "HKLM\WOA_SW\Policies\Microsoft\Windows\WindowsCopilot" /v TurnOffWindowsCopilot /t REG_DWORD /d 1 /f | Out-Null
    & reg add "HKLM\WOA_SW\Policies\Microsoft\Windows\CloudContent" /v DisableWindowsConsumerFeatures /t REG_DWORD /d 1 /f | Out-Null
    & reg add "HKLM\WOA_SW\Microsoft\Windows\CurrentVersion\ReserveManager" /v ShippedWithReserves /t REG_DWORD /d 0 /f | Out-Null
    & reg add "HKLM\WOA_SW\Policies\Microsoft\Windows\WindowsUpdate\AU" /v NoAutoUpdate /t REG_DWORD /d 1 /f | Out-Null
    & reg add "HKLM\WOA_SW\Policies\Microsoft\Windows Defender" /v DisableAntiSpyware /t REG_DWORD /d 1 /f | Out-Null
    & reg add "HKLM\WOA_SW\Policies\Microsoft\Windows Defender\Real-Time Protection" /v DisableRealtimeMonitoring /t REG_DWORD /d 1 /f | Out-Null

    $disableServices = @(
        "WinDefend","WdNisSvc","WdNisDrv","WdBoot","WdFilter","Sense","SecurityHealthService","wscsvc","SgrmBroker",
        "wuauserv","UsoSvc","WaaSMedicSvc","DoSvc","BITS","TrustedInstaller",
        "SysMain","WSearch","DiagTrack","dmwappushservice","MapsBroker",
        "Spooler","Fax","WerSvc","PcaSvc","DPS","WdiServiceHost","WdiSystemHost",
        "TabletInputService","WbioSrvc","icssvc","PhoneSvc","RetailDemo",
        "XblAuthManager","XblGameSave","XboxGipSvc","XboxNetApiSvc",
        "RemoteRegistry","SessionEnv","TermService","UmRdpService"
    )
    foreach ($svc in $disableServices) {
        & reg add "HKLM\WOA_SYS\ControlSet001\Services\$svc" /v Start /t REG_DWORD /d 4 /f 2>$null | Out-Null
    }
    & reg delete "HKLM\WOA_DEF\Software\Microsoft\Windows\CurrentVersion\Run" /v OneDriveSetup /f 2>$null | Out-Null
    & reg add "HKLM\WOA_DEF\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize" /v EnableTransparency /t REG_DWORD /d 0 /f | Out-Null
    & reg add "HKLM\WOA_DEF\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects" /v VisualFXSetting /t REG_DWORD /d 2 /f | Out-Null
} finally {
    [GC]::Collect()
    Start-Sleep -Seconds 2
    & reg unload HKLM\WOA_DEF | Out-Null
    & reg unload HKLM\WOA_SW  | Out-Null
    & reg unload HKLM\WOA_SYS | Out-Null
}

$unpackedBytes = (Get-ChildItem $mountDir -Recurse -Force -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
Write-Host "  Unpacked OS size: $([math]::Round($unpackedBytes/1GB, 2)) GB" -ForegroundColor Green

# 6. Unmount & multi-threaded solid ESD export via wimlib-imagex
Write-Host "[6/6] Committing & multi-threaded solid compression ($($sw.Elapsed.ToString('mm\:ss')))..." -ForegroundColor Cyan
& dism /Unmount-Wim /MountDir:"$mountDir" /Commit
if ($LASTEXITCODE -ne 0) { throw "Unmount-Wim failed ($LASTEXITCODE)" }

if (Test-Path $outPath) { Remove-Item -Force $outPath }
if ($WimlibExe -and (Test-Path $WimlibExe)) {
    Write-Host "  Using multi-threaded wimlib-imagex (LZMS solid, 4 threads)..." -ForegroundColor Cyan
    & "$WimlibExe" export "$workingWim" 1 "$outPath" --solid --threads=4
} else {
    & dism /Export-Image /SourceImageFile:"$workingWim" /SourceIndex:1 /DestinationImageFile:"$outPath" /Compress:recovery
}
if ($LASTEXITCODE -ne 0) { throw "Final export failed ($LASTEXITCODE)" }
Remove-Item -Force $workingWim -ErrorAction SilentlyContinue

$sizeGB = [math]::Round((Get-Item $outPath).Length / 1GB, 2)
Write-Host "`nDONE in $($sw.Elapsed.ToString('mm\:ss')): $outPath ($sizeGB GB)" -ForegroundColor Green

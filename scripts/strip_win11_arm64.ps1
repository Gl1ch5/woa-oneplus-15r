<#
.SYNOPSIS
    Aggressive offline Windows 11 ARM64 stripper for OnePlus 15R (macan / SM8845).
.DESCRIPTION
    Strips UWP bloat, Edge, OneDrive, WinRE, printer drivers, optional features,
    capabilities, Defender, Windows Update, telemetry, indexing, and RAM-heavy services
    while keeping pnputil, Device Manager, USB, Display, Explorer, CMD/PowerShell intact.
    Exports a highly compressed ESD (<2 GB target) and optionally deploys to USB/UFS.
#>

param(
    [string]$IsoPath,
    [string]$WimPath,
    [string]$WorkDir = "C:\woa_work",
    [int]$ImageIndex = 0,
    [string]$EditionMatch = "Pro",
    [string]$OutputFile = "Win11_ARM64_macan_nano.esd",
    [string]$ApplyToDrive = "",
    [string]$EfiDrive = "",
    [switch]$KeepDefender
)

$ErrorActionPreference = "Stop"

New-Item -ItemType Directory -Force -Path $WorkDir | Out-Null
$mountDir = Join-Path $WorkDir "mount"
New-Item -ItemType Directory -Force -Path $mountDir | Out-Null
$outPath = Join-Path $WorkDir $OutputFile
$mountedIso = $null

function Remove-ProtectedPath {
    param([string]$Target)
    if (Test-Path $Target) {
        & takeown /F "$Target" /R /A /D Y 2>$null | Out-Null
        & icacls "$Target" /grant "*S-1-5-32-544:(F)" /T /C /Q 2>$null | Out-Null
        Remove-Item -Path $Target -Recurse -Force -ErrorAction SilentlyContinue
    }
}

try {
    # 1. Resolve source WIM/ESD
    if ($IsoPath) {
        if (-not (Test-Path $IsoPath)) { throw "ISO not found: $IsoPath" }
        Write-Host "[1/7] Mounting ISO: $IsoPath" -ForegroundColor Cyan
        $mountedIso = Mount-DiskImage -ImagePath $IsoPath -PassThru
        $isoDrive = ($mountedIso | Get-Volume).DriveLetter + ":\"
        foreach ($cand in @("sources\install.wim", "sources\install.esd")) {
            $p = Join-Path $isoDrive $cand
            if (Test-Path $p) { $WimPath = $p; break }
        }
        if (-not $WimPath) { throw "Could not find sources\install.wim or install.esd in ISO." }
    } elseif (-not $WimPath -or -not (Test-Path $WimPath)) {
        throw "Specify -IsoPath or -WimPath."
    }

    # Auto-detect edition index via structured Get-WindowsImage (Pro is typically index 6 in MCT ESDs)
    if ($ImageIndex -le 0) {
        $imgs = Get-WindowsImage -ImagePath "$WimPath"
        $imgs | Format-Table ImageIndex, ImageName, ImageSize | Out-Host
        $target = $imgs | Where-Object { $_.ImageName -eq "Windows 11 $EditionMatch" } | Select-Object -First 1
        if (-not $target) {
            $target = $imgs | Where-Object { $_.ImageName -like "Windows 11*$EditionMatch*" -and $_.ImageName -cnotmatch "Education|Workstation| N$" } | Select-Object -First 1
        }
        if (-not $target) {
            $target = $imgs | Where-Object { $_.ImageName -like "Windows 11*" } | Select-Object -First 1
        }
        if (-not $target) { throw "Could not locate a Windows 11 OS index in $WimPath" }
        $ImageIndex = [int]$target.ImageIndex
        Write-Host "Selected index $ImageIndex ($($target.ImageName))" -ForegroundColor Green
    }

    Write-Host "[1/7] Exporting index $ImageIndex from $WimPath ..." -ForegroundColor Cyan
    $workingWim = Join-Path $WorkDir "install_work.wim"
    if (Test-Path $workingWim) { Remove-Item -Force $workingWim }
    & dism /Export-Image /SourceImageFile:"$WimPath" /SourceIndex:$ImageIndex /DestinationImageFile:"$workingWim" /Compress:fast
    if ($LASTEXITCODE -ne 0) { throw "DISM Export-Image failed ($LASTEXITCODE)" }

    Write-Host "[2/7] Mounting WIM to $mountDir ..." -ForegroundColor Cyan
    & dism /Mount-Wim /WimFile:"$workingWim" /Index:1 /MountDir:"$mountDir"
    if ($LASTEXITCODE -ne 0) { throw "DISM Mount-Wim failed ($LASTEXITCODE)" }

    # 3. Strip ALL non-essential provisioned Appx packages
    Write-Host "[3/7] Removing provisioned Appx / UWP bloat..." -ForegroundColor Cyan
    $keepAppx = @(
        "Microsoft.VCLibs",
        "Microsoft.UI.Xaml",
        "Microsoft.NET.Native",
        "Microsoft.WindowsAppRuntime",
        "Microsoft.WindowsTerminal",
        "Microsoft.WindowsNotepad"
    )
    foreach ($pkg in (Get-AppxProvisionedPackage -Path $mountDir)) {
        $shouldKeep = $false
        foreach ($k in $keepAppx) {
            if ($pkg.PackageName -like "*$k*") { $shouldKeep = $true; break }
        }
        if (-not $shouldKeep) {
            Write-Host "  - $($pkg.PackageName)"
            try {
                Remove-AppxProvisionedPackage -Path $mountDir -PackageName $pkg.PackageName -ErrorAction Stop | Out-Null
            } catch {
                Write-Host "    (skipped protected package)" -ForegroundColor DarkYellow
            }
        }
    }

    # 4. Disable heavy optional features & capabilities
    Write-Host "[4/7] Removing optional features & capabilities..." -ForegroundColor Cyan
    $disableFeatures = @(
        "Printing-PrintToPDFServices-Features",
        "Printing-XPSServices-Features",
        "Printing-Foundation-Features",
        "FaxServicesClientPackage",
        "WorkFolders-Client",
        "MediaPlayback",
        "WindowsMediaPlayer",
        "Microsoft-Windows-Subsystem-Linux",
        "VirtualMachinePlatform",
        "HypervisorPlatform",
        "Microsoft-Hyper-V-All",
        "Recall",
        "SearchEngine-Client-Package",
        "SMB1Protocol",
        "Xps-Foundation-Xps-Viewer",
        "WCF-Services45",
        "MSRDC-Infrastructure",
        "TelnetClient",
        "TFTP"
    )
    foreach ($feat in $disableFeatures) {
        & dism /Image:"$mountDir" /Disable-Feature /FeatureName:"$feat" /Remove /NoRestart 2>$null | Out-Null
    }

    $removeCaps = @(
        "App.StepsRecorder*",
        "App.Support.QuickAssist*",
        "Browser.InternetExplorer*",
        "Hello.Face*",
        "Language.Handwriting*",
        "Language.OCR*",
        "Language.Speech*",
        "Language.TextToSpeech*",
        "MathRecognizer*",
        "Media.WindowsMediaPlayer*",
        "Microsoft.Wallpapers.Extended*",
        "Microsoft.Windows.WordPad*",
        "OneCoreUAP.OneSync*",
        "Print.Fax.Scan*",
        "Print.Management.Console*",
        "Windows.Client.ShellComponents*"
    )
    try {
        $caps = Get-WindowsCapability -Path $mountDir | Where-Object { $_.State -eq "Installed" }
        foreach ($cap in $caps) {
            foreach ($pat in $removeCaps) {
                if ($cap.Name -like $pat) {
                    Write-Host "  - Cap: $($cap.Name)"
                    try {
                        Remove-WindowsCapability -Path $mountDir -Name $cap.Name -ErrorAction Stop | Out-Null
                    } catch {
                        Write-Host "    (skipped protected capability)" -ForegroundColor DarkYellow
                    }
                    break
                }
            }
        }
    } catch {
        Write-Host "  Warning: Get-WindowsCapability skipped: $_" -ForegroundColor Yellow
    }

    # 5. Remove bulky dead-weight directories (WinRE, Edge, OneDrive, Speech, IME, 4K wallpapers, Printer drivers)
    Write-Host "[5/7] Deleting WinRE, Edge, OneDrive, Speech, IME, printer drivers..." -ForegroundColor Cyan
    $deadPaths = @(
        "Windows\System32\Recovery\Winre.wim",
        "Windows\System32\OneDriveSetup.exe",
        "Windows\SysWOW64\OneDriveSetup.exe",
        "Program Files (x86)\Microsoft\Edge",
        "Program Files (x86)\Microsoft\EdgeCore",
        "Program Files (x86)\Microsoft\EdgeUpdate",
        "Program Files (x86)\Microsoft\EdgeWebView",
        "Windows\Speech",
        "Windows\Speech_OneCore",
        "Windows\IME",
        "Windows\Help",
        "Windows\Web\4K",
        "Windows\Web\TouchKeyboard",
        "Windows\System32\InputMethod",
        "Windows\WinSxS\Backup",
        "Windows\WinSxS\Temp",
        "Windows\System32\migwiz",
        "Windows\SoftwareDistribution",
        "ProgramData\Microsoft\Windows Defender\Definition Updates",
        "ProgramData\Microsoft\Windows Defender\Platform"
    )
    foreach ($rel in $deadPaths) {
        Remove-ProtectedPath (Join-Path $mountDir $rel)
    }

    # Strip huge printer drivers from DriverStore (safe; keeps all USB/HID/Display/Storage/ACPI drivers)
    $repo = Join-Path $mountDir "Windows\System32\DriverStore\FileRepository"
    if (Test-Path $repo) {
        Get-ChildItem $repo -Directory | Where-Object { $_.Name -like "prn*" -or $_.Name -like "mdm*" -or $_.Name -like "scn*" } | ForEach-Object {
            Remove-ProtectedPath $_.FullName
        }
    }

    # 6. Offline Registry tweaks: kill Defender, Windows Update, Telemetry, RAM/IO hogs, OOBE bypass
    Write-Host "[6/7] Patching offline registry (minimal RAM, no Defender/Update/Telemetry)..." -ForegroundColor Cyan
    & reg load HKLM\WOA_SYS (Join-Path $mountDir "Windows\System32\config\SYSTEM") | Out-Null
    & reg load HKLM\WOA_SW  (Join-Path $mountDir "Windows\System32\config\SOFTWARE") | Out-Null
    & reg load HKLM\WOA_DEF (Join-Path $mountDir "Users\Default\NTUSER.DAT") | Out-Null

    try {
        # Bypass hardware checks & OOBE online account
        foreach ($k in @("BypassTPMCheck","BypassSecureBootCheck","BypassRAMCheck","BypassCPUCheck","BypassStorageCheck")) {
            & reg add "HKLM\WOA_SYS\Setup\LabConfig" /v $k /t REG_DWORD /d 1 /f | Out-Null
        }
        & reg add "HKLM\WOA_SW\Microsoft\Windows\CurrentVersion\OOBE" /v BypassNRO /t REG_DWORD /d 1 /f | Out-Null

        # Disable Hibernation, Fast Startup, Pagefile
        & reg add "HKLM\WOA_SYS\ControlSet001\Control\Power" /v HibernateEnabled /t REG_DWORD /d 0 /f | Out-Null
        & reg add "HKLM\WOA_SYS\ControlSet001\Control\Session Manager\Power" /v HiberbootEnabled /t REG_DWORD /d 0 /f | Out-Null
        & reg add "HKLM\WOA_SYS\ControlSet001\Control\Session Manager\Memory Management" /v PagingFiles /t REG_MULTI_SZ /d "" /f | Out-Null
        & reg add "HKLM\WOA_SYS\ControlSet001\Control\Session Manager\Memory Management\PrefetchParameters" /v EnablePrefetcher /t REG_DWORD /d 0 /f | Out-Null
        & reg add "HKLM\WOA_SYS\ControlSet001\Control\Session Manager\Memory Management\PrefetchParameters" /v EnableSuperfetch /t REG_DWORD /d 0 /f | Out-Null

        # Disable Telemetry, Widgets, Copilot, CloudContent, Spotlight, Reserved Storage
        & reg add "HKLM\WOA_SW\Policies\Microsoft\Windows\DataCollection" /v AllowTelemetry /t REG_DWORD /d 0 /f | Out-Null
        & reg add "HKLM\WOA_SW\Policies\Microsoft\Dsh" /v AllowNewsAndInterests /t REG_DWORD /d 0 /f | Out-Null
        & reg add "HKLM\WOA_SW\Policies\Microsoft\Windows\WindowsCopilot" /v TurnOffWindowsCopilot /t REG_DWORD /d 1 /f | Out-Null
        & reg add "HKLM\WOA_SW\Policies\Microsoft\Windows\CloudContent" /v DisableWindowsConsumerFeatures /t REG_DWORD /d 1 /f | Out-Null
        & reg add "HKLM\WOA_SW\Policies\Microsoft\Windows\CloudContent" /v DisableSoftLanding /t REG_DWORD /d 1 /f | Out-Null
        & reg add "HKLM\WOA_SW\Microsoft\Windows\CurrentVersion\ReserveManager" /v ShippedWithReserves /t REG_DWORD /d 0 /f | Out-Null

        # Disable Windows Update completely
        & reg add "HKLM\WOA_SW\Policies\Microsoft\Windows\WindowsUpdate\AU" /v NoAutoUpdate /t REG_DWORD /d 1 /f | Out-Null
        & reg add "HKLM\WOA_SW\Policies\Microsoft\Windows\WindowsUpdate" /v DoNotConnectToWindowsUpdateInternetLocations /t REG_DWORD /d 1 /f | Out-Null

        # Disable Defender & Security Center
        if (-not $KeepDefender) {
            & reg add "HKLM\WOA_SW\Policies\Microsoft\Windows Defender" /v DisableAntiSpyware /t REG_DWORD /d 1 /f | Out-Null
            & reg add "HKLM\WOA_SW\Policies\Microsoft\Windows Defender\Real-Time Protection" /v DisableRealtimeMonitoring /t REG_DWORD /d 1 /f | Out-Null
            & reg add "HKLM\WOA_SW\Policies\Microsoft\Windows Defender\Real-Time Protection" /v DisableBehaviorMonitoring /t REG_DWORD /d 1 /f | Out-Null
            & reg add "HKLM\WOA_SW\Policies\Microsoft\Windows Defender\Real-Time Protection" /v DisableOnAccessProtection /t REG_DWORD /d 1 /f | Out-Null
            foreach ($dsvc in @("WinDefend","WdNisSvc","WdNisDrv","WdBoot","WdFilter","Sense","SecurityHealthService","wscsvc","SgrmBroker","webthreatdefsvc","webthreatdefusersvc")) {
                & reg add "HKLM\WOA_SYS\ControlSet001\Services\$dsvc" /v Start /t REG_DWORD /d 4 /f 2>$null | Out-Null
            }
        }

        # Disable heavy background / RAM-eating services
        $disableServices = @(
            "wuauserv","UsoSvc","WaaSMedicSvc","DoSvc","BITS",
            "SysMain","WSearch","DiagTrack","dmwappushservice","MapsBroker",
            "Spooler","Fax","WerSvc","PcaSvc","DPS","WdiServiceHost","WdiSystemHost",
            "TabletInputService","WbioSrvc","icssvc","PhoneSvc","RetailDemo",
            "XblAuthManager","XblGameSave","XboxGipSvc","XboxNetApiSvc",
            "RemoteRegistry","SessionEnv","TermService","UmRdpService"
        )
        foreach ($svc in $disableServices) {
            & reg add "HKLM\WOA_SYS\ControlSet001\Services\$svc" /v Start /t REG_DWORD /d 4 /f 2>$null | Out-Null
        }

        # Clean OneDrive run key & disable transparency/animations for snappier BasicDisplay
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

    # Cleanup WinSxS while preserving servicing/pnputil
    Write-Host "  Running DISM /StartComponentCleanup /ResetBase..." -ForegroundColor Cyan
    try { & dism /Image:"$mountDir" /Cleanup-Image /StartComponentCleanup /ResetBase 2>&1 | Out-Host } catch { Write-Host "  Warning: StartComponentCleanup skipped: $_" -ForegroundColor Yellow }

    # 7. Commit & export with maximum LZX recovery compression
    Write-Host "[7/7] Committing & exporting solid LZX ESD..." -ForegroundColor Cyan
    & dism /Unmount-Wim /MountDir:"$mountDir" /Commit
    if ($LASTEXITCODE -ne 0) { throw "DISM Unmount-Wim failed ($LASTEXITCODE)" }

    if (Test-Path $outPath) { Remove-Item -Force $outPath }
    & dism /Export-Image /SourceImageFile:"$workingWim" /SourceIndex:1 /DestinationImageFile:"$outPath" /Compress:recovery
    if ($LASTEXITCODE -ne 0) { throw "Final DISM Export-Image failed ($LASTEXITCODE)" }
    Remove-Item -Force $workingWim -ErrorAction SilentlyContinue

    $sizeBytes = (Get-Item $outPath).Length
    $sizeGB = [math]::Round($sizeBytes / 1GB, 2)
    Write-Host "`nDone: $outPath ($sizeGB GB / $sizeBytes bytes)" -ForegroundColor Green

    if ($ApplyToDrive -and $EfiDrive) {
        $winRoot = ($ApplyToDrive.TrimEnd(':', '\')) + ":\"
        $efiRoot = ($EfiDrive.TrimEnd(':', '\')) + ":\"
        & dism /Apply-Image /ImageFile:"$outPath" /Index:1 /ApplyDir:"$winRoot" /Compact
        & bcdboot "${winRoot}Windows" /s $efiRoot.TrimEnd('\') /f UEFI
        $bcd = Join-Path $efiRoot "EFI\Microsoft\Boot\BCD"
        & bcdedit /store "$bcd" /set "{default}" testsigning on | Out-Null
        & bcdedit /store "$bcd" /set "{default}" nointegritychecks on | Out-Null
        & bcdedit /store "$bcd" /set "{default}" sos on | Out-Null
        & bcdedit /store "$bcd" /set "{default}" bootstatuspolicy ignoreallfailures | Out-Null
    }
} finally {
    if ($mountedIso) {
        Dismount-DiskImage -ImagePath $IsoPath | Out-Null
    }
}

param(
    [string]$IsoPath,
    [string]$WimPath,
    [string]$WorkDir = "C:\woa_work",
    [int]$ImageIndex = 1,
    [string]$OutputWim = "install_macan_lite.wim",
    [string]$ApplyToDrive = "",
    [string]$EfiDrive = "",
    [switch]$KeepDefender,
    [switch]$UseRecoveryCompression
)

$ErrorActionPreference = "Stop"

New-Item -ItemType Directory -Force -Path $WorkDir | Out-Null
$mountDir = Join-Path $WorkDir "mount"
New-Item -ItemType Directory -Force -Path $mountDir | Out-Null
$outWimPath = Join-Path $WorkDir $OutputWim
$mountedIso = $null

try {
    if ($IsoPath) {
        if (-not (Test-Path $IsoPath)) { throw "ISO not found: $IsoPath" }
        Write-Host "[1/6] Mounting ISO: $IsoPath" -ForegroundColor Cyan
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

    Write-Host "[1/6] Source image: $WimPath (index $ImageIndex)" -ForegroundColor Cyan
    $workingWim = Join-Path $WorkDir "install_work.wim"
    if (Test-Path $workingWim) { Remove-Item -Force $workingWim }
    & dism /Export-Image /SourceImageFile:"$WimPath" /SourceIndex:$ImageIndex /DestinationImageFile:"$workingWim" /Compress:fast
    if ($LASTEXITCODE -ne 0) { throw "DISM Export-Image failed ($LASTEXITCODE)" }

    Write-Host "[2/6] Mounting WIM to $mountDir" -ForegroundColor Cyan
    & dism /Mount-Wim /WimFile:"$workingWim" /Index:1 /MountDir:"$mountDir"
    if ($LASTEXITCODE -ne 0) { throw "DISM Mount-Wim failed ($LASTEXITCODE)" }

    Write-Host "[3/6] Removing provisioned Appx/UWP bloat..." -ForegroundColor Cyan
    $removeAppx = @(
        "Clipchamp","Microsoft.Bing","Microsoft.GamingApp","Microsoft.GetHelp",
        "Microsoft.Getstarted","Microsoft.MicrosoftOfficeHub","Microsoft.MicrosoftSolitaireCollection",
        "Microsoft.MicrosoftStickyNotes","Microsoft.OutlookForWindows","Microsoft.Paint",
        "Microsoft.People","Microsoft.PowerAutomateDesktop","Microsoft.ScreenSketch",
        "Microsoft.Todos","Microsoft.WindowsAlarms","Microsoft.WindowsCamera",
        "microsoft.windowscommunicationsapps","Microsoft.WindowsFeedbackHub",
        "Microsoft.WindowsMaps","Microsoft.WindowsSoundRecorder","Microsoft.Xbox",
        "Microsoft.YourPhone","Microsoft.ZuneMusic","Microsoft.ZuneVideo",
        "MicrosoftCorporationII.QuickAssist","MicrosoftTeams","MSTeams",
        "Microsoft.Copilot","Microsoft.549981C3F5F10","MicrosoftWindows.Client.WebExperience"
    )
    foreach ($pkg in (Get-AppxProvisionedPackage -Path $mountDir)) {
        foreach ($pat in $removeAppx) {
            if ($pkg.PackageName -like "*$pat*") {
                Write-Host "  - $($pkg.PackageName)"
                Remove-AppxProvisionedPackage -Path $mountDir -PackageName $pkg.PackageName | Out-Null
                break
            }
        }
    }

    Write-Host "[4/6] Disabling unnecessary optional features (preserving WinSxS/pnputil)..." -ForegroundColor Cyan
    $disableFeatures = @(
        "Printing-PrintToPDFServices-Features","Printing-XPSServices-Features",
        "Printing-Foundation-Features","FaxServicesClientPackage","WorkFolders-Client",
        "MediaPlayback","WindowsMediaPlayer","Microsoft-Windows-Subsystem-Linux",
        "VirtualMachinePlatform","HypervisorPlatform","Microsoft-Hyper-V-All",
        "Recall","SearchEngine-Client-Package","SMB1Protocol","Xps-Foundation-Xps-Viewer","WCF-Services45"
    )
    foreach ($feat in $disableFeatures) {
        & dism /Image:"$mountDir" /Disable-Feature /FeatureName:"$feat" /Remove /NoRestart 2>$null | Out-Null
    }

    Write-Host "  Removing Edge & OneDrive installers..." -ForegroundColor Cyan
    foreach ($rel in @(
        "Windows\System32\OneDriveSetup.exe","Windows\SysWOW64\OneDriveSetup.exe",
        "Program Files (x86)\Microsoft\Edge","Program Files (x86)\Microsoft\EdgeCore",
        "Program Files (x86)\Microsoft\EdgeUpdate","Program Files (x86)\Microsoft\EdgeWebView"
    )) {
        $full = Join-Path $mountDir $rel
        if (Test-Path $full) {
            & takeown /F "$full" /R /A /D Y 2>$null | Out-Null
            & icacls "$full" /grant "*S-1-5-32-544:(F)" /T /C /Q 2>$null | Out-Null
            Remove-Item -Path $full -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    Write-Host "[5/6] Patching offline registry for OnePlus 15R (macan) bring-up..." -ForegroundColor Cyan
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
        & reg add "HKLM\WOA_SW\Policies\Microsoft\Windows\DataCollection" /v AllowTelemetry /t REG_DWORD /d 0 /f | Out-Null
        & reg add "HKLM\WOA_SW\Policies\Microsoft\Dsh" /v AllowNewsAndInterests /t REG_DWORD /d 0 /f | Out-Null
        & reg add "HKLM\WOA_SW\Policies\Microsoft\Windows\WindowsCopilot" /v TurnOffWindowsCopilot /t REG_DWORD /d 1 /f | Out-Null
        & reg add "HKLM\WOA_SW\Policies\Microsoft\Windows\WindowsUpdate\AU" /v NoAutoUpdate /t REG_DWORD /d 1 /f | Out-Null
        if (-not $KeepDefender) {
            & reg add "HKLM\WOA_SW\Policies\Microsoft\Windows Defender" /v DisableAntiSpyware /t REG_DWORD /d 1 /f | Out-Null
            & reg add "HKLM\WOA_SYS\ControlSet001\Services\WinDefend" /v Start /t REG_DWORD /d 4 /f | Out-Null
            & reg add "HKLM\WOA_SYS\ControlSet001\Services\WdNisSvc" /v Start /t REG_DWORD /d 4 /f | Out-Null
        }
        foreach ($svc in @("SysMain","DiagTrack","dmwappushservice","MapsBroker","WSearch")) {
            & reg add "HKLM\WOA_SYS\ControlSet001\Services\$svc" /v Start /t REG_DWORD /d 4 /f | Out-Null
        }
        & reg delete "HKLM\WOA_DEF\Software\Microsoft\Windows\CurrentVersion\Run" /v OneDriveSetup /f 2>$null | Out-Null
    } finally {
        [GC]::Collect()
        Start-Sleep -Seconds 1
        & reg unload HKLM\WOA_DEF | Out-Null
        & reg unload HKLM\WOA_SW  | Out-Null
        & reg unload HKLM\WOA_SYS | Out-Null
    }

    Write-Host "  Cleaning WinSxS (/StartComponentCleanup /ResetBase)..." -ForegroundColor Cyan
    & dism /Image:"$mountDir" /Cleanup-Image /StartComponentCleanup /ResetBase | Out-Null

    Write-Host "[6/6] Committing & compressing output WIM..." -ForegroundColor Cyan
    & dism /Unmount-Wim /MountDir:"$mountDir" /Commit
    if ($LASTEXITCODE -ne 0) { throw "DISM Unmount-Wim failed ($LASTEXITCODE)" }

    $comp = if ($UseRecoveryCompression) { "recovery" } else { "maximum" }
    if (Test-Path $outWimPath) { Remove-Item -Force $outWimPath }
    & dism /Export-Image /SourceImageFile:"$workingWim" /SourceIndex:1 /DestinationImageFile:"$outWimPath" /Compress:$comp
    if ($LASTEXITCODE -ne 0) { throw "Final DISM Export-Image failed ($LASTEXITCODE)" }
    Remove-Item -Force $workingWim -ErrorAction SilentlyContinue

    $sizeGB = [math]::Round((Get-Item $outWimPath).Length / 1GB, 2)
    Write-Host "`nDone: $outWimPath ($sizeGB GB)" -ForegroundColor Green

    if ($ApplyToDrive -and $EfiDrive) {
        $winRoot = ($ApplyToDrive.TrimEnd(':', '\')) + ":\"
        $efiRoot = ($EfiDrive.TrimEnd(':', '\')) + ":\"
        Write-Host "`nApplying image to $winRoot and bootloader to $efiRoot ..." -ForegroundColor Cyan
        & dism /Apply-Image /ImageFile:"$outWimPath" /Index:1 /ApplyDir:"$winRoot" /Compact
        if ($LASTEXITCODE -ne 0) { throw "DISM Apply-Image failed ($LASTEXITCODE)" }
        & bcdboot "${winRoot}Windows" /s $efiRoot.TrimEnd('\') /f UEFI
        if ($LASTEXITCODE -ne 0) { throw "bcdboot failed ($LASTEXITCODE)" }
        $bcd = Join-Path $efiRoot "EFI\Microsoft\Boot\BCD"
        & bcdedit /store "$bcd" /set "{default}" testsigning on | Out-Null
        & bcdedit /store "$bcd" /set "{default}" nointegritychecks on | Out-Null
        & bcdedit /store "$bcd" /set "{default}" sos on | Out-Null
        & bcdedit /store "$bcd" /set "{default}" bootstatuspolicy ignoreallfailures | Out-Null
        Write-Host "BCD configured (testsigning + nointegritychecks + sos ON)." -ForegroundColor Green
    }
} finally {
    if ($mountedIso) {
        Dismount-DiskImage -ImagePath $IsoPath | Out-Null
    }
}

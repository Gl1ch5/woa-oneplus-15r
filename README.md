# Windows 11 ARM (WoA) UEFI & ACPI for OnePlus 15R (`macan` / SM8845)

Experimental bare-metal **Windows 11 ARM64** bring-up for **OnePlus 15R** (`CPH2767` / `CPH2769`, Snapdragon 8 Gen 5 / SM8845 / `Molokai`), built as a clean overlay on top of [Project-Silicium/Mu-Silicium](https://github.com/Project-Silicium/Mu-Silicium).

## Hardware Target
- **Device:** OnePlus 15R (`macan`, `CPH2767` / `CPH2769`)
- **SoC:** Qualcomm Snapdragon 8 Gen 5 (`SM8845` / `Molokai`, 6× Performance + 2× Prime Oryon cores)
- **Display:** `1272×2800` (`AA607_P_7_A0020`, SimpleFB UEFI GOP)
- **Touchscreen:** `synaptics-s3910` (Tianma, QUP SPI/I2C — Phase 2)

## Current Status
| Component | Status | Notes |
| :--- | :---: | :--- |
| Base UEFI (Display, UFS, Side Buttons, USB MSD) | ✅ | Upstream `Mu-Silicium` (`macanPkg`) |
| Reserved Memory Map (`CPH2767_17.0.1.200`) | ✅ | Patched `TZApps_Reserved`, `TrustUI_VM`, `NCC_SAM` |
| Minimal ACPI (`FACP`, `APIC`, `GTDT`, `DSDT`, `SSDT`) | 🧪 WIP | Compiled & verified with `iasl`; ready for `fastboot boot` bring-up |
| Windows 11 ARM Desktop (Build 26100, Test Mode) | 🧪 WIP | Testing via USB-C OTG Windows To Go (`USB0` xHCI) / UFS |
| Touchscreen (`synaptics-s3910`) | ❌ Planned | Requires QUP SPI/I2C + Synaptics TCM HID KMDF driver |
| Adreno 8-series 3D / Wi-Fi / Audio | ❌ Planned | Basic Display Driver (UEFI GOP) initially |

## Automated Cloud Builds (GitHub Actions)
Every push to `main` (or manual trigger in **Actions → Build OnePlus 15R (macan) Win11 UEFI**) clones `Project-Silicium/Mu-Silicium`, applies `overlay/`, compiles `Mu-macan.img`, and publishes it as a build artifact (or GitHub Release on `v*` tags).

## Quick Test (Non-Destructive)
With an unlocked bootloader:
```bash
fastboot boot Mu-macan.img
```
This boots the UEFI image from RAM once without modifying stock Android `boot`.

## Credits
- [Project-Silicium/Mu-Silicium](https://github.com/Project-Silicium/Mu-Silicium) & [Device-Binaries](https://github.com/Project-Silicium/Device-Binaries) (Robotix, Nikka)
- Microsoft Project Mu / EDK2

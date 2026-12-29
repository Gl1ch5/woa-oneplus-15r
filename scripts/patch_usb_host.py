#!/usr/bin/env python3
"""Inject conditional UsbHostModeDxe entry before UsbConfigDxe in macanPkg APRIORI.inc and DXE.inc."""
import sys
from pathlib import Path

macan_inc = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("Mu-Silicium/Platforms/OnePlus/macanPkg/Include")
target = "  INF Binaries/macan/QcomPkg/Drivers/UsbConfigDxe/UsbConfigDxe.inf"
snippet = (
    "!if $(FORCE_USB_HOST_MODE) == 1\n"
    "  INF macanPkg/Drivers/UsbHostModeDxe/UsbHostModeDxe.inf\n"
    "!endif\n"
)

for filename in ("APRIORI.inc", "DXE.inc"):
    path = macan_inc / filename
    text = path.read_text()
    if "UsbHostModeDxe.inf" in text:
        print(f"{path}: already patched")
        continue
    if target not in text:
        raise RuntimeError(f"Could not find UsbConfigDxe.inf in {path}")
    path.write_text(text.replace(target, snippet + target, 1))
    print(f"{path}: injected UsbHostModeDxe hook")

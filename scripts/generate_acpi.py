#!/usr/bin/env python3
"""
Generate minimal Windows 11 ARM ACPI tables for OnePlus 15R (macan / SM8845).
All hardware addresses & interrupts verified from live CPH2767 (Android 17) FDT & macan.dts.
"""
import os
import struct
import subprocess
import sys

OUT_DIR = sys.argv[1] if len(sys.argv) > 1 else "overlay/Platforms/OnePlus/macanPkg/AcpiTables"
os.makedirs(OUT_DIR, exist_ok=True)


def acpi_checksum(data: bytes) -> int:
    return (-sum(data)) & 0xFF


def make_header(sig: bytes, body: bytes, rev: int,
                oem_id=b"QCOM  ", oem_tid=b"MOLOKAI ", oem_rev=0x00008845,
                creator=b"QCOM", creator_rev=1) -> bytes:
    length = 36 + len(body)
    hdr = struct.pack("<4sIBB6s8sI4sI", sig, length, rev, 0, oem_id, oem_tid, oem_rev, creator, creator_rev)
    full = bytearray(hdr + body)
    full[9] = acpi_checksum(full)
    return bytes(full)


# 1. FACP (FADT Rev 6) - HW_REDUCED_ACPI, PSCI SMC, S0ix disabled to avoid PEP idle resets
facp_body = bytearray(276 - 36)
facp_body[45 - 36] = 0x08
struct.pack_into("<I", facp_body, 112 - 36, 0x00100000)
struct.pack_into("<H", facp_body, 129 - 36, 0x0001)
facp_body[131 - 36] = 0x02
with open(f"{OUT_DIR}/FACP.aml", "wb") as f:
    f.write(make_header(b"FACP", bytes(facp_body), rev=6))

# 2. APIC (MADT Rev 5) - 8 Oryon cores (6 Perf + 2 Prime), GICv3 @ 0x17000000, GICR @ 0x17080000 stride 0x40000
madt_body = bytearray(struct.pack("<II", 0, 0))
cpus = [
    (0, 0x00000000, 0), (1, 0x00000100, 0), (2, 0x00000200, 0),
    (3, 0x00000300, 0), (4, 0x00000400, 0), (5, 0x00000500, 0),
    (6, 0x00010000, 1), (7, 0x00010100, 1),
]
for idx, mpidr, eff in cpus:
    madt_body += struct.pack(
        "<BBHIIIIIQQQQIQQBBH",
        0x0B, 0x50, 0, idx, idx, 0x00000001, 0, 23,
        0, 0, 0, 0, 25, 0x17080000 + idx * 0x40000, mpidr, eff, 0, 0
    )
madt_body += struct.pack("<BBHIQIB3s", 0x0C, 24, 0, 0, 0x17000000, 0, 3, b"\x00\x00\x00")
with open(f"{OUT_DIR}/APIC.aml", "wb") as f:
    f.write(make_header(b"APIC", bytes(madt_body), rev=5))

# 3. GTDT (Rev 2) - Arch timers 29/30/27/26 + MemTimer @ 0x17810000 frame0 @ 0x17811000
gt_frame = struct.pack("<B3sQQIIIII", 0, b"\x00\x00\x00", 0x17811000, 0x17812000, 40, 0, 38, 0, 0x00000002)
gt_block = struct.pack("<BHBQII", 0x00, 20 + len(gt_frame), 0, 0x17810000, 1, 20) + gt_frame
gtdt_body = struct.pack(
    "<QIIIIIIIIIQII",
    0xFFFFFFFFFFFFFFFF, 0,
    29, 0x04, 30, 0x04, 27, 0x04, 26, 0x04,
    0xFFFFFFFFFFFFFFFF, 1, 96
) + gt_block
with open(f"{OUT_DIR}/GTDT.aml", "wb") as f:
    f.write(make_header(b"GTDT", gtdt_body, rev=2))

# 4. Compile DSDT.asl & SSDT.asl if iasl is available
for asl in ["DSDT.asl", "SSDT.asl"]:
    src = f"{OUT_DIR}/{asl}"
    if os.path.exists(src):
        subprocess.run(["iasl", "-p", f"{OUT_DIR}/{asl[:-4]}", src], check=True)

print(f"ACPI tables generated cleanly in {OUT_DIR}")

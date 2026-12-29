DefinitionBlock ("DSDT.aml", "DSDT", 2, "QCOM  ", "MOLOKAI ", 0x00008845)
{
    Scope (\_SB)
    {
        // Updated at boot by MolokaiPkg/Library/AcpiTableUpdateLib
        Name (EMUL, 0x00000000)
        Name (STOR, 0x00000001)

        // 8 Oryon CPU cores (6 Performance + 2 Prime), no LPI/idle states to avoid PEP resets
        Device (CPU0) { Name (_HID, "ACPI0007") Name (_UID, 0) Method (_STA, 0, NotSerialized) { Return (0x0F) } }
        Device (CPU1) { Name (_HID, "ACPI0007") Name (_UID, 1) Method (_STA, 0, NotSerialized) { Return (0x0F) } }
        Device (CPU2) { Name (_HID, "ACPI0007") Name (_UID, 2) Method (_STA, 0, NotSerialized) { Return (0x0F) } }
        Device (CPU3) { Name (_HID, "ACPI0007") Name (_UID, 3) Method (_STA, 0, NotSerialized) { Return (0x0F) } }
        Device (CPU4) { Name (_HID, "ACPI0007") Name (_UID, 4) Method (_STA, 0, NotSerialized) { Return (0x0F) } }
        Device (CPU5) { Name (_HID, "ACPI0007") Name (_UID, 5) Method (_STA, 0, NotSerialized) { Return (0x0F) } }
        Device (CPU6) { Name (_HID, "ACPI0007") Name (_UID, 6) Method (_STA, 0, NotSerialized) { Return (0x0F) } }
        Device (CPU7) { Name (_HID, "ACPI0007") Name (_UID, 7) Method (_STA, 0, NotSerialized) { Return (0x0F) } }

        // Primary USB3 DWC3 controller in xHCI Host Mode (Windows inbox usbxhci.sys)
        Device (USB0)
        {
            Name (_HID, "QCOM0497")
            Name (_CID, "PNP0D10")
            Name (_UID, 0)
            Name (_CCA, 1)

            Method (_STA, 0, NotSerialized)
            {
                Return (0x0F)
            }

            Method (_CRS, 0, NotSerialized)
            {
                Name (RBUF, ResourceTemplate ()
                {
                    Memory32Fixed (ReadWrite, 0x0A600000, 0x00100000)
                    Interrupt (ResourceConsumer, Level, ActiveHigh, Shared, , , )
                    {
                        165
                    }
                })
                Return (RBUF)
            }
        }
    }
}

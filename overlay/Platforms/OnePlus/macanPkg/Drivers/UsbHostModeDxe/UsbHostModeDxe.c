#include <Library/DebugLib.h>
#include <Library/UefiRuntimeServicesTableLib.h>

// Qualcomm QCOM_TOKEN_SPACE_GUID (verified inside macan UsbConfigDxe.efi)
STATIC EFI_GUID mQcomTokenSpaceGuid = {
  0x882f8c2b, 0x9646, 0x435f, { 0x8d, 0xe5, 0xf2, 0x08, 0xff, 0x80, 0xc1, 0xbd }
};

EFI_STATUS
EFIAPI
SetUsbHostMode (
  IN EFI_HANDLE        ImageHandle,
  IN EFI_SYSTEM_TABLE *SystemTable
  )
{
  EFI_STATUS Status;
  UINT8      UsbMode = 1; // 1 = Host, 2 = Device, 3 = Dual-Role

  Status = gRT->SetVariable (
                  L"UsbConfigPrimaryPort",
                  &mQcomTokenSpaceGuid,
                  EFI_VARIABLE_BOOTSERVICE_ACCESS | EFI_VARIABLE_RUNTIME_ACCESS,
                  sizeof (UsbMode),
                  &UsbMode
                  );
  if (EFI_ERROR (Status)) {
    DEBUG ((EFI_D_ERROR, "UsbHostModeDxe: Failed to set UsbConfigPrimaryPort=1 (%r)\n", Status));
  } else {
    DEBUG ((EFI_D_WARN, "UsbHostModeDxe: Primary USB-C port forced to Host Mode (1)\n"));
  }

  return EFI_SUCCESS;
}

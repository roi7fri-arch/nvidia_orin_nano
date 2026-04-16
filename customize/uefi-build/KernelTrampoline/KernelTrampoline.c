/** @file
  Minimal kernel trampoline for fast boot on Orin Nano.

  Reads kernel from A_kernel partition and DTB from A_kernel-dtb,
  then boots via AndroidBootImgBoot. No GRUB, no extlinux, no
  rootfs validation, no encryption, no secure boot verification.

  SPDX-FileCopyrightText: Copyright (c) 2024 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
  SPDX-License-Identifier: BSD-2-Clause-Patent
**/

#include <Library/BaseMemoryLib.h>
#include <Library/UefiLib.h>
#include <Library/DebugLib.h>
#include <Library/MemoryAllocationLib.h>
#include <Library/UefiBootServicesTableLib.h>
#include <Library/UefiRuntimeServicesTableLib.h>
#include <Library/HandleParsingLib.h>
#include <Library/DevicePathLib.h>
#include <Library/AndroidBootImgLib.h>
#include <Library/PrintLib.h>

#include <Protocol/LoadedImage.h>
#include <Protocol/PartitionInfo.h>
#include <Protocol/BlockIo.h>
#include <Protocol/DiskIo.h>
#include <Protocol/AndroidBootImg.h>

#include <Guid/Fdt.h>
#include <libfdt.h>

#define KERNEL_PARTITION_NAME     L"kernel"
#define KERNEL_DTB_PARTITION_NAME L"kernel-dtb"

#define BOOT_FW_VARIABLE_NAME  L"BootChainFwCurrent"
#define BOOT_OS_VARIABLE_NAME  L"BootChainOsCurrent"

/**
  Find a GPT partition handle by base name and boot chain (A/B slot).
  Simplified version of L4TLauncher's FindPartitionInfo.
**/
STATIC
EFI_STATUS
FindPartition (
  IN  EFI_HANDLE    DeviceHandle,
  IN  CONST CHAR16  *PartitionBasename,
  IN  UINT32        BootChain,
  OUT EFI_HANDLE    *PartitionHandle
  )
{
  EFI_STATUS                   Status;
  EFI_HANDLE                   *ParentHandles;
  UINTN                        ParentCount;
  UINTN                        ParentIndex;
  EFI_HANDLE                   *ChildHandles;
  UINTN                        ChildCount;
  UINTN                        ChildIndex;
  EFI_PARTITION_INFO_PROTOCOL  *PartitionInfo;
  EFI_HANDLE                   FoundHandle = NULL;
  CHAR16                       *SubString;
  UINTN                        BaseLen;

  BaseLen = StrnLenS (PartitionBasename, 36);

  Status = PARSE_HANDLE_DATABASE_PARENTS (DeviceHandle, &ParentCount, &ParentHandles);
  if (EFI_ERROR (Status)) {
    return Status;
  }

  for (ParentIndex = 0; ParentIndex < ParentCount; ParentIndex++) {
    Status = ParseHandleDatabaseForChildControllers (ParentHandles[ParentIndex], &ChildCount, &ChildHandles);
    if (EFI_ERROR (Status)) {
      continue;
    }

    for (ChildIndex = 0; ChildIndex < ChildCount; ChildIndex++) {
      Status = gBS->HandleProtocol (ChildHandles[ChildIndex], &gEfiPartitionInfoProtocolGuid, (VOID **)&PartitionInfo);
      if (EFI_ERROR (Status)) {
        continue;
      }

      if (PartitionInfo->Type != PARTITION_TYPE_GPT) {
        continue;
      }

      // Check for exact match (no A/B suffix)
      if (StrCmp (PartitionInfo->Info.Gpt.PartitionName, PartitionBasename) == 0) {
        if (FoundHandle == NULL) {
          FoundHandle = ChildHandles[ChildIndex];
        }
        continue;
      }

      // Check for A/B prefix pattern: "X_basename" where X is A+BootChain
      if ((BaseLen + 2) == StrLen (PartitionInfo->Info.Gpt.PartitionName)) {
        SubString = StrStr (PartitionInfo->Info.Gpt.PartitionName, PartitionBasename);
        if (SubString != NULL) {
          // Prefix: "A_kernel" or "B_kernel"
          if ((SubString == (PartitionInfo->Info.Gpt.PartitionName + 2)) &&
              (PartitionInfo->Info.Gpt.PartitionName[1] == L'_'))
          {
            if ((PartitionInfo->Info.Gpt.PartitionName[0] == (L'A' + BootChain)) ||
                (PartitionInfo->Info.Gpt.PartitionName[0] == (L'a' + BootChain)))
            {
              FoundHandle = ChildHandles[ChildIndex];
            }
          }
          // Postfix: "kernel_a" or "kernel_b"
          else if ((SubString == PartitionInfo->Info.Gpt.PartitionName) &&
                   (PartitionInfo->Info.Gpt.PartitionName[BaseLen] == L'_'))
          {
            if ((PartitionInfo->Info.Gpt.PartitionName[BaseLen + 1] == (L'a' + BootChain)) ||
                (PartitionInfo->Info.Gpt.PartitionName[BaseLen + 1] == (L'A' + BootChain)))
            {
              FoundHandle = ChildHandles[ChildIndex];
            }
          }
        }
      }
    }

    FreePool (ChildHandles);
  }

  FreePool (ParentHandles);

  if (FoundHandle == NULL) {
    return EFI_NOT_FOUND;
  }

  *PartitionHandle = FoundHandle;
  return EFI_SUCCESS;
}

/**
  Read an entire partition via DiskIo.
**/
STATIC
EFI_STATUS
ReadPartitionData (
  IN  EFI_HANDLE  PartitionHandle,
  OUT VOID        **Buffer,
  OUT UINTN       *BufferSize
  )
{
  EFI_STATUS             Status;
  EFI_BLOCK_IO_PROTOCOL  *BlockIo;
  EFI_DISK_IO_PROTOCOL   *DiskIo;
  UINTN                  Size;

  Status = gBS->HandleProtocol (PartitionHandle, &gEfiBlockIoProtocolGuid, (VOID **)&BlockIo);
  if (EFI_ERROR (Status)) {
    return Status;
  }

  Status = gBS->HandleProtocol (PartitionHandle, &gEfiDiskIoProtocolGuid, (VOID **)&DiskIo);
  if (EFI_ERROR (Status)) {
    return Status;
  }

  Size = (UINTN)MultU64x32 (BlockIo->Media->LastBlock + 1, BlockIo->Media->BlockSize);

  *Buffer = AllocatePool (Size);
  if (*Buffer == NULL) {
    return EFI_OUT_OF_RESOURCES;
  }

  Status = DiskIo->ReadDisk (DiskIo, BlockIo->Media->MediaId, 0, Size, *Buffer);
  if (EFI_ERROR (Status)) {
    FreePool (*Buffer);
    *Buffer = NULL;
    return Status;
  }

  *BufferSize = Size;
  return EFI_SUCCESS;
}

/**
  Get the current boot chain from UEFI variables.
  Returns 0 (slot A) if variables don't exist.
**/
STATIC
UINT32
GetBootChain (
  VOID
  )
{
  EFI_STATUS  Status;
  UINT32      BootChain = 0;
  UINTN       DataSize;

  // Check firmware boot chain
  DataSize = sizeof (BootChain);
  Status = gRT->GetVariable (BOOT_FW_VARIABLE_NAME, &gNVIDIAPublicVariableGuid, NULL, &DataSize, &BootChain);
  if (EFI_ERROR (Status) || (BootChain > 1)) {
    BootChain = 0;
  }

  // OS boot chain overrides if set
  DataSize = sizeof (BootChain);
  Status = gRT->GetVariable (BOOT_OS_VARIABLE_NAME, &gNVIDIAPublicVariableGuid, NULL, &DataSize, &BootChain);
  if (EFI_ERROR (Status) || (BootChain > 1)) {
    // Keep firmware value
  }

  return BootChain;
}

/**
  Kernel Trampoline entry point.
  Minimal path: find partitions -> read kernel -> read DTB -> boot.
**/
EFI_STATUS
EFIAPI
KernelTrampoline (
  IN EFI_HANDLE        ImageHandle,
  IN EFI_SYSTEM_TABLE  *SystemTable
  )
{
  EFI_STATUS                 Status;
  EFI_LOADED_IMAGE_PROTOCOL  *LoadedImage;
  EFI_HANDLE                 DeviceHandle;
  EFI_HANDLE                 KernelPartHandle;
  EFI_HANDLE                 DtbPartHandle;
  UINT32                     BootChain;
  VOID                       *KernelImage = NULL;
  UINTN                      KernelImageSize;
  VOID                       *DtbBuffer = NULL;
  UINTN                      DtbBufferSize;
  VOID                       *OldDtb;
  VOID                       *NewDtb = NULL;
  UINTN                      NewDtbPages;
  UINTN                      DtbActualSize;
  ANDROID_BOOTIMG_HEADER     ImageHeader;
  UINTN                      AndroidImageSize;

  DEBUG ((DEBUG_ERROR, "KernelTrampoline: START\n"));

  // Get our device handle
  Status = gBS->HandleProtocol (ImageHandle, &gEfiLoadedImageProtocolGuid, (VOID **)&LoadedImage);
  if (EFI_ERROR (Status)) {
    DEBUG ((DEBUG_ERROR, "KernelTrampoline: LoadedImage failed: %r\n", Status));
    return Status;
  }

  DeviceHandle = LoadedImage->DeviceHandle;
  BootChain = GetBootChain ();
  DEBUG ((DEBUG_ERROR, "KernelTrampoline: BootChain=%u\n", BootChain));

  // --- Find and read kernel partition ---
  Status = FindPartition (DeviceHandle, KERNEL_PARTITION_NAME, BootChain, &KernelPartHandle);
  if (EFI_ERROR (Status)) {
    DEBUG ((DEBUG_ERROR, "KernelTrampoline: kernel partition not found: %r\n", Status));
    return Status;
  }

  DEBUG ((DEBUG_ERROR, "KernelTrampoline: Reading kernel partition\n"));

  // Read just the header first to get actual image size
  {
    EFI_BLOCK_IO_PROTOCOL  *BlockIo;
    EFI_DISK_IO_PROTOCOL   *DiskIo;

    Status = gBS->HandleProtocol (KernelPartHandle, &gEfiBlockIoProtocolGuid, (VOID **)&BlockIo);
    if (EFI_ERROR (Status)) {
      return Status;
    }

    Status = gBS->HandleProtocol (KernelPartHandle, &gEfiDiskIoProtocolGuid, (VOID **)&DiskIo);
    if (EFI_ERROR (Status)) {
      return Status;
    }

    // Read android boot image header
    Status = DiskIo->ReadDisk (DiskIo, BlockIo->Media->MediaId, 0, sizeof (ANDROID_BOOTIMG_HEADER), &ImageHeader);
    if (EFI_ERROR (Status)) {
      DEBUG ((DEBUG_ERROR, "KernelTrampoline: Failed to read kernel header: %r\n", Status));
      return Status;
    }

    Status = AndroidBootImgGetImgSize (&ImageHeader, &AndroidImageSize);
    if (EFI_ERROR (Status)) {
      DEBUG ((DEBUG_ERROR, "KernelTrampoline: Invalid android image header: %r\n", Status));
      return Status;
    }

    KernelImage = AllocatePool (AndroidImageSize);
    if (KernelImage == NULL) {
      return EFI_OUT_OF_RESOURCES;
    }

    Status = DiskIo->ReadDisk (DiskIo, BlockIo->Media->MediaId, 0, AndroidImageSize, KernelImage);
    if (EFI_ERROR (Status)) {
      DEBUG ((DEBUG_ERROR, "KernelTrampoline: Failed to read kernel: %r\n", Status));
      goto Exit;
    }

    KernelImageSize = AndroidImageSize;
  }

  DEBUG ((DEBUG_ERROR, "KernelTrampoline: Kernel loaded, %u bytes\n", KernelImageSize));

  // --- Find and read DTB partition ---
  Status = FindPartition (DeviceHandle, KERNEL_DTB_PARTITION_NAME, BootChain, &DtbPartHandle);
  if (EFI_ERROR (Status)) {
    DEBUG ((DEBUG_ERROR, "KernelTrampoline: DTB partition not found, using UEFI DTB: %r\n", Status));
    // Fall through - AndroidBootImgBoot will use the existing system DTB
    goto BootKernel;
  }

  Status = ReadPartitionData (DtbPartHandle, &DtbBuffer, &DtbBufferSize);
  if (EFI_ERROR (Status)) {
    DEBUG ((DEBUG_ERROR, "KernelTrampoline: Failed to read DTB: %r\n", Status));
    goto BootKernel;
  }

  if (fdt_check_header ((UINT8 *)DtbBuffer) != 0) {
    DEBUG ((DEBUG_ERROR, "KernelTrampoline: DTB header invalid, using UEFI DTB\n"));
    FreePool (DtbBuffer);
    DtbBuffer = NULL;
    goto BootKernel;
  }

  DtbActualSize = fdt_totalsize ((UINT8 *)DtbBuffer);
  DEBUG ((DEBUG_ERROR, "KernelTrampoline: DTB loaded, %u bytes\n", DtbActualSize));

  // Install kernel DTB as system configuration table
  // Expand to 4x size for kernel to add overlays
  NewDtbPages = EFI_SIZE_TO_PAGES (4 * DtbActualSize);
  NewDtb = AllocatePages (NewDtbPages);
  if (NewDtb != NULL) {
    if (fdt_open_into ((UINT8 *)DtbBuffer, NewDtb, EFI_PAGES_TO_SIZE (NewDtbPages)) == 0) {
      Status = EfiGetSystemConfigurationTable (&gFdtTableGuid, &OldDtb);
      if (!EFI_ERROR (Status)) {
        gBS->InstallConfigurationTable (&gFdtTableGuid, NewDtb);
        DEBUG ((DEBUG_ERROR, "KernelTrampoline: Kernel DTB installed\n"));
      }
    }
  }

BootKernel:
  DEBUG ((DEBUG_ERROR, "KernelTrampoline: Booting kernel via AndroidBootImgBoot\n"));
  DEBUG ((DEBUG_ERROR, "KernelTrampoline: Cmdline: %a\n", ((ANDROID_BOOTIMG_HEADER *)KernelImage)->KernelArgs));

  Status = AndroidBootImgBoot (KernelImage, KernelImageSize);
  if (EFI_ERROR (Status)) {
    DEBUG ((DEBUG_ERROR, "KernelTrampoline: AndroidBootImgBoot FAILED: %r\n", Status));
  }

Exit:
  if (NewDtb != NULL) {
    // Restore old DTB if boot failed
    if (OldDtb != NULL) {
      gBS->InstallConfigurationTable (&gFdtTableGuid, OldDtb);
    }
    FreePages (NewDtb, NewDtbPages);
  }

  if (DtbBuffer != NULL) {
    FreePool (DtbBuffer);
  }

  if (KernelImage != NULL) {
    FreePool (KernelImage);
  }

  return Status;
}

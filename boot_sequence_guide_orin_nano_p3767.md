# NVIDIA Jetson Orin Nano — Complete Boot Sequence Guide (Micro SD Card Boot)

> **Reference**: NVIDIA Jetson Linux Developer Guide (JetPack 6 / L4T R36.4)
> **SoC**: Tegra T234 (chip ID `0x23`)
> **Module**: Jetson Orin Nano (P3767-0005 development / P3767-0003, P3767-0004 production)
> **Carrier Board**: Jetson Orin Nano Developer Kit carrier (P3768-0000)

---

## Table of Contents

1. [Hardware Overview & Storage Architecture](#1-hardware-overview--storage-architecture)
2. [Boot Flow Summary (High Level)](#2-boot-flow-summary-high-level)
3. [Detailed Boot Stages](#3-detailed-boot-stages)
   - 3.1 [Stage 0 — Power-On & PSCROM](#31-stage-0--power-on--pscrom)
   - 3.2 [Stage 1 — BootROM (BR)](#32-stage-1--bootrom-br)
   - 3.3 [Stage 2 — MB1 (Microboot1)](#33-stage-2--mb1-microboot1)
   - 3.4 [Stage 3 — MB2 (Microboot2)](#34-stage-3--mb2-microboot2)
   - 3.5 [Stage 4 — UEFI (CPU Bootloader)](#35-stage-4--uefi-cpu-bootloader)
   - 3.6 [Stage 5 — L4TLauncher / OS Loader](#36-stage-5--l4tlauncher--os-loader)
   - 3.7 [Stage 6 — Linux Kernel & Userspace](#37-stage-6--linux-kernel--userspace)
4. [Cold Boot Sequence Diagram](#4-cold-boot-sequence-diagram)
5. [Storage Layout — QSPI-NOR vs Micro SD Card](#5-storage-layout--qspi-nor-vs-micro-sd-card)
6. [Partition Map](#6-partition-map)
7. [Boot Configuration Tables (BCTs)](#7-boot-configuration-tables-bcts)
8. [UEFI Boot Order & SD Card Selection](#8-uefi-boot-order--sd-card-selection)
9. [A/B Redundancy (Bootloader Slots)](#9-ab-redundancy-bootloader-slots)
10. [Preparing the Micro SD Card Image](#10-preparing-the-micro-sd-card-image)
11. [Flashing the Orin Nano for SD Card Boot](#11-flashing-the-orin-nano-for-sd-card-boot)
12. [First Boot — OEM Config](#12-first-boot--oem-config)
13. [Useful Commands & Debugging](#13-useful-commands--debugging)
14. [References](#14-references)

---

## 1. Hardware Overview & Storage Architecture

The Jetson Orin Nano **does NOT have eMMC**. It relies on two storage devices:

| Storage | Type | Capacity | Content |
|---------|------|----------|---------|
| **QSPI-NOR Flash** | On-module SPI flash | 64 MB (typical) | Bootloader firmware (BootROM BCT, MB1, MB2, UEFI, firmware blobs, A/B slot metadata) |
| **Micro SD Card** (or NVMe/USB) | External removable | 64 GB+ recommended | Root filesystem (`APP` partition), kernel (`/boot/Image`), DTB, initrd, extlinux.conf |

**Key point**: The Orin Nano always boots initial firmware from **QSPI-NOR**. The QSPI contains all boot stages up through UEFI. Only after UEFI initializes does the system look at the SD card (or NVMe/USB) for the OS kernel and root filesystem.

---

## 2. Boot Flow Summary (High Level)

```
Power On
  │
  ▼
PSCROM (Platform Security Controller ROM)
  │  Processor : PSC (ARM Cortex-R5, dedicated security core)
  │  Code from : On-die ROM (immutable, inside PSC subsystem)
  │  Runs in   : PSC internal SRAM (isolated from BPMP and CCPLEX)
  │  Role      : HW root of trust — authenticates & decrypts for BootROM
  ▼
BootROM (BR)
  │  Processor : BPMP (ARM Cortex-R5)
  │  Code from : On-die ROM (immutable, hard-wired in SoC)
  │  Runs in   : BPMP IRAM (internal SRAM on BPMP)
  │  Reads     : BR-BCT, PSCBL1, MB1, MB1-BCT from QSPI-NOR → loads to BPMP IRAM / AOTZRAM
  ▼
MB1 (Microboot1)
  │  Processor : BPMP (ARM Cortex-R5)
  │  Code from : QSPI-NOR flash (loaded by BootROM)
  │  Runs in   : AOTZRAM (Always-On Tightly-Coupled RAM, 256 KB)
  │  Key action: Initializes SDRAM (DRAM) — before this stage, only SRAM exists!
  │  Loads     : MB2 from QSPI-NOR → into SDRAM (DRAM, now available)
  ▼
MB2 (Microboot2)
  │  Processor : CCPLEX (ARM Cortex-A78AE main CPU cores)
  │  Code from : QSPI-NOR flash (loaded by MB1)
  │  Runs in   : SDRAM (DRAM)
  │  Loads     : UEFI, TOS, BPMP-FW, SPE-FW, SCE-FW, etc. from QSPI-NOR → into SDRAM (DRAM)
  ▼
UEFI
  │  Processor : CCPLEX (ARM Cortex-A78AE main CPU cores)
  │  Code from : QSPI-NOR flash (loaded by MB2)
  │  Runs in   : SDRAM (DRAM)
  │  Reads     : EFI System Partition from Micro SD card
  │  Loads     : L4TLauncher (BOOTAA64.efi) from SD card ESP → into SDRAM (DRAM)
  ▼
L4TLauncher
  │  Processor : CCPLEX (ARM Cortex-A78AE main CPU cores)
  │  Code from : Micro SD card ESP (loaded by UEFI)
  │  Runs in   : SDRAM (DRAM)
  │  Reads     : /boot/extlinux/extlinux.conf from SD card rootfs
  │  Loads     : Kernel Image + DTB + initrd from SD card → into SDRAM (DRAM)
  ▼
Linux Kernel
  │  Processor : CCPLEX (ARM Cortex-A78AE main CPU cores)
  │  Code from : Micro SD card /boot/Image (loaded by L4TLauncher)
  │  Runs in   : SDRAM (DRAM)
  │  Mounts    : Root filesystem from SD card (ext4, /dev/mmcblk1p1)
  ▼
systemd / init → Userspace (all in SDRAM / DRAM)
```

### Processor & Memory Summary Table

| Stage | Component | Processor | Code Stored On | Loaded Into (Executes From) | DRAM Available? |
|-------|-----------|-----------|----------------|-----------------------------|-----------------|
| 0 | PSCROM | **PSC** (Cortex-R5) | On-die ROM | PSC internal SRAM | No |
| 1 | BootROM | **BPMP** (Cortex-R5) | On-die ROM | BPMP IRAM (internal SRAM) | No |
| 1 | PSCBL1 | **PSC** (Cortex-R5) | QSPI-NOR | PSC internal SRAM | No |
| 2 | MB1 | **BPMP** (Cortex-R5) | QSPI-NOR | AOTZRAM (256 KB SRAM) | No → **Yes** (MB1 inits DRAM) |
| 3 | MB2 | **CCPLEX** (Cortex-A78AE) | QSPI-NOR | SDRAM (DRAM) | Yes |
| 4 | UEFI | **CCPLEX** (Cortex-A78AE) | QSPI-NOR | SDRAM (DRAM) | Yes |
| 5 | L4TLauncher | **CCPLEX** (Cortex-A78AE) | Micro SD card (ESP) | SDRAM (DRAM) | Yes |
| 6 | Linux Kernel | **CCPLEX** (Cortex-A78AE) | Micro SD card (`/boot/`) | SDRAM (DRAM) | Yes |

> **Critical transition**: MB1 is the stage that initializes SDRAM (DRAM). Everything before MB1 can only use small on-chip SRAM. Everything from MB2 onward runs from DRAM.

---

## 3. Detailed Boot Stages

### 3.1 Stage 0 — Power-On & PSCROM

> | | |
> |---|---|
> | **Processor** | **PSC** — dedicated ARM Cortex-R5 security core (separate from BPMP and CCPLEX) |
> | **Code stored on** | On-die ROM (immutable, mask-programmed in silicon) |
> | **Loaded into / runs from** | **PSC internal SRAM** (isolated, not shared with any other subsystem) |
> | **DRAM available?** | **No** — DRAM has not been initialized yet |

- **What**: The **Platform Security Controller (PSC)** is a dedicated **ARM Cortex-R5 based** security microcontroller embedded inside the T234 SoC, completely separate from both the BPMP and the main CPU cores (CCPLEX). It has its own ROM (PSCROM), its own SRAM, and its own firmware execution environment.
- **PSCROM** is the immutable ROM code inside the PSC. It starts running **immediately** when the SoC is released from reset — before BootROM, before MB1, before anything else.
- **Why it exists**: The PSC is NVIDIA's hardware root of trust. It ensures that every piece of software that runs on the SoC has been authenticated before execution. Without the PSC successfully validating the boot chain, the system will not boot.
- **Controller details**:
  - Runs on a dedicated **ARM Cortex-R5** core within the PSC subsystem
  - Has its own **isolated SRAM** — does not share memory with BPMP or CCPLEX. All PSCROM code and data fit in this small on-chip SRAM.
  - Contains hardware crypto accelerators for signature verification and decryption
  - Operates throughout the entire lifetime of the SoC (not just at boot — it continues running for runtime security services)
- **Responsibilities**:
  - Holds **NVIDIA and OEM authentication/decryption keys** in hardware fuses (inaccessible to software)
  - **Authenticates and decrypts** BootROM's payloads (MB1, MB1-BCT, PSCBL1) on behalf of BootROM
  - **Loads and executes PSCBL1** (PSC Bootloader Stage 1) — the first updatable firmware on the PSC, loaded from **QSPI-NOR into PSC SRAM**
  - **Audits** the boot of the next-stage firmware on BPMP (MB1) and PSC (PSCBL1) — acts as a security watchdog
  - Establishes and maintains the **hardware chain of trust** from power-on through to the OS
  - At runtime: provides security services such as key management, attestation, and secure storage access

### 3.2 Stage 1 — BootROM (BR)

> | | |
> |---|---|
> | **Processor** | **BPMP** — ARM Cortex-R5 (Boot and Power Management Processor) |
> | **Code stored on** | On-die ROM (immutable, hard-wired in SoC silicon) |
> | **Loaded into / runs from** | **BPMP IRAM** (internal SRAM on the BPMP subsystem) |
> | **Reads from** | **QSPI-NOR flash** (the only boot source for Orin Nano) |
> | **Loads next stages to** | **BPMP IRAM / AOTZRAM** (still SRAM — DRAM not yet available) |
> | **DRAM available?** | **No** |

- **What**: Hard-wired ROM code inside the SoC. Not field-updatable.
- **Sequence**:
  1. BPMP exits reset, BootROM begins execution from **BPMP internal IRAM**
  2. Initializes QSPI-NOR flash interface
  3. Reads the **BR-BCT** (see [BR-BCT explanation below](#what-is-br-bct-bootrom-boot-configuration-table)) from the start of **QSPI-NOR** into **BPMP IRAM**
     - Up to 4 redundant copies stored on sector-aligned boundaries
  4. BR-BCT contains hardware init parameters and info about MB1 (size, entry point, load address, hash)
  5. Loads **PSCBL1** from **QSPI-NOR** → into **PSC SRAM** (verified by PSCROM)
  6. Loads **MB1** and **MB1-BCT** from **QSPI-NOR** → into **AOTZRAM** (verified by PSCROM)
  7. BootROM halts; MB1 takes over execution on the BPMP, now running from AOTZRAM

#### What is BPMP?

The **BPMP (Boot and Power Management Processor)** is a dedicated **ARM Cortex-R5** core embedded inside the T234 SoC, entirely separate from the main CPU cores (CCPLEX / ARM Cortex-A78AE). It serves a dual role:

| Role | When | Description |
|------|------|-------------|
| **Boot processor** | Power-on through MB1 | BootROM and MB1 execute on the BPMP. It is the first processor to run software after reset. |
| **Power manager** | Runtime (after Linux boots) | Runs **BPMP-FW** (loaded by MB2), which handles clock management, voltage regulation, power-state transitions (suspend/resume), and thermal management. The Linux kernel communicates with BPMP-FW via IPC to request clock rate changes, power domain toggles, etc. |

- **Architecture**: ARM Cortex-R5 (real-time profile, deterministic, no MMU)
- **Memory**: Executes from AOTZRAM (Always-On Tightly-Coupled RAM) during early boot; later runs from SDRAM carveout
- **Key point**: The BPMP is always on — even when the main CPU cores are in deep sleep, the BPMP remains active managing power

#### What is BR-BCT (BootROM Boot Configuration Table)?

The **BR-BCT** is a binary data structure stored at the **very beginning of QSPI-NOR flash**. It is the first thing BootROM reads after power-on.

| Property | Detail |
|----------|--------|
| **Location** | Start of QSPI-NOR flash, up to 4 redundant copies on sector-aligned boundaries |
| **Created by** | Flash tools (`tegraflash.py`) during flashing — you never edit it directly |
| **Consumed by** | BootROM (hard-wired SoC ROM code) |
| **Format** | Binary, NVIDIA-proprietary structure |

**Contents of BR-BCT**:
- **Device parameters**: Boot device type (QSPI), interface configuration, and timing
- **Bootloader metadata**: For each next-stage component (MB1, MB1-BCT, PSCBL1):
  - Binary size (in bytes)
  - Load address in memory
  - Entry point address
  - Cryptographic hash (for integrity verification)
- **Security info**: Signatures and public key hashes for chain-of-trust verification
- **Redundancy**: Up to 4 copies protect against flash sector corruption; BootROM tries each copy in sequence

**How it gets configured**: You don't edit BR-BCT directly. Instead, the flash tools generate it from the board `.conf` file and partition XML layout file during flashing. If you change pinmux, SDRAM parameters, or board configuration, the flash tools regenerate the BR-BCT automatically.

### 3.3 Stage 2 — MB1 (Microboot1)

> | | |
> |---|---|
> | **Processor** | **BPMP** — ARM Cortex-R5 |
> | **Code stored on** | QSPI-NOR flash |
> | **Loaded into / runs from** | **AOTZRAM** (Always-On Tightly-Coupled RAM, ~256KB on-chip SRAM) |
> | **DRAM available?** | **No at entry → Yes after SDRAM init** (this is the critical transition!) |
> | **Loads next stage to** | **SDRAM (DRAM)** — first code to use DRAM |

- **What**: First software (field-updatable) bootloader. NVIDIA proprietary binary (not open source).
- **Configuration**: Driven by **MB1-BCT** (configurable per-platform)
- **Responsibilities**:
  1. **Platform configuration**: pinmux, GPIO, pad voltage, SCRs (Security Configuration Registers), firewalls
  2. ⭐ **SDRAM (DRAM) initialization** based on the **Mem-BCT** (Memory BCT) parameters — **this is the pivotal moment in boot: before this, only a few hundred KB of SRAM exist; after this, GBs of DRAM become available**
  3. **PMIC programming**: Enables the `VDD_CPU` rail so the CPU complex (CCPLEX) can power up
  4. **Loads firmware** for CPU complex (CCPLEX) initialization
  5. **Creates memory carveouts** in DRAM for firmware components (TOS, BPMP-FW, etc.)
  6. **Loads MB2** from **QSPI-NOR** → into **SDRAM (DRAM)** — this is the first binary placed in DRAM
  7. **Brings CCPLEX out of reset** — the main CPU cores start executing for the first time
  8. Hands off control to MB2 (now running on CCPLEX from DRAM)

### 3.4 Stage 3 — MB2 (Microboot2)

> | | |
> |---|---|
> | **Processor** | **CCPLEX** — ARM Cortex-A78AE (main CPU cores, now powered on by MB1) |
> | **Code stored on** | QSPI-NOR flash |
> | **Loaded into / runs from** | **SDRAM (DRAM)** |
> | **DRAM available?** | **Yes** (initialized by MB1) |
> | **Loads next stages to** | **SDRAM (DRAM)** carveout regions |

MB2 has two variants:

#### MB2 Applet (runs on BPMP — R5, in SRAM)
Used during **flashing/recovery** mode only:
- Detects the Jetson device type
- Reads EEPROM for board ID, SKU, FAB info
- Communicates with TegraFlash on the host PC

#### MB2 Cold-Boot (runs on CCPLEX — Cortex-A78AE, in DRAM)
Used during **normal boot**:
- **Loads remaining firmware** from **QSPI-NOR** → into **SDRAM (DRAM)** carveout regions:

  | Firmware | Stored On | Loaded To | Target Processor |
  |----------|-----------|-----------|------------------|
  | TOS (OP-TEE) | QSPI-NOR | DRAM (secure carveout) | CCPLEX (secure world / EL3) |
  | BPMP-FW | QSPI-NOR | DRAM (BPMP carveout) | BPMP (Cortex-R5) |
  | SPE-FW | QSPI-NOR | DRAM (SPE carveout) | SPE (Cortex-R5, safety) |
  | SCE-FW | QSPI-NOR | DRAM carveout | SCE (security engine) |
  | APE-FW | QSPI-NOR | DRAM carveout | APE (audio DSP) |
  | RCE-FW | QSPI-NOR | DRAM carveout | RCE (camera ISP Cortex-R5) |
  | XUSB-FW | QSPI-NOR | DRAM carveout | XUSB (USB controller) |
  | **UEFI** (`uefi_jetson.bin`) | QSPI-NOR | DRAM | CCPLEX (Cortex-A78AE) |

- Cold-boot flashing: In recovery mode, receives binaries from the host and flashes them to QSPI/SD
- RCM (Recovery Mode) boot: Receives binaries from the host and loads them directly to SDRAM
- After loading all firmware: **passes control to UEFI** (executing on CCPLEX in DRAM)

### 3.5 Stage 4 — UEFI (CPU Bootloader)

> | | |
> |---|---|
> | **Processor** | **CCPLEX** — ARM Cortex-A78AE (main CPU cores) |
> | **Code stored on** | QSPI-NOR flash (loaded by MB2) |
> | **Loaded into / runs from** | **SDRAM (DRAM)** |
> | **DRAM available?** | **Yes** |
> | **Reads from** | **Micro SD card** (EFI System Partition) |
> | **Loads next stage to** | **SDRAM (DRAM)** |

- **What**: Industry-standard UEFI firmware. Replaces the older CBoot from JetPack 4.x. Based on EDK2 (TianoCore), with NVIDIA customizations (`edk2-nvidia`).
- **Responsibilities**:
  1. **Hardware enumeration**: PCIe, USB, SD/MMC, NVMe, display (HDMI/DP)
  2. **Displays boot logo** (NVIDIA logo by default, customizable)
  3. **Displays BSP version string** on screen:
     ```
     Jetson System firmware version 36.4.0-gcid-XXXXXXXX date YYYY-MM-DDTHH:MM:SS+00:00
     ```
  4. **UEFI Boot Manager**: Evaluates the **boot order** to select which device to boot from
  5. **Loads L4TLauncher** (NVIDIA's custom OS Loader UEFI application, `BOOTAA64.efi`)
  6. Applies **DTB overlays** based on board ID, ODM data, fuse info
  7. Optional: Enter **UEFI menu** (press ESC during "Press ESCAPE for boot options")
  8. Supports UEFI Secure Boot, UEFI Shell, UEFI variables

**UEFI Boot Order for SD Card**:
The default UEFI boot order on Orin Nano prioritizes **removable devices (SD/USB) over non-removable (NVMe/eMMC)**:
```
SD → USB → NVMe → eMMC → UFS
```
This means the micro SD card is already prioritized by default.

### 3.6 Stage 5 — L4TLauncher / OS Loader

> | | |
> |---|---|
> | **Processor** | **CCPLEX** — ARM Cortex-A78AE (main CPU cores) |
> | **Code stored on** | **Micro SD card** — EFI System Partition (`/EFI/BOOT/BOOTAA64.efi`) |
> | **Loaded into / runs from** | **SDRAM (DRAM)** |
> | **DRAM available?** | **Yes** |
> | **Reads from** | **Micro SD card** — root filesystem (`/boot/extlinux/extlinux.conf`) |
> | **Loads next stage to** | **SDRAM (DRAM)** — kernel Image, DTB, initrd all loaded into DRAM |

- **What**: NVIDIA's custom UEFI application (`BOOTAA64.efi`) stored in the **ESP (EFI System Partition)** on the SD card.
- **Boot Mode Options** (controlled by `L4TDefaultBootMode` UEFI variable):
  | Value | Mode | Description |
  |-------|------|-------------|
  | `0x00` | GRUB | Boot via GRUB bootloader |
  | `0x01` | **ExtLinux (default)** | Load kernel/DTB from filesystem using extlinux.conf |
  | `0x02` | Kernel in partition | Load kernel/DTB from dedicated partitions |
  | `0x03` | Recovery | Boot recovery kernel from partition |

- **Default flow (ExtLinux mode)**:
  1. L4TLauncher looks for `/boot/extlinux/extlinux.conf` on the root filesystem
  2. Parses the conf file to find kernel image path, DTB path, initrd path, and kernel command line
  3. Loads `Image` (Linux kernel), DTB, and optional `initrd` from the SD card filesystem
  4. Passes control to the Linux kernel with the specified command line

**Example `/boot/extlinux/extlinux.conf`**:
```
TIMEOUT 30
DEFAULT primary

LABEL primary
    MENU LABEL primary kernel
    LINUX /boot/Image
    INITRD /boot/initrd
    FDT /boot/dtb/kernel_tegra234-p3768-0000+p3767-0005-nv.dtb
    APPEND ${cbootargs} root=/dev/mmcblk1p1 rw rootwait rootfstype=ext4 mminit_loglevel=4 console=ttyTCU0,115200 firmware_class.path=/etc/firmware fbcon=map:0 net.ifnames=0
```

### 3.7 Stage 6 — Linux Kernel & Userspace

> | | |
> |---|---|
> | **Processor** | **CCPLEX** — ARM Cortex-A78AE (all CPU cores available) |
> | **Code stored on** | **Micro SD card** — `/boot/Image` (loaded by L4TLauncher) |
> | **Loaded into / runs from** | **SDRAM (DRAM)** |
> | **DRAM available?** | **Yes** |
> | **Root filesystem on** | **Micro SD card** — `/dev/mmcblk1p1` (ext4, APP partition) |

1. **Linux kernel** boots from DRAM, initializes drivers, mounts root filesystem from SD card
   - Root device is typically `/dev/mmcblk1p1` (the SD card's APP partition)
   - Note: `mmcblk0` is the QSPI-NOR, `mmcblk1` is typically the SD card
2. **initrd** (if used) runs early userspace init (also in DRAM)
3. **systemd** (or init) takes over — mounts remaining filesystems, starts services
4. All userspace applications run from **DRAM**, loading executables and libraries from the **SD card** filesystem
5. **oem-config** runs on first boot (user setup wizard)
6. Login prompt / desktop appears

> **At this point, the full memory map is active**: DRAM is managed by the Linux kernel's virtual memory subsystem, with firmware carveouts reserved for BPMP-FW, TOS, RCE-FW, etc. that continue running on their respective processors throughout the system's lifetime.

---

## 4. Cold Boot Sequence Diagram

```
                                                             MEMORY
    PROCESSOR          COMPONENT         STORED ON         EXECUTES FROM
    ─────────          ─────────         ─────────         ─────────────

┌────────────────────────────────────────────────────────────────────────────┐
│                             POWER ON                                      │
└──────────────┬─────────────────────────────────────────────────────────────┘
               │
               ▼
┌──────────────────────────────┐
│  PSC (Cortex-R5)             │  Code: on-die ROM    → Runs from: PSC SRAM
│  ┌────────────┐              │  ┌─────────────────────────────────────┐
│  │  PSCROM    │              │  │ DRAM: ✘ NOT AVAILABLE               │
│  └────────────┘              │  │ Only PSC internal SRAM exists here  │
│  HW root of trust            │  └─────────────────────────────────────┘
│  Auth/decrypt for BootROM    │
└──────────┬───────────────────┘
           │
           ▼
┌──────────────────────────────┐     ┌──────────────────┐
│  BPMP (Cortex-R5)            │     │   QSPI-NOR       │
│  ┌────────────┐              │────▶│   Flash (64MB)    │
│  │  BootROM   │              │     │                  │
│  └────────────┘              │◀───│ BR-BCT, PSCBL1   │
│  Code: on-die ROM            │     │ MB1, MB1-BCT     │
│  Runs from: BPMP IRAM (SRAM) │     └──────────────────┘
│  Loads to:  AOTZRAM (SRAM)   │  ┌─────────────────────────────────────┐
│             PSC SRAM          │  │ DRAM: ✘ NOT AVAILABLE               │
│                              │  │ Only BPMP IRAM + AOTZRAM exist here │
└──────────┬───────────────────┘  └─────────────────────────────────────┘
           │
           ▼
┌──────────────────────────────┐     ┌──────────────────┐
│  BPMP (Cortex-R5)            │     │   QSPI-NOR       │
│  ┌────────────┐              │────▶│                  │
│  │    MB1     │              │     │ Mem-BCT          │
│  └────────────┘              │◀───│ MB2 binary       │
│  Code: QSPI-NOR             │     └──────────────────┘
│  Runs from: AOTZRAM (SRAM)   │  ┌─────────────────────────────────────┐
│                              │  │ ⭐ MB1 INITIALIZES DRAM HERE ⭐     │
│  ★ Inits SDRAM (DRAM)        │  │ DRAM: ✘ → ✔ (becomes available!)   │
│  ★ Powers on CCPLEX CPU      │  │ MB2 is first code loaded into DRAM  │
│  Loads MB2 → into DRAM       │  └─────────────────────────────────────┘
└──────────┬───────────────────┘
           │  ← PROCESSOR HANDOFF: BPMP → CCPLEX (first time CPU runs!) →
           ▼
┌──────────────────────────────┐     ┌──────────────────┐
│  CCPLEX (Cortex-A78AE)       │     │   QSPI-NOR       │
│  ┌────────────┐              │────▶│                  │
│  │    MB2     │              │     │ UEFI, TOS,       │
│  └────────────┘              │◀───│ BPMP-FW, SPE-FW  │
│  Code: QSPI-NOR             │     │ SCE/RCE/APE/XUSB │
│  Runs from: DRAM             │     └──────────────────┘
│  Loads all FW → DRAM          │  ┌─────────────────────────────────────┐
│  (each into its own carveout) │  │ DRAM: ✔ AVAILABLE (GBs)            │
│                              │  │ Everything from here runs from DRAM │
└──────────┬───────────────────┘  └─────────────────────────────────────┘
           │
           ▼
┌──────────────────────────────┐     ┌──────────────────┐
│  CCPLEX (Cortex-A78AE)       │     │  Micro SD Card   │
│  ┌────────────┐              │────▶│                  │
│  │   UEFI     │              │     │  ESP partition   │
│  └────────────┘              │◀───│  BOOTAA64.efi    │
│  Code: QSPI-NOR (via MB2)    │     └──────────────────┘
│  Runs from: DRAM             │  Loads L4TLauncher from SD → DRAM
│  First access to SD card!     │
└──────────┬───────────────────┘
           │
           ▼
┌──────────────────────────────┐     ┌──────────────────┐
│  CCPLEX (Cortex-A78AE)       │     │  Micro SD Card   │
│  ┌────────────┐              │────▶│                  │
│  │L4TLauncher │              │     │ /boot/Image      │
│  └────────────┘              │◀───│ /boot/dtb/       │
│  Code: SD card ESP (via UEFI)│     │ /boot/initrd     │
│  Runs from: DRAM             │     └──────────────────┘
│  Loads kernel+DTB → DRAM      │
└──────────┬───────────────────┘
           │
           ▼
┌──────────────────────────────┐     ┌──────────────────┐
│  CCPLEX (Cortex-A78AE)       │     │  Micro SD Card   │
│  ┌────────────┐              │     │                  │
│  │Linux Kernel│              │────▶│ rootfs (ext4)    │
│  └────────────┘              │◀───│ /dev/mmcblk1p1   │
│  Code: SD card (via L4T)     │     └──────────────────┘
│  Runs from: DRAM             │
│  Mounts rootfs, starts init   │
└──────────────────────────────┘
```

---

## 5. Storage Layout — QSPI-NOR vs Micro SD Card

### QSPI-NOR Flash (on-module, 64 MB)

The QSPI flash holds all boot firmware in an **A/B redundant layout**:

| Partition | Content |
|-----------|---------|
| `BCT` / `BR-BCT` | BootROM Boot Configuration Table (up to 4 copies) |
| `A_MB1` / `B_MB1` | Microboot1 binary (A/B slots) |
| `A_MB1_BCT` / `B_MB1_BCT` | MB1 Boot Configuration Table |
| `A_MEM_BCT` / `B_MEM_BCT` | Memory (SDRAM) configuration |
| `A_MB2` / `B_MB2` | Microboot2 binary |
| `A_PSCBL1` / `B_PSCBL1` | PSC Bootloader |
| `A_cpu-bootloader` / `B_cpu-bootloader` | UEFI binary (`uefi_jetson.bin`) |
| `A_secure-os` / `B_secure-os` | Trusted OS (OP-TEE) |
| `A_bpmp-fw` / `B_bpmp-fw` | BPMP Firmware |
| `A_spe-fw` / `B_spe-fw` | Safety Processor Engine FW |
| `A_sce-fw` / `B_sce-fw` | Security Controller Engine FW |
| `A_rce-fw` / `B_rce-fw` | Real-time Camera Engine FW |
| `A_ape-fw` / `B_ape-fw` | Audio Processing Engine FW |
| `A_xusb-fw` / `B_xusb-fw` | XUSB (USB) Firmware |
| `A_VER` / `B_VER` | Bootloader version info |
| `BOOT_CTRL` | A/B slot metadata and boot control info |

### Micro SD Card

The SD card holds the OS, kernel, and EFI system partition:

| Partition # | Name | Type | Content |
|-------------|------|------|---------|
| 1 | `APP` | ext4 | Root filesystem (`/`), kernel at `/boot/Image`, DTBs at `/boot/dtb/` |
| ... | Various boot partitions | | Kernel, kernel-DTB, recovery kernel, recovery DTB (for initrd flash layout) |
| Last-1 | `esp` | FAT32 (EFI) | EFI System Partition — `EFI/BOOT/BOOTAA64.efi` (L4TLauncher) |
| Last | Secondary GPT | | GPT backup header |

---

## 6. Partition Map

The QSPI partition layout is defined by:
```
bootloader/generic/cfg/flash_t234_qspi.xml
```

The SD card partition layout (when using initrd flash) is defined by:
```
tools/kernel_flash/flash_l4t_t234_nvme.xml
```

When using `flash.sh` with `jetson-orin-nano-devkit`, the combined QSPI + SD card layout is defined in:
```
bootloader/generic/cfg/flash_t234_qspi_sd.xml
```

---

## 7. Boot Configuration Tables (BCTs)

The T234 boot chain uses four BCT types:

| BCT | Created by | Consumed by | Content |
|-----|-----------|-------------|---------|
| **BR-BCT** | Flash tools | BootROM | Device parameters, boot device config, hash/size/address of MB1 and PSCBL1 |
| **MB1-BCT** | Flash tools from `.cfg` files | MB1 | Pinmux, GPIO, PMIC, pad voltage, clock config, AST config, carveouts, misc HW settings |
| **Mem-BCT** | Flash tools from SDRAM config | MB1 | SDRAM timing parameters, EMC training data |
| **MB2-BCT** | Flash tools from `.cfg` files | MB2 | Firmware load addresses, MB2 feature flags, device tree info |

---

## 8. UEFI Boot Order & SD Card Selection

### Default Boot Order

UEFI enumerates all storage devices and creates boot entries. The default priority is:

```
Removable devices first: SD → USB
Then non-removable:      NVMe → eMMC → UFS
```

Since the Orin Nano has no eMMC, and the SD card is a removable device, **the SD card is already the top priority by default**.

### Changing Boot Order

**Method 1 — UEFI Menu (interactive)**:
1. Power on the Orin Nano
2. When you see `Press ESCAPE for boot options`, press ESC
3. Navigate to **Boot Manager** → select your SD card device
4. Or go to **Boot Maintenance Manager** → **Boot Options** → **Change Boot Order**

**Method 2 — Pre-flash configuration** (in `L4TConfiguration.dtbo`):
```
DefaultBootPriority {
    data = "sd,usb,nvme,emmc,ufs";
    locked;
};
```

**Method 3 — At flash time**:
```bash
# Not typically needed for SD card on Orin Nano, but you can override:
sudo ADDITIONAL_DTB_OVERLAY="BootOrderSd.dtbo" ./flash.sh ...
```

**Method 4 — Runtime (from Linux)**:
```bash
# View current boot entries
sudo efibootmgr -v

# Change boot order (example: set entry 0002 first)
sudo efibootmgr -o 0002,0001,0003
```

---

## 9. A/B Redundancy (Bootloader Slots)

The QSPI-NOR firmware uses an **A/B redundancy scheme**:

- All firmware partitions exist in two copies: Slot A and Slot B
- At any time, one slot is **active** (current) and the other is the **standby**
- During OTA bootloader updates, the new firmware is written to the standby slot
- On successful boot, the active slot is confirmed
- If boot fails, the system can fall back to the other slot

### Useful commands:

```bash
# Show current slot info
sudo nvbootctrl dump-slots-info

# Show which slot is active
sudo nvbootctrl get-current-slot

# Mark a slot as successful
sudo nvbootctrl mark-boot-successful
```

---

## 10. Preparing the Micro SD Card Image

### Method A — Using `jetson-disk-image-creator.sh` (Recommended for SD card)

This generates a complete SD card image that can be written with `dd` or Etcher.

```bash
# On your x86 Linux host:
# 1. Download and extract BSP
tar xf Jetson_Linux_R36.4.0_aarch64.tbz2
sudo tar xpf Tegra_Linux_Sample-Root-Filesystem_R36.4.0_aarch64.tbz2 -C Linux_for_Tegra/rootfs/
cd Linux_for_Tegra/
sudo ./tools/l4t_flash_prerequisites.sh
sudo ./apply_binaries.sh

# 2. Generate the SD card image
cd tools/
sudo ./jetson-disk-image-creator.sh -o sd-blob.img -b jetson-orin-nano-devkit -r 100
```

### Method B — Write the image to the SD card

**Using Etcher** (GUI — recommended):
1. Download [Balena Etcher](https://www.balena.io/etcher/)
2. Select `sd-blob.img`
3. Select your SD card device
4. Click Flash

**Using `dd`** (command line):
```bash
# Find your SD card device (be very careful to pick the right device!)
lsblk

# Write the image (replace /dev/mmcblkN or /dev/sdX with your actual device)
sudo dd if=sd-blob.img of=/dev/mmcblk1 bs=1M oflag=direct status=progress
sync
```

> **WARNING**: Double-check the target device. Writing to the wrong device will destroy data.

---

## 11. Flashing the Orin Nano for SD Card Boot

The SD card image (Method A above) only writes the SD card. You **also need to flash the QSPI-NOR** with bootloader firmware. There are two approaches:

### Approach 1 — Combined flash with `l4t_initrd_flash.sh` (Flashes QSPI + SD card)

This is the official recommended method. It flashes both QSPI-NOR firmware and the SD card in one step.

```bash
cd Linux_for_Tegra/

# 1. Put the Orin Nano in Force Recovery Mode:
#    a. Power off (disconnect power cable)
#    b. Place a jumper across the REC and GND pins on the 12-pin button header
#    c. Reconnect the power cable
#    d. Connect USB-C cable between host PC and Orin Nano

# 2. Verify force recovery mode (on host):
lsusb | grep -i nvidia
# Should show: ID 0955:7523 (for 8GB Orin Nano) or 0955:7623 (for 4GB)

# 3. Flash QSPI + SD card:
sudo ./tools/kernel_flash/l4t_initrd_flash.sh \
    --external-device mmcblk0p1 \
    -c tools/kernel_flash/flash_l4t_t234_nvme.xml \
    -p "-c bootloader/generic/cfg/flash_t234_qspi.xml" \
    --showlogs --network usb0 \
    jetson-orin-nano-devkit internal
```

### Approach 2 — Using `flash.sh` (Development shortcut)

```bash
cd Linux_for_Tegra/

# Put device in recovery mode (same steps as above), then:
sudo ./flash.sh jetson-orin-nano-devkit internal
```

This flashes QSPI-NOR and writes the SD card (the board config `jetson-orin-nano-devkit` maps to the QSPI+SD profile).

### Approach 3 — Flash QSPI only + Separate SD card image

1. Flash only QSPI firmware:
```bash
sudo ./flash.sh --no-systemimg \
    -c bootloader/generic/cfg/flash_t234_qspi.xml \
    jetson-orin-nano-devkit mmcblk0p1
```

2. Write SD card image separately (using the image from Section 10):
```bash
sudo dd if=tools/sd-blob.img of=/dev/mmcblkN bs=1M oflag=direct
```

3. Insert SD card into Orin Nano and boot

---

## 12. First Boot — OEM Config

On first boot after flashing:

1. The system boots through the full chain: QSPI → UEFI → SD card
2. UEFI selects the SD card as the boot device
3. L4TLauncher loads the kernel from `/boot/Image` on the SD card
4. Linux boots and `oem-config` runs automatically:
   - Select language, timezone, keyboard
   - Create username and password
   - Configure network
   - Optionally create a swap file (recommended for AI workloads, but increases SD card writes)
   - Resize the root partition to fill the SD card
5. After `oem-config` completes, the system reboots to the login prompt

### Skipping OEM Config (headless/automated setup):
```bash
# Run BEFORE flashing, on the host:
cd Linux_for_Tegra/
sudo ./tools/l4t_create_default_user.sh \
    -u <username> \
    -p <password> \
    -n <hostname> \
    --accept-license
# Then flash normally
```

---

## 13. Useful Commands & Debugging

### Boot-Related Commands

```bash
# Check JetPack / L4T version
cat /etc/nv_tegra_release
dpkg -l | grep nvidia-l4t-core

# Check bootloader slot info
sudo nvbootctrl dump-slots-info

# Check current boot slot
sudo nvbootctrl get-current-slot

# View UEFI boot entries
sudo efibootmgr -v

# Check root device
mount | grep "on / "
lsblk

# Check kernel command line (see root= parameter)
cat /proc/cmdline

# View boot log (UEFI and early kernel)
dmesg | head -200

# Check SD card device
ls -la /dev/mmcblk*

# Check disk partitions
sudo fdisk -l /dev/mmcblk1   # SD card
sudo fdisk -l /dev/mtdblock0 # QSPI-NOR (if accessible)
```

### Serial Console Debugging

For debugging early boot issues, connect a serial console:

- **UART**: Available on the J14 debug header or 40-pin header (UART1)
- **Baud rate**: 115200
- **Settings**: 8N1 (8 data bits, no parity, 1 stop bit)
- **Console device**: `ttyTCU0` (Tegra Combined UART)

Use `minicom`, `screen`, or `picocom`:
```bash
# On the host
screen /dev/ttyUSB0 115200
# or
picocom -b 115200 /dev/ttyUSB0
```

This shows the full boot log from BootROM through UEFI through kernel.

### Common Boot Issues with SD Card

| Symptom | Likely Cause | Fix |
|---------|-------------|-----|
| No display output, no serial output | QSPI-NOR not flashed or corrupted | Re-flash QSPI in recovery mode |
| UEFI menu appears but no OS boots | SD card not detected or wrong boot order | Check SD card insertion; change boot order in UEFI menu |
| "No bootable device" in UEFI | SD card image corrupted or not written correctly | Re-write SD card image with `dd` or Etcher |
| Kernel panic: unable to mount root | Root filesystem partition not found | Check `root=` in extlinux.conf; verify SD card partition table |
| Boots from NVMe instead of SD | NVMe has higher priority or OS installed on NVMe | Change boot order in UEFI menu to prioritize SD |
| UEFI halts / blank screen after update | Bootloader/filesystem version mismatch | Re-flash both QSPI and SD card with matching versions |

---

## 14. References

- [Jetson Linux Developer Guide (R36.4)](https://docs.nvidia.com/jetson/archives/r36.4/DeveloperGuide/index.html)
- [Quick Start](https://docs.nvidia.com/jetson/archives/r36.4/DeveloperGuide/IN/QuickStart.html)
- [Boot Architecture — Jetson Orin Series Boot Flow](https://docs.nvidia.com/jetson/archives/r36.4/DeveloperGuide/AR/BootArchitecture/JetsonOrinSeriesBootFlow.html)
- [Partition Configuration](https://docs.nvidia.com/jetson/archives/r36.4/DeveloperGuide/AR/BootArchitecture/PartitionConfiguration.html)
- [Flashing Support](https://docs.nvidia.com/jetson/archives/r36.4/DeveloperGuide/SD/FlashingSupport.html)
- [UEFI Adaptation](https://docs.nvidia.com/jetson/archives/r36.4/DeveloperGuide/SD/Bootloader/UEFI.html)
- [Update and Redundancy](https://docs.nvidia.com/jetson/archives/r36.4/DeveloperGuide/SD/Bootloader/UpdateAndRedundancy.html)
- [Jetson Orin Nano Developer Kit User Guide](https://developer.nvidia.com/embedded/learn/jetson-orin-nano-devkit-user-guide/index.html)
- [NVIDIA UEFI Source (edk2-nvidia)](https://github.com/NVIDIA/edk2-nvidia/wiki)
- [Jetson Download Center](https://developer.nvidia.com/embedded/downloads)

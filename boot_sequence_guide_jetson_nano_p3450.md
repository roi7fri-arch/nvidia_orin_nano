# NVIDIA Jetson Nano — Complete Boot Sequence Guide (Micro SD Card Boot)

> **Reference**: NVIDIA Jetson Linux Driver Package (L4T) Developer Guide, L4T R32.7.4
> **SoC**: Tegra T210 (Tegra X1)
> **Module**: Jetson Nano (P3448-0000 developer kit version / P3448-0002 production)
> **Carrier Board**: Jetson Nano Developer Kit carrier (P3449-0000 / P3450-0000)

---

## Table of Contents

1. [Hardware Overview & Storage Architecture](#1-hardware-overview--storage-architecture)
2. [Boot Flow Summary (High Level)](#2-boot-flow-summary-high-level)
3. [Detailed Boot Stages](#3-detailed-boot-stages)
   - 3.1 [Stage 0 — Power-On & BootROM](#31-stage-0--power-on--bootrom)
   - 3.2 [Stage 1 — BCT (Boot Configuration Table)](#32-stage-1--bct-boot-configuration-table)
   - 3.3 [Stage 2 — nvtboot / TBoot-BPMP (MB1)](#33-stage-2--nvtboot--tboot-bpmp-mb1)
   - 3.4 [Stage 3 — nvtboot-cpu / TBoot-CPU (MB2)](#34-stage-3--nvtboot-cpu--tboot-cpu-mb2)
   - 3.5 [Stage 4 — TOS (Trusted OS / Trusty)](#35-stage-4--tos-trusted-os--trusty)
   - 3.6 [Stage 5 — CBoot (CPU Bootloader)](#36-stage-5--cboot-cpu-bootloader)
   - 3.7 [Stage 6 — Linux Kernel & Userspace](#37-stage-6--linux-kernel--userspace)
4. [Cold Boot Sequence Diagram](#4-cold-boot-sequence-diagram)
5. [Storage Layout — Micro SD Card Partitions](#5-storage-layout--micro-sd-card-partitions)
6. [Partition Map](#6-partition-map)
7. [Boot Configuration Table (BCT) Deep Dive](#7-boot-configuration-table-bct-deep-dive)
8. [CBoot Boot Device Selection](#8-cboot-boot-device-selection)
9. [Bootloader Update & Redundancy](#9-bootloader-update--redundancy)
10. [Preparing the Micro SD Card Image](#10-preparing-the-micro-sd-card-image)
11. [Flashing the SD Card with Balena Etcher](#11-flashing-the-sd-card-with-balena-etcher)
12. [First Boot — OEM Config](#12-first-boot--oem-config)
13. [Useful Commands & Debugging](#13-useful-commands--debugging)
14. [Key Differences: Jetson Nano (T210) vs Orin Nano (T234)](#14-key-differences-jetson-nano-t210-vs-orin-nano-t234)
15. [References](#15-references)

---

## 1. Hardware Overview & Storage Architecture

The Jetson Nano Developer Kit (P3450-0000) has **NO on-module QSPI-NOR flash and NO eMMC**. The **micro SD card is the sole boot medium** — it contains **everything**: bootloader stages, kernel, and root filesystem.

> **Critical difference from Orin Nano**: The Orin Nano boots initial firmware from on-module QSPI-NOR flash and only loads the OS from SD. The Jetson Nano boots **100% from the micro SD card** — if the card is removed, the device cannot boot at all.

| Storage | Type | Capacity | Content |
|---------|------|----------|---------|
| **Micro SD Card** | External removable (SDMMC, 4-bit) | 32 GB+ (64 GB recommended) | **Everything**: BCT, bootloaders (nvtboot, nvtboot-cpu, TOS, CBoot), kernel, DTB, root filesystem |
| ~~QSPI-NOR~~ | ❌ Not present on P3450 devkit | — | — |
| ~~eMMC~~ | ❌ Not present on P3448-0000 devkit module | — | P3448-0002 (production) has 16 GB eMMC |

### SoC Details — Tegra T210 (Tegra X1)

| Component | Specification |
|-----------|---------------|
| **SoC** | NVIDIA Tegra T210 (Tegra X1) |
| **CPU (CCPLEX)** | 4× ARM Cortex-A57 @ up to 1.43 GHz |
| **GPU** | 128-core Maxwell @ up to 921 MHz |
| **Boot Processor (BPMP/AVP/COP)** | ARM7TDMI (Audio-Video Processor) |
| **DRAM** | 4 GB 64-bit LPDDR4 @ 1600 MHz |
| **DRAM Bus Width** | 64-bit |
| **Boot Interface** | SDMMC (micro SD card, 4-bit mode) |
| **Process Node** | 20 nm |

---

## 2. Boot Flow Summary (High Level)

```
Power On
  │
  ▼
BootROM (BR)
  │  Processor : AVP/BPMP (ARM7TDMI — Audio-Video Processor)
  │  Code from : On-die ROM (immutable, hard-wired in T210 SoC)
  │  Runs in   : AVP IRAM (internal SRAM, ~256 KB on-chip)
  │  Reads     : BCT from micro SD card → into AVP IRAM
  ▼
BCT (Boot Configuration Table)
  │  Data from : Micro SD card (first sectors)
  │  Consumed by: BootROM on AVP
  │  Contains  : SDRAM config, bootloader metadata, strap info
  ▼
nvtboot / TBoot-BPMP (MB1)
  │  Processor : AVP/BPMP (ARM7TDMI)
  │  Code from : Micro SD card (TBC partition, loaded by BootROM)
  │  Runs in   : AVP IRAM (internal SRAM)
  │  Key action: ★ Initializes SDRAM (DRAM) — before this, only ~256 KB SRAM exists!
  │  Loads     : nvtboot-cpu from SD card → into SDRAM (DRAM, now available)
  ▼
nvtboot-cpu / TBoot-CPU (MB2)
  │  Processor : CCPLEX (ARM Cortex-A57 main CPU cores — powered on by nvtboot)
  │  Code from : Micro SD card (loaded by nvtboot into DRAM)
  │  Runs in   : SDRAM (DRAM)
  │  Loads     : TOS, CBoot, BPMP-FW, and other firmware from SD card → DRAM
  ▼
TOS (Trusted OS — Trusty)
  │  Processor : CCPLEX (Cortex-A57, secure world / EL3)
  │  Code from : Micro SD card (loaded by nvtboot-cpu)
  │  Runs in   : SDRAM (secure carveout in DRAM)
  ▼
CBoot (CPU Bootloader)
  │  Processor : CCPLEX (ARM Cortex-A57, normal world)
  │  Code from : Micro SD card (loaded by nvtboot-cpu)
  │  Runs in   : SDRAM (DRAM)
  │  Reads     : /boot/extlinux/extlinux.conf from SD card rootfs
  │  Loads     : Kernel Image + DTB + initrd from SD card → DRAM
  ▼
Linux Kernel
  │  Processor : CCPLEX (ARM Cortex-A57, all 4 cores)
  │  Code from : Micro SD card /boot/Image (loaded by CBoot)
  │  Runs in   : SDRAM (DRAM)
  │  Mounts    : Root filesystem from SD card (ext4, /dev/mmcblk0p1)
  ▼
systemd / init → Userspace (all in SDRAM / DRAM)
```

### Processor & Memory Summary Table

| Stage | Component | Processor | Code Stored On | Loaded Into (Executes From) | DRAM Available? |
|-------|-----------|-----------|----------------|-----------------------------|-----------------|
| 0 | BootROM | **AVP/BPMP** (ARM7TDMI) | On-die ROM | AVP IRAM (internal SRAM) | No |
| 1 | BCT | — (data only) | Micro SD card | AVP IRAM (internal SRAM) | No |
| 2 | nvtboot (MB1) | **AVP/BPMP** (ARM7TDMI) | Micro SD card | AVP IRAM (internal SRAM) | No → **Yes** (nvtboot inits DRAM) |
| 3 | nvtboot-cpu (MB2) | **CCPLEX** (Cortex-A57) | Micro SD card | SDRAM (DRAM) | Yes |
| 4 | TOS (Trusty) | **CCPLEX** (Cortex-A57, EL3) | Micro SD card | SDRAM (secure carveout) | Yes |
| 5 | CBoot | **CCPLEX** (Cortex-A57) | Micro SD card | SDRAM (DRAM) | Yes |
| 6 | Linux Kernel | **CCPLEX** (Cortex-A57) | Micro SD card (`/boot/`) | SDRAM (DRAM) | Yes |

> **Critical transition**: nvtboot (MB1) is the stage that initializes SDRAM (DRAM). Everything before nvtboot can only use ~256 KB of on-chip SRAM. Everything from nvtboot-cpu onward runs from DRAM.

---

## 3. Detailed Boot Stages

### 3.1 Stage 0 — Power-On & BootROM

> | | |
> |---|---|
> | **Processor** | **AVP/BPMP** — ARM7TDMI (Audio-Video Processor / Boot and Power Management Processor) |
> | **Code stored on** | On-die ROM (immutable, mask-programmed in T210 silicon) |
> | **Loaded into / runs from** | **AVP IRAM** (internal SRAM, ~256 KB on-chip) |
> | **Reads from** | **Micro SD card** (SDMMC boot device) |
> | **Loads next stages to** | **AVP IRAM** (still SRAM — DRAM not yet available) |
> | **DRAM available?** | **No** |

- **What**: Hard-wired ROM code inside the T210 SoC. Not field-updatable. The very first code that runs when the chip exits reset.
- **Sequence**:
  1. Power rails stabilize, T210 SoC exits reset
  2. The **AVP (Audio-Video Processor)** — an ARM7TDMI core — begins executing BootROM from on-chip ROM
  3. BootROM reads **boot device straps** (hardware pins) to determine boot source:
     - On the P3450 developer kit, straps are hard-wired for **SDMMC (micro SD card)** boot
  4. BootROM initializes the **SDMMC interface** in low-speed mode
  5. Reads the **BCT (Boot Configuration Table)** from the first sectors of the SD card into **AVP IRAM**
  6. Validates BCT integrity (hash/signature check)
  7. Uses BCT data to locate **nvtboot (TBoot-BPMP)** on the SD card
  8. Loads nvtboot from SD card into **AVP IRAM**
  9. Verifies nvtboot signature (if secure boot is enabled)
  10. Transfers execution to nvtboot

#### What is AVP/BPMP on T210?

The **AVP (Audio-Video Processor)**, also known as **BPMP (Boot and Power Management Processor)** or **COP (Co-Processor)**, is a dedicated **ARM7TDMI** core inside the T210 SoC. It is fundamentally different from the main CPU cores (CCPLEX / Cortex-A57).

| Role | When | Description |
|------|------|-------------|
| **Boot processor** | Power-on through nvtboot (MB1) | BootROM and nvtboot execute on the AVP. It is the first processor to run software after reset. |
| **Power manager** | Runtime (after Linux boots) | Runs **BPMP-FW** to handle clock management, voltage regulation, and power-state transitions (suspend/resume). The Linux kernel communicates with BPMP-FW via IPC mailbox to request clock changes, power rail control, etc. |

- **Architecture**: ARM7TDMI — a very simple, 32-bit ARM core with no MMU, no cache, deterministic execution
- **Memory**: Executes from AVP IRAM (~256 KB tightly-coupled SRAM) during early boot
- **Key difference from T234**: On the Orin Nano (T234), the BPMP is an ARM Cortex-R5 (much more capable). On the Jetson Nano (T210), it's the older ARM7TDMI
- **Key point**: The AVP/BPMP is always active — even when Cortex-A57 CPU cores are in deep sleep

> **T210 vs T234 BPMP comparison**:
> | | Jetson Nano (T210) | Orin Nano (T234) |
> |---|---|---|
> | BPMP core | ARM7TDMI | ARM Cortex-R5 |
> | BPMP SRAM | ~256 KB IRAM | 256 KB AOTZRAM + IRAM |
> | Boot stored on | SD card | QSPI-NOR flash |
> | Security controller | ❌ No dedicated PSC | ✔ Dedicated PSC (Cortex-R5) |

### 3.2 Stage 1 — BCT (Boot Configuration Table)

> | | |
> |---|---|
> | **What** | Binary data structure (not executable code) |
> | **Stored on** | **Micro SD card** — first sectors of the card |
> | **Read by** | BootROM running on AVP/BPMP (ARM7TDMI) |
> | **Loaded into** | **AVP IRAM** (internal SRAM) |
> | **DRAM available?** | **No** |

The BCT is the first user-configurable data that BootROM reads. Without a valid BCT, the device **cannot boot**.

| Property | Detail |
|----------|--------|
| **Location** | Beginning of the micro SD card (sector 0+, within the signed bootloader partition area) |
| **Created by** | Flash tools (`tegraflash.py` / SD card image builder) during image creation |
| **Consumed by** | BootROM (hard-wired SoC ROM code running on AVP) |
| **Format** | Binary, NVIDIA-proprietary structure |

**Contents of BCT**:
- **SDRAM parameters**: Timing, frequency (1600 MHz), bus width (64-bit), training data — these are the parameters nvtboot uses to initialize DRAM
- **Boot device configuration**: SDMMC interface parameters, clock speed, bus width
- **Bootloader metadata**: For each bootloader component (nvtboot, nvtboot-cpu, etc.):
  - Binary size in bytes
  - Load address in memory (IRAM or later DRAM)
  - Entry point address
  - Cryptographic hash for integrity verification
- **Strap overrides**: Pinmux and device configuration
- **Redundancy**: Multiple BCT copies are stored for fault tolerance; BootROM tries alternate copies if the first fails

**How it gets configured**: You don't edit the BCT directly. The SD card image builder generates it from board `.conf` files and partition layout XML. When you download the official "Jetson Nano Developer Kit SD Card Image" from NVIDIA, the BCT is pre-built and included in the image.

### 3.3 Stage 2 — nvtboot / TBoot-BPMP (MB1)

> | | |
> |---|---|
> | **Processor** | **AVP/BPMP** — ARM7TDMI |
> | **Code stored on** | Micro SD card (TBC partition) |
> | **Loaded into / runs from** | **AVP IRAM** (internal SRAM, ~256 KB) |
> | **DRAM available?** | **No at entry → Yes after SDRAM init** (this is the critical transition!) |
> | **Loads next stage to** | **SDRAM (DRAM)** — first code to use DRAM |

- **What**: First software (field-updatable) bootloader. NVIDIA proprietary binary. Also called **TBoot-BPMP** or **nvtboot**.
- **Name explained**: `nvtboot` = "NVIDIA Tegra Boot" — the initial bootloader that runs on the BPMP/AVP
- **Responsibilities**:
  1. ⭐ **SDRAM (DRAM) initialization** — configures the LPDDR4 memory controller using parameters from the BCT. **This is the pivotal moment**: before this, only ~256 KB of IRAM exists; after this, 4 GB of DRAM becomes available
  2. **Clock and PMIC configuration**: Sets up system clocks, powers on required voltage rails
  3. **Enables the `VDD_CPU` rail** so the CCPLEX (Cortex-A57) can power up
  4. **Loads nvtboot-cpu** (TBoot-CPU / MB2) from the **micro SD card** → into **SDRAM (DRAM)** — this is the first binary placed in DRAM
  5. **Loads additional firmware** from SD card → DRAM (TOS, BPMP-FW warmboot binaries)
  6. **Brings CCPLEX out of reset** — the 4× Cortex-A57 cores start executing for the first time
  7. Hands off control to nvtboot-cpu (now running on CCPLEX from DRAM)

> **Key insight**: nvtboot is the "bridge" between the limited SRAM world and the full DRAM world. It runs entirely from ~256 KB SRAM but unlocks 4 GB of DRAM for everything that follows.

### 3.4 Stage 3 — nvtboot-cpu / TBoot-CPU (MB2)

> | | |
> |---|---|
> | **Processor** | **CCPLEX** — ARM Cortex-A57 (main CPU cores, now powered on by nvtboot) |
> | **Code stored on** | Micro SD card |
> | **Loaded into / runs from** | **SDRAM (DRAM)** |
> | **DRAM available?** | **Yes** (initialized by nvtboot) |
> | **Loads next stages to** | **SDRAM (DRAM)** carveout regions |

- **What**: The second-stage bootloader that runs on the **main CPU cores** (CCPLEX) for the first time. Also called **TBoot-CPU** or **nvtboot-cpu**.
- **Name explained**: `nvtboot-cpu` = "NVIDIA Tegra Boot - CPU side" — the bootloader component that transitions execution from the AVP/BPMP to the main CPU
- **Responsibilities**:
  1. **Loads remaining firmware** from the **micro SD card** → into **SDRAM (DRAM)** carveout regions:

     | Firmware | Stored On | Loaded To | Target Processor |
     |----------|-----------|-----------|------------------|
     | TOS (Trusty) | SD card | DRAM (secure carveout) | CCPLEX (Cortex-A57, secure world / EL3) |
     | BPMP-FW (warmboot binary) | SD card | DRAM (BPMP carveout) | AVP/BPMP (ARM7TDMI) |
     | CBoot (`cboot.bin`) | SD card | DRAM | CCPLEX (Cortex-A57) |
     | XUSB firmware | SD card | DRAM carveout | XUSB controller |

  2. **Sets up TrustZone** memory partitions in DRAM
  3. **Initializes the Trusted OS** (Trusty/TOS) in the secure world
  4. **Passes control to CBoot** (the CPU bootloader, running on CCPLEX in DRAM)
  5. During **flashing/recovery**: Communicates with the host PC via USB (RCM mode) to receive binaries

> **Processor handoff**: This is where the system transitions from the tiny ARM7TDMI (AVP/BPMP) to the powerful Cortex-A57 quad-core CPU (CCPLEX). From this point forward, all boot stages run on the main CPU.

### 3.5 Stage 4 — TOS (Trusted OS / Trusty)

> | | |
> |---|---|
> | **Processor** | **CCPLEX** — ARM Cortex-A57 (operating in the secure world / ARM TrustZone EL3) |
> | **Code stored on** | Micro SD card (tos partition) |
> | **Loaded into / runs from** | **SDRAM (secure carveout in DRAM)** — inaccessible to normal-world code |
> | **DRAM available?** | **Yes** |

- **What**: **Trusty** is NVIDIA's Trusted OS implementation, based on Google's Trusty TEE. It runs in ARM TrustZone's secure world alongside the normal-world OS.
- **Role**:
  - Provides a Trusted Execution Environment (TEE) for secure operations
  - Manages cryptographic keys and secure storage
  - Handles DRM (Digital Rights Management) operations
  - Provides hardware-backed keystore services
- **Key point**: TOS runs in a **secure DRAM carveout** that is physically partitioned from the normal-world memory. The Linux kernel running in the normal world cannot access TOS memory. TOS continues running throughout the system's lifetime — it doesn't "hand off" to the next stage but rather coexists with it.

### 3.6 Stage 5 — CBoot (CPU Bootloader)

> | | |
> |---|---|
> | **Processor** | **CCPLEX** — ARM Cortex-A57 (normal world) |
> | **Code stored on** | Micro SD card (cpu-bootloader / CBoot partition) |
> | **Loaded into / runs from** | **SDRAM (DRAM)** |
> | **DRAM available?** | **Yes** |
> | **Reads from** | **Micro SD card** — root filesystem, `/boot/extlinux/extlinux.conf` |
> | **Loads next stage to** | **SDRAM (DRAM)** — kernel Image, DTB, initrd all loaded into DRAM |

- **What**: **CBoot** is NVIDIA's CPU bootloader for L4T R32.x (JetPack 4.x series). It replaces U-Boot as the default bootloader on Jetson Nano. CBoot is a Little Kernel (LK)-based bootloader customized by NVIDIA.
- **Name explained**: `CBoot` = "CPU Boot" — the bootloader that runs on the main CPU and is responsible for loading the OS kernel

> **Important**: On the Orin Nano (T234 / JetPack 6), UEFI replaced CBoot. On the Jetson Nano (T210 / JetPack 4.x), CBoot is the final bootloader before the Linux kernel.

- **Responsibilities**:
  1. **Initializes display**: Brings up HDMI output, displays the NVIDIA boot logo
  2. **Selects boot device**: Determines which storage device to load the kernel from (SD card is default on P3450)
  3. **Reads extlinux.conf**: Parses `/boot/extlinux/extlinux.conf` from the root filesystem to find:
     - Kernel image path
     - Device Tree Blob (DTB) path
     - Initrd path (optional)
     - Kernel command line arguments
  4. **Loads the Linux kernel** (`Image`) from the SD card filesystem into DRAM
  5. **Loads the DTB** into DRAM and applies any runtime overlays
  6. **Loads initrd** (if specified) into DRAM
  7. **Passes control to the Linux kernel** with the command line and DTB pointer
  8. **USB/network boot**: Supports USB mass storage and PXE network boot as fallback

**CBoot Boot Order** (default on Jetson Nano P3450):
```
SD card → USB → Network (PXE) → eMMC (if present)
```
Since the P3450 devkit has no eMMC, boot order is effectively: SD → USB → PXE.

**Example `/boot/extlinux/extlinux.conf`**:
```
TIMEOUT 30
DEFAULT primary

LABEL primary
    MENU LABEL primary kernel
    LINUX /boot/Image
    INITRD /boot/initrd
    FDT /boot/dtb/kernel_tegra210-p3448-0000-p3449-0000-b00.dtb
    APPEND ${cbootargs} root=/dev/mmcblk0p1 rw rootwait rootfstype=ext4 console=ttyS0,115200n8 console=tty0 fbcon=map:0 net.ifnames=0
```

> **Note the root device**: On the Jetson Nano, the SD card is typically `/dev/mmcblk0p1` (not `mmcblk1` as on Orin Nano). This is because the Jetson Nano has no other MMC device — the SD card is the first and only one.

### 3.7 Stage 6 — Linux Kernel & Userspace

> | | |
> |---|---|
> | **Processor** | **CCPLEX** — ARM Cortex-A57 (all 4 CPU cores available) |
> | **Code stored on** | **Micro SD card** — `/boot/Image` (loaded by CBoot) |
> | **Loaded into / runs from** | **SDRAM (DRAM)** |
> | **DRAM available?** | **Yes** |
> | **Root filesystem on** | **Micro SD card** — `/dev/mmcblk0p1` (ext4, APP partition) |

1. **Linux kernel** (4.9.x, NVIDIA-patched) boots from DRAM, initializes drivers, mounts root filesystem
   - Root device: `/dev/mmcblk0p1` (the SD card's APP partition)
   - Kernel version: 4.9.337 (L4T R32.7.4)
2. **initrd** (if used) runs early userspace init
3. **systemd** takes over — mounts remaining filesystems, starts services
4. **nvpmodel** service sets the power mode (default: MAXN — 10W, all 4 cores)
5. All userspace applications run from **DRAM**, loading executables and libraries from the **SD card** filesystem
6. **oem-config** runs on first boot (user setup wizard — language, user, password, etc.)
7. Login prompt / Ubuntu desktop (LXDE) appears

> **At this point, the full memory map is active**: 4 GB LPDDR4 DRAM managed by the Linux kernel's virtual memory subsystem, with firmware carveouts reserved for BPMP-FW and TOS that continue running throughout the system's lifetime.

---

## 4. Cold Boot Sequence Diagram

```
                                                             MEMORY
    PROCESSOR          COMPONENT         STORED ON         EXECUTES FROM
    ─────────          ─────────         ─────────         ─────────────

┌────────────────────────────────────────────────────────────────────────────┐
│                             POWER ON                                      │
│  T210 SoC exits reset, boot straps sampled → SDMMC (SD card) selected    │
└──────────────┬─────────────────────────────────────────────────────────────┘
               │
               ▼
┌──────────────────────────────┐     ┌──────────────────┐
│  AVP/BPMP (ARM7TDMI)        │     │  Micro SD Card   │
│  ┌────────────┐              │────▶│                  │
│  │  BootROM   │              │     │  BCT (sector 0+) │
│  └────────────┘              │◀───│  nvtboot binary  │
│  Code: on-die ROM            │     └──────────────────┘
│  Runs from: AVP IRAM (SRAM)  │  ┌─────────────────────────────────────┐
│  Reads BCT + nvtboot from SD │  │ DRAM: ✘ NOT AVAILABLE               │
│  Loads to: AVP IRAM          │  │ Only ~256 KB AVP IRAM exists here   │
└──────────┬───────────────────┘  └─────────────────────────────────────┘
           │
           ▼
┌──────────────────────────────┐     ┌──────────────────┐
│  AVP/BPMP (ARM7TDMI)        │     │  Micro SD Card   │
│  ┌────────────┐              │────▶│                  │
│  │  nvtboot   │              │     │  nvtboot-cpu     │
│  │  (MB1)     │              │◀───│  TOS, CBoot      │
│  └────────────┘              │     └──────────────────┘
│  Code: SD card (via BootROM) │  ┌─────────────────────────────────────┐
│  Runs from: AVP IRAM (SRAM)  │  │ ⭐ nvtboot INITIALIZES DRAM HERE ⭐ │
│                              │  │ DRAM: ✘ → ✔ (becomes available!)   │
│  ★ Inits 4GB LPDDR4 SDRAM   │  │ nvtboot-cpu is first code in DRAM  │
│  ★ Powers on CCPLEX (A57)    │  └─────────────────────────────────────┘
│  Loads nvtboot-cpu → DRAM     │
└──────────┬───────────────────┘
           │  ← PROCESSOR HANDOFF: AVP (ARM7TDMI) → CCPLEX (Cortex-A57) →
           ▼
┌──────────────────────────────┐     ┌──────────────────┐
│  CCPLEX (Cortex-A57)         │     │  Micro SD Card   │
│  ┌────────────┐              │────▶│                  │
│  │ nvtboot-cpu│              │     │  TOS, BPMP-FW    │
│  │  (MB2)     │              │◀───│  CBoot binary    │
│  └────────────┘              │     │  XUSB-FW         │
│  Code: SD card (via nvtboot) │     └──────────────────┘
│  Runs from: DRAM             │  ┌─────────────────────────────────────┐
│  Loads all FW → DRAM          │  │ DRAM: ✔ AVAILABLE (4 GB LPDDR4)   │
│  Sets up TrustZone            │  │ Everything from here runs from DRAM│
└──────────┬───────────────────┘  └─────────────────────────────────────┘
           │
           ▼
┌──────────────────────────────┐
│  CCPLEX (Cortex-A57, EL3)    │
│  ┌────────────┐              │
│  │    TOS     │              │  TOS runs alongside CBoot/kernel
│  │  (Trusty)  │              │  in secure DRAM carveout
│  └────────────┘              │  (does NOT "hand off" — coexists)
└──────────┬───────────────────┘
           │
           ▼
┌──────────────────────────────┐     ┌──────────────────┐
│  CCPLEX (Cortex-A57)         │     │  Micro SD Card   │
│  ┌────────────┐              │────▶│                  │
│  │   CBoot    │              │     │ /boot/extlinux/  │
│  └────────────┘              │◀───│ /boot/Image      │
│  Code: SD card (via MB2)     │     │ /boot/dtb/       │
│  Runs from: DRAM             │     │ /boot/initrd     │
│  Reads extlinux.conf         │     └──────────────────┘
│  Loads kernel+DTB → DRAM      │
│  Displays NVIDIA boot logo    │
└──────────┬───────────────────┘
           │
           ▼
┌──────────────────────────────┐     ┌──────────────────┐
│  CCPLEX (Cortex-A57 × 4)    │     │  Micro SD Card   │
│  ┌────────────┐              │     │                  │
│  │Linux Kernel│              │────▶│ rootfs (ext4)    │
│  │  (4.9.x)  │              │◀───│ /dev/mmcblk0p1   │
│  └────────────┘              │     └──────────────────┘
│  Code: SD card (via CBoot)   │
│  Runs from: DRAM             │
│  Mounts rootfs, starts init   │
│  Ubuntu 18.04 + NVIDIA L4T   │
└──────────────────────────────┘
```

---

## 5. Storage Layout — Micro SD Card Partitions

Unlike the Orin Nano (which splits storage between QSPI-NOR and SD card), the Jetson Nano stores **everything** on the micro SD card.

The SD card is laid out as a single GPT-partitioned disk with multiple partitions:

| Partition # | Name | Type | Content |
|-------------|------|------|---------|
| 1 | `APP` | ext4 (~56+ GB) | Root filesystem (`/`), kernel at `/boot/Image`, DTBs at `/boot/dtb/` |
| 2 | `TBC` | raw | nvtboot-cpu (TBoot-CPU) binary |
| 3 | `RP1` | raw | nvtboot (TBoot-BPMP) binary |
| 4 | `EBT` | raw | CBoot (CPU bootloader) binary |
| 5 | `WB0` | raw | Warmboot binary (SC7 resume firmware) |
| 6 | `BPF` | raw | BPMP firmware (SC7 entry firmware) |
| 7 | `TOS` | raw | Trusted OS (Trusty) binary |
| 8 | `EKS` | raw | Encrypted key storage |
| 9 | `LNX` | raw | Kernel Image (backup/alternative boot partition) |
| 10 | `DTB` | raw | Device Tree Blob (backup/alternative) |
| 11 | `RP4` | raw | Recovery partition |
| 12 | `SOS` | raw | Reserved |
| ... | Various | raw | Additional bootloader metadata, BCT copies |

> **Important**: The BCT is stored in a special area **before the first partition** (in the GPT header / pre-partition area). BootROM knows exactly where to find it relative to the start of the SD card.

---

## 6. Partition Map

The SD card partition layout is defined by the configuration file:
```
bootloader/t210ref/cfg/flash_l4t_t210_spi_sd_p3448.xml
```

For the pre-built SD card image (the one you download from NVIDIA), the layout is already baked in. If you're building a custom image, you would modify this XML configuration.

The key partition configuration for the P3450 developer kit:
```xml
<!-- Board: Jetson Nano P3450-0000 -->
<device type="sdcard" instance="3">
    <partition name="APP" type="data">
        <!-- Root filesystem - takes up most of the SD card -->
    </partition>
    <partition name="TBC" type="bootloader">
        <!-- nvtboot-cpu binary -->
    </partition>
    <partition name="EBT" type="bootloader">
        <!-- CBoot binary -->
    </partition>
    <!-- ... other bootloader partitions ... -->
</device>
```

---

## 7. Boot Configuration Table (BCT) Deep Dive

The BCT on T210 is a critical data structure that enables the entire boot chain. Here's a detailed breakdown:

### BCT Layout

| Section | Description |
|---------|-------------|
| **Boot Device Config** | SDMMC interface parameters: clock frequency, bus width (4-bit), voltage |
| **SDRAM Parameters** | LPDDR4 timing tables, training patterns, frequency (1600 MHz for Jetson Nano) |
| **Bootloader Info** | Entry point, load address, size, and hash for nvtboot (MB1) binary |
| **Crypto Hashes** | SHA-256 hashes for integrity verification of bootloader components |
| **Strap Override** | Can override hardware strap settings for boot device selection |
| **Signing Info** | RSA signatures (when secure boot / SBK is enabled) |

### BCT Security

On the Jetson Nano Developer Kit (P3450), secure boot is **not enabled by default**. The BCT contains hash-based integrity checks but not encryption. For production modules (P3448-0002), secure boot can be enabled by burning OEM fuses (SBK key), which causes BootROM to require signed BCT and bootloader binaries.

### How BCT is Created

1. For the **pre-built SD card image**: NVIDIA builds the BCT during image generation. You never touch it.
2. For **custom flash via USB**: `tegraflash.py` computes the BCT from:
   - Board `.conf` file (e.g., `jetson-nano-devkit.conf`)
   - SDRAM configuration files (`.cfg`)
   - Partition layout XML

---

## 8. CBoot Boot Device Selection

CBoot determines how to find the Linux kernel. The selection logic:

1. **Check for `extlinux.conf`** on the boot device (SD card):
   - Path: `/boot/extlinux/extlinux.conf`
   - If found, parse and load kernel/DTB/initrd as specified
2. **Check for kernel in the `LNX` partition** (raw partition boot):
   - If no extlinux.conf is found
3. **Check USB boot**:
   - Look for a bootable USB mass storage device
4. **Check PXE (network boot)**:
   - DHCP → TFTP to fetch kernel

### Key CBoot Environment Variables

CBoot passes boot information via the `${cbootargs}` variable in extlinux.conf:
```
cbootargs=tegraid=21.1.2.0.0 ddr_die=4096M@2048M section=512M ... 
           serial=[MODULE_SERIAL] ... ethaddr=[MAC_ADDR]
```

This variable is expanded by CBoot before the kernel command line is constructed. It includes:
- Tegra chip ID and revision
- DRAM configuration info
- Module serial number
- Ethernet MAC address

---

## 9. Bootloader Update & Redundancy

### No A/B Redundancy on T210

> **Key difference from Orin Nano**: The Orin Nano has full A/B redundant bootloader slots in QSPI-NOR. The Jetson Nano **does NOT have A/B bootloader redundancy**. There is only a single copy of each bootloader component on the SD card.

If a bootloader partition becomes corrupted, the device will fail to boot. Recovery requires re-flashing the SD card from a host PC.

### Updating Bootloaders

On the Jetson Nano, bootloader updates are handled through:
1. **Full SD card re-flash**: Re-write the entire SD card image (most common for devkit users)
2. **Targeted partition update**: Use `dd` to write a new bootloader binary to a specific partition
3. **OTA (Debian packages)**: NVIDIA L4T Debian packages can update bootloader components via `nv_update_engine`

```bash
# Check current L4T version
head -1 /etc/nv_tegra_release

# Example output:
# # R32 (release), REVISION: 7.4, GCID: 33514132, BOARD: t210ref, EABI: aarch64
```

---

## 10. Preparing the Micro SD Card Image

### Method 1 — Pre-built SD Card Image (Recommended for Beginners)

This is the simplest method. NVIDIA provides a ready-to-flash SD card image.

1. **Download the image** from NVIDIA:
   - URL: https://developer.nvidia.com/jetson-nano-sd-card-image
   - File: `jetson-nano-jp461-sd-card-image.zip` (~6.2 GB compressed)
   - JetPack version: **4.6.4** (L4T R32.7.4) — this is the **final supported version** for Jetson Nano
   - Contains: Ubuntu 18.04, CUDA 10.2, cuDNN 8.2, TensorRT 8.2

2. **Decompress the image**:
   ```bash
   unzip jetson-nano-jp461-sd-card-image.zip
   # Produces: sd-blob-b01.img (or similar, ~14 GB uncompressed)
   ```

3. **Flash to SD card**: See [Section 11 — Flashing with Balena Etcher](#11-flashing-the-sd-card-with-balena-etcher) or use `dd`:
   ```bash
   # Identify your SD card device (BE VERY CAREFUL — wrong device = data loss!)
   lsblk

   # Flash (replace /dev/sdX with your SD card device)
   sudo dd if=sd-blob-b01.img of=/dev/sdX bs=4M status=progress conv=fsync
   sudo sync
   ```

### Method 2 — Build Custom Image via USB Flash

For advanced users who want to customize the image:

```bash
# On Ubuntu 18.04 host PC:
# 1. Download L4T Driver Package (BSP) and Sample Root Filesystem
wget https://developer.nvidia.com/downloads/embedded/l4t/r32_release_v7.4/t210/jetson-210_linux_r32.7.4_aarch64.tbz2
wget https://developer.nvidia.com/downloads/embedded/l4t/r32_release_v7.4/t210/tegra_linux_sample-root-filesystem_r32.7.4_aarch64.tbz2

# 2. Extract
sudo tar xpf jetson-210_linux_r32.7.4_aarch64.tbz2
cd Linux_for_Tegra/rootfs/
sudo tar xpf ../../tegra_linux_sample-root-filesystem_r32.7.4_aarch64.tbz2
cd ..

# 3. Apply NVIDIA binaries to rootfs
sudo ./apply_binaries.sh

# 4. Flash Jetson Nano (device must be in recovery mode via USB):
sudo ./flash.sh jetson-nano-devkit mmcblk0p1
```

---

## 11. Flashing the SD Card with Balena Etcher

**Balena Etcher** is a cross-platform GUI tool for flashing OS images to SD cards and USB drives. It's the recommended method for beginners.

### Installation on Ubuntu 22.04

#### Option A — AppImage (Simplest, No Install Required)

```bash
# 1. Download the AppImage from Balena's website
# Visit: https://etcher.balena.io/
# Or direct download:
wget https://github.com/balena-io/etcher/releases/download/v1.19.25/balenaEtcher-1.19.25-x64.AppImage

# 2. Make it executable
chmod +x balenaEtcher-*.AppImage

# 3. Run it
./balenaEtcher-*.AppImage
```

> **Note**: If the AppImage doesn't launch, you may need to install FUSE:
> ```bash
> sudo apt install libfuse2
> ```

#### Option B — Debian Package (APT Repository)

```bash
# 1. Add Balena's GPG key and repository
curl -1sLf 'https://dl.cloudsmith.io/public/balena/etcher/setup.deb.sh' | sudo -E bash

# 2. Install Etcher
sudo apt update
sudo apt install balena-etcher-electron
```

### Flashing Step-by-Step

1. **Insert your micro SD card** into your host PC (via USB adapter or built-in reader)

2. **Launch Balena Etcher**

3. **Step 1 — "Flash from file"**:
   - Click "Flash from file"
   - Navigate to and select the downloaded image file:
     - `sd-blob-b01.img` (if unzipped)
     - Or `jetson-nano-jp461-sd-card-image.zip` (Etcher can flash directly from `.zip` — no need to unzip!)

4. **Step 2 — "Select target"**:
   - Click "Select target"
   - Choose your SD card device (e.g., `/dev/sdb` or `Generic STORAGE DEVICE - 63.9 GB`)
   - ⚠️ **DOUBLE-CHECK** you selected the correct device! Etcher will overwrite it completely.

5. **Step 3 — "Flash!"**:
   - Click "Flash!"
   - Enter your sudo password when prompted
   - Wait for the flashing process to complete (~10–20 minutes depending on SD card speed)
   - Etcher will automatically **verify** the written data after flashing

6. **Eject the SD card** safely:
   ```bash
   sudo eject /dev/sdX
   ```

### Verifying the Flash

After flashing, you can verify the SD card was written correctly:
```bash
# Check the partition table
sudo fdisk -l /dev/sdX

# You should see multiple partitions:
# /dev/sdX1  - APP partition (ext4, large)
# /dev/sdX2  - TBC partition
# /dev/sdX3  - RP1 partition
# ... etc
```

---

## 12. First Boot — OEM Config

1. **Insert the flashed micro SD card** into the Jetson Nano's micro SD slot (underneath the module)
2. **Connect**:
   - HDMI display
   - USB keyboard and mouse
   - Ethernet cable (recommended for initial setup)
   - Micro-USB power supply (5V/2A minimum) **OR** barrel jack power supply (5V/4A, requires J48 jumper)
3. **Power on**: The device boots automatically when power is connected
4. **Wait for the NVIDIA logo** to appear on screen (this confirms CBoot is running and display is initialized)
5. **OEM Config wizard** appears — configure:
   - System language
   - Keyboard layout
   - Time zone
   - User account name and password
   - Hostname
   - APP partition resize (extends the root filesystem to fill the entire SD card)
   - Network configuration (if Ethernet is connected, DHCP runs automatically)
6. **Reboot** — system boots into the Ubuntu 18.04 desktop (LXDE)

### First Login Commands

```bash
# Verify you're running L4T R32.7.4
head -1 /etc/nv_tegra_release
# Expected: # R32 (release), REVISION: 7.4

# Check JetPack version
sudo apt-cache show nvidia-jetpack | grep Version
# Expected: Version: 4.6.4-b39

# Check CUDA version
nvcc --version
# Expected: CUDA 10.2

# Check available DRAM
free -h
# Expected: ~3.9 GB total (4 GB minus firmware carveouts)

# Check CPU info
lscpu
# Expected: 4× Cortex-A57

# Check GPU
cat /sys/devices/gpu.0/device/type
# Expected: GP10B (Maxwell architecture)

# Check SD card device
lsblk
# Expected: mmcblk0 with partition mmcblk0p1 (APP)

# Check power mode
sudo nvpmodel -q
# Expected: NV Power Mode: MAXN (ID: 0)
```

---

## 13. Useful Commands & Debugging

### Boot Log / Debug UART

The Jetson Nano outputs boot logs on the **debug UART** (serial console) accessible via the J44 header on the carrier board:

| Pin | Signal | Description |
|-----|--------|-------------|
| J44 Pin 2 | UART2_TX | Debug serial TX (3.3V) |
| J44 Pin 3 | UART2_RX | Debug serial RX (3.3V) |
| J44 Pin 6 | GND | Ground |

**Serial settings**: 115200 baud, 8N1

Connect a USB-to-UART adapter (3.3V level!) and use:
```bash
# On host PC
sudo screen /dev/ttyUSB0 115200
# or
sudo minicom -D /dev/ttyUSB0 -b 115200
```

### Checking Boot Stage Versions

```bash
# Check bootloader version (CBoot)
cat /proc/device-tree/nvidia,boardids

# Check full L4T version
cat /etc/nv_tegra_release

# Check kernel version
uname -r
# Expected: 4.9.337-tegra

# View kernel boot log
dmesg | head -50

# View boot messages with timestamps
dmesg -T | grep -i "tegra\|sdmmc\|mmc\|boot"
```

### Recovery Mode (Force Recovery)

If the Jetson Nano won't boot, you can enter **Force Recovery Mode** to re-flash via USB:

1. **Short the FC REC pins** (J40 header pins on the carrier board) — hold a jumper wire between the two FC REC pins
2. While holding the jumper, **connect power** (micro-USB or barrel jack)
3. Wait 2 seconds, then **release** the jumper
4. On the host PC, verify the device is detected:
   ```bash
   lsusb | grep NVIDIA
   # Expected: "NVidia Corp." in the output (USB VID: 0955)
   ```
5. Flash using `tegraflash.py` or `flash.sh` from the L4T BSP:
   ```bash
   sudo ./flash.sh jetson-nano-devkit mmcblk0p1
   ```

### Common Boot Issues

| Symptom | Likely Cause | Solution |
|---------|-------------|----------|
| No display output at all | Corrupt BCT or nvtboot on SD card | Re-flash the SD card |
| NVIDIA logo appears, then black screen | Kernel panic or rootfs corruption | Connect serial console, check `dmesg` |
| Stuck at "NVIDIA" logo | CBoot can't find extlinux.conf | Verify `/boot/extlinux/extlinux.conf` exists and is correct |
| SD card not detected | Bad SD card or incompatible card | Try a different UHS-I compatible card (32–256 GB) |
| Very slow boot | SD card is slow (Class 4/6) | Use a UHS-I U1/U3 or A1/A2 rated card |
| Boot loop | Corrupted rootfs | Re-flash, or mount SD on host and repair with `fsck` |

---

## 14. Key Differences: Jetson Nano (T210) vs Orin Nano (T234)

| Feature | Jetson Nano (P3450) | Orin Nano (P3767/P3768) |
|---------|--------------------|-----------------------|
| **SoC** | Tegra T210 (Tegra X1) | Tegra T234 |
| **CPU** | 4× Cortex-A57 | 6× Cortex-A78AE |
| **GPU** | 128-core Maxwell | 1024-core Ampere |
| **DRAM** | 4 GB LPDDR4 | 4/8 GB LPDDR5 |
| **Boot processor** | AVP/BPMP (ARM7TDMI) | BPMP (Cortex-R5) |
| **Security controller** | ❌ None (BootROM only) | ✔ PSC (Cortex-R5, HW root of trust) |
| **Boot firmware storage** | **SD card only** (no QSPI) | **QSPI-NOR flash** (64 MB on-module) |
| **OS Bootloader** | **CBoot** (LK-based) | **UEFI** (EDK2-based) |
| **A/B bootloader slots** | ❌ No | ✔ Yes (in QSPI-NOR) |
| **Boot config format** | extlinux.conf (parsed by CBoot) | extlinux.conf (parsed by L4TLauncher via UEFI) |
| **Root device** | `/dev/mmcblk0p1` | `/dev/mmcblk1p1` |
| **JetPack (max)** | 4.6.4 (L4T R32.7.4) | 6.x (L4T R36.x) |
| **Ubuntu version** | 18.04 | 22.04 |
| **Kernel** | 4.9.x | 5.15.x |
| **CUDA (max)** | 10.2 | 12.x |
| **Boot stages** | BootROM → BCT → nvtboot → nvtboot-cpu → TOS → CBoot → Kernel | PSCROM → BootROM → MB1 → MB2 → UEFI → L4TLauncher → Kernel |
| **DRAM init by** | nvtboot (MB1) on ARM7TDMI | MB1 on Cortex-R5 |
| **Processor handoff** | ARM7TDMI → Cortex-A57 | Cortex-R5 → Cortex-A78AE |

---

## 15. References

- **Jetson Nano Developer Kit Getting Started**: https://developer.nvidia.com/embedded/learn/get-started-jetson-nano-devkit
- **L4T R32.7.4 Developer Guide**: https://docs.nvidia.com/jetson/archives/l4t-archived/l4t-3274/index.html
- **L4T R32.7.5 Developer Guide (latest R32)**: https://docs.nvidia.com/jetson/archives/l4t-archived/l4t-3275/index.html
- **Jetson Nano SD Card Image Download**: https://developer.nvidia.com/jetson-nano-sd-card-image
- **Jetson Download Center**: https://developer.nvidia.com/embedded/downloads
- **Balena Etcher**: https://etcher.balena.io/
- **NVIDIA Developer Forums (Jetson Nano)**: https://forums.developer.nvidia.com/c/agx-autonomous-machines/jetson-embedded-systems/jetson-nano/76
- **Jetson Nano Module Datasheet**: https://developer.nvidia.com/embedded/downloads#?search=Jetson%20Nano%20Data%20Sheet
- **CBoot Source Code**: Included in the L4T BSP package under `bootloader/cboot_src_t210.tbz2`

---

> **End of Guide**
>
> This guide covers the Jetson Nano P3450-0000 Developer Kit with JetPack 4.6.4 (L4T R32.7.4).
> JetPack 4.6.4 is the **final supported JetPack version** for the Jetson Nano platform.
> NVIDIA has ended active development on the T210 platform; no further JetPack releases are expected.

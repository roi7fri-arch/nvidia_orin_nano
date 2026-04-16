# Orin Nano Boot Optimization — Project Continuation Guide

## Hardware
- **Module**: NVIDIA Orin Nano Developer Kit — P3767-0005 (8GB) + P3768 carrier board
- **Storage**: 320GB NVMe SSD (nvme0n1)  
- **Current OS**: Ubuntu (JetPack 6 / L4T R36.5) on NVMe, installed by colleague — **working, boots in ~45 sec**

## Ultimate Goal
**Reduce boot time from ~45 seconds to ~2 seconds** (power-on to application).

## BSP Setup on Host
- **L4T BSP R36.5 (JetPack 6)** — download from NVIDIA and extract
- After extraction, the BSP root is at `Linux_for_Tegra/`
- Setup steps already done on old PC (redo on new PC):
  ```bash
  cd Linux_for_Tegra
  sudo ./apply_binaries.sh
  # rootfs must be populated (see flash_guide_orin_nano_devkit_nvme.md)
  ```
- **Required host packages**: `device-tree-compiler`, `gcc`, `sshpass`, `abootimg`, `nfs-kernel-server`
- **Board config**: `jetson-orin-nano-devkit.conf` → sources `p3767.conf.common`

## Flash Command (NVMe)
```bash
cd Linux_for_Tegra
sudo bash ./tools/kernel_flash/l4t_initrd_flash.sh \
  --external-device nvme0n1p1 \
  -c tools/kernel_flash/flash_l4t_t234_nvme.xml \
  -p "-c bootloader/generic/cfg/flash_t234_qspi.xml" \
  --showlogs --network usb0 \
  jetson-orin-nano-devkit nvme0n1p1
```
**The Orin Nano must be in recovery mode** (hold recovery button → power on → release).
USB connection: host USB-A → devkit micro-USB (recovery port).

## Why We Moved to a Different Computer
The old host PC had USB data transfer issues — `tegrarcm_v2` would hang during initial USB communication. `lsusb -v` would also hang on the NVIDIA recovery device. This is a host-side USB problem, not a devkit issue.

---

## What's In This Repository

### Documentation
| File | Description |
|------|-------------|
| `boot_sequence_guide_orin_nano_p3767.md` | Full boot sequence guide (BootROM → MB1 → MB2 → UEFI → kernel), annotated with which processor runs each stage and what memory/storage is used |
| `boot_sequence_guide_jetson_nano_p3450.md` | Boot sequence for original Jetson Nano (reference only) |
| `flash_guide_orin_nano_devkit_nvme.md` | Step-by-step flash guide for NVMe SSD |

### customize/ — BCT Configuration Workspace
All MB1-BCT and MB2-BCT device tree source files copied here for editing.

#### File Types
- **`tegra234-*.dts` / `tegra234-*.dtsi`** — Original source files (editable)
- **`*-MERGED.dts`** — Single self-contained DTS files (all #includes resolved). These can be directly compiled to DTB with `dtc`. **Best for reading/understanding the full config.**
- **`*-FULL.dts`** — cpp-only preprocessed reference (has comment headers)
- **`*-preprocessed.dts`** — Intermediate cpp output (used to generate MERGED)
- **`output/*.dtb`** — Compiled binary blobs
- **`build_bct.sh`** — Build script that compiles everything

#### MB1-BCT Files (17 source files in `customize/mb1-bct/`)
These configure **MB1** (runs on BPMP-FW-Lite processor):

| Source File | Board Config Variable | What It Controls |
|---|---|---|
| `tegra234-mb1-bct-misc-p3767-0000.dts` | MISC_CONFIG | **Memory carveouts, log_level, DRAM settings** ← KEY for boot time |
| `tegra234-mb1-bct-device-p3767-0000.dts` | DEVICE_CONFIG | SDMMC/QSPI boot device params |
| `tegra234-mb1-bct-pmic-p3767-0000-a02.dts` | PMIC_CONFIG | Power rail sequencing |
| `tegra234-mb1-bct-prod-p3767-0000.dts` | PROD_CONFIG | Fuse prod overrides |
| `tegra234-mb1-bct-cprod-p3767-0000.dts` | DEVICEPROD_CONFIG | Customer prod settings |
| `tegra234-mb1-bct-reset-p3767-0000.dts` | BOOTROM_CONFIG | Reset/bootrom config |
| `tegra234-mb1-bct-ratchet-p3767-0000.dts` | MINRATCHET_CONFIG | Anti-rollback counters |
| `tegra234-mb1-bct-gpioint-p3767-0000.dts` | GPIOINT_CONFIG | GPIO interrupt routing |
| `tegra234-mb1-bct-pinmux-p3767-dp-a03.dtsi` | PINMUX_CONFIG | Pad mux configuration |
| `tegra234-mb1-bct-padvoltage-p3767-dp-a03.dtsi` | PMC_CONFIG | Pad voltage levels |
| `tegra234-mb1-bct-uphylane-si.dtsi` | UPHYLANE_CONFIG | UPHY lane mapping (PCIe/USB3) |

Include files (in same directory): `tegra234-mb1-bct-misc-common.dtsi`, `tegra234-mb1-bct-carveout-common.dtsi`, `tegra234-mb1-bct-carveout-l4t.dtsi`, `tegra234-mb1-bct-disable-fsi-carveouts.dtsi`, `tegra234-mb1-bct-device-common.dtsi`, `tegrabl_carveout_id.h`

#### MB2-BCT Files (6 source files in `customize/mb2-bct/`)
These configure **MB2** (runs on CCPLEX/Denver):

| Source File | Board Config Variable | What It Controls |
|---|---|---|
| `tegra234-mb2-bct-misc-p3767-0000.dts` | MB2_BCT | **FW enables, aux processors, watchdog** ← KEY for boot time |
| `tegra234-mb2-bct-scr-p3767-0000.dts` | SCR_CONFIG | Security config registers, firewall rules (46K lines!) |

Include files: `tegra234-mb2-bct-common.dtsi`, `tegra234-chip.dtsi`, `tegra234-firewall-config-base.dtsi`, `tegra234-mb2-bct-scr-p3701-0000-override.dts`

---

## How to Build BCT Blobs

### Quick way (build script):
```bash
cd customize
./build_bct.sh              # Build all DTBs + regenerate reference files
./build_bct.sh --preprocess # Only regenerate FULL reference files
./build_bct.sh --clean      # Remove generated files
```

### Manual way (your preferred gcc→dtc approach):
```bash
# Step 1: Preprocess (resolve #includes) — MUST use -DIN_DTS_CONTEXT (not -D__DTS__)
gcc -I mb1-bct -E -nostdinc -undef -DIN_DTS_CONTEXT -x assembler-with-cpp \
    -o preprocessed.dts  mb1-bct/tegra234-mb1-bct-misc-p3767-0000.dts

# Step 2: Normalize to clean single-file DTS
dtc -I dts -O dts -o merged.dts  preprocessed.dts

# Step 3: Compile to DTB blob
dtc -I dts -O dtb -o output.dtb  merged.dts
```
**IMPORTANT**: Use `-DIN_DTS_CONTEXT` not `-D__DTS__`. The NVIDIA header `tegrabl_carveout_id.h` uses `#if !defined(IN_DTS_CONTEXT)` to guard C struct definitions that `dtc` can't parse.

### How tegraflash.py does it internally:
The exact same two-step process:
1. `cpp -nostdinc -x assembler-with-cpp -D IN_DTS_CONTEXT -I bootloader/ -I bootloader/generic/BCT/ input.dts output_cpp.dts`
2. `dtc -I dts -O dtb -o output.dtb output_cpp.dts`

Source: `Linux_for_Tegra/bootloader/tegraflash_impl_t234.py` lines 3787-3825 (`run_cpp_tool` and `run_dtc_tool` methods)

---

## Boot Time Optimization — What We Know So Far

### Where To Copy Modified Files Back to BSP
After editing files in `customize/`, copy them back to BSP before flashing:
```bash
BSP=<path-to>/Linux_for_Tegra

# MB1-BCT: top-level DTS files go to bootloader/generic/BCT/
cp customize/mb1-bct/tegra234-mb1-bct-*.dts  $BSP/bootloader/generic/BCT/
cp customize/mb1-bct/tegra234-mb1-bct-*.dtsi $BSP/bootloader/generic/BCT/
# MB1-BCT: common/include files go to bootloader/
cp customize/mb1-bct/tegra234-mb1-bct-*-common.dtsi $BSP/bootloader/
cp customize/mb1-bct/tegra234-mb1-bct-carveout-*.dtsi $BSP/bootloader/
cp customize/mb1-bct/tegra234-mb1-bct-disable-*.dtsi $BSP/bootloader/
cp customize/mb1-bct/tegrabl_carveout_id.h $BSP/bootloader/

# MB2-BCT: top-level DTS
cp customize/mb2-bct/tegra234-mb2-bct-misc-p3767-0000.dts $BSP/bootloader/generic/BCT/
cp customize/mb2-bct/tegra234-mb2-bct-scr-p3767-0000.dts  $BSP/bootloader/generic/BCT/
# MB2-BCT: common/include files
cp customize/mb2-bct/tegra234-mb2-bct-common.dtsi $BSP/bootloader/
cp customize/mb2-bct/tegra234-chip.dtsi $BSP/bootloader/
cp customize/mb2-bct/tegra234-mb2-bct-scr-p3701-0000-override.dts $BSP/bootloader/
```

### MB1 & MB2 — Closed Source, Config Only
- MB1 and MB2 **binaries are closed-source** — you CANNOT rebuild them from source
- You can ONLY configure their behavior via BCT DTS files (what's in this repo)
- The binaries themselves are: `mb1_t234_prod.bin`, `mb2_t234.bin` in `bootloader/`

### UEFI — Open Source, Fully Buildable
- UEFI (TianoCore EDK2) **IS open source**: https://github.com/NVIDIA/edk2-nvidia
- Source: `edk2-nvidia` repo. Contains a `miniUEFI` variant for fast boot
- Key UEFI config overlay: `Linux_for_Tegra/bootloader/L4TConfiguration.dtbo`
  - `QuickBootEnabled` = `[00]` (DISABLED by default) — **enable this for faster UEFI**
  - `DefaultBootPriority` = `"usb,nvme,emmc,sd,ufs"` — **put nvme first**

### Key Parameters for Boot Time Reduction

#### MB1-BCT (in tegra234-mb1-bct-misc-common.dtsi):
```
log_level = <4>;   ← set to <0> to disable MB1 UART logging
```
There's also a `#ifdef DISABLE_UART_MB1_MB2` guard.

#### MB2-BCT (in tegra234-mb2-bct-common.dtsi):
```
enable_combined_uart = <1>;   ← set <0> to skip UART init
enable_xusb_fw = <1>;         ← set <0> if no USB needed at boot
enable_pva_fw = <1>;           ← set <0> if no PVA/DLA needed at boot
enable_eks = <1>;              ← encryption key service, depends on needs
ccplex_wdt_period = <24>;     ← watchdog timeout
```
Aux processors (SPE, SCE, RCE, DCE, APE, FSI) can be disabled via `auxp_controls@N` nodes.

#### UEFI:
- Enable `QuickBootEnabled` in L4TConfiguration.dtbo
- Change `DefaultBootPriority` to `"nvme"` only
- Build miniUEFI variant from edk2-nvidia for minimal UEFI

### Optimization Strategy — CHOSEN APPROACH: UEFI Kernel Trampoline

**Decision**: Replace the full UEFI + L4TLauncher boot path with a **custom minimal UEFI application** 
that acts as a **kernel trampoline** — it receives the MB2 handoff (UEFI protocol), then immediately 
loads the Linux kernel + DTB from a known QSPI/GPT partition and jumps to the kernel entry point.

MB2 is closed-source and **requires** a valid UEFI PE/COFF binary in the `cpu-bootloader` partition. 
We cannot bypass UEFI entirely, but we can replace `uefi_jetson.bin` with a minimal EFI app that:
1. Takes the UEFI handoff from MB2 (HOB list, boot services)
2. Reads kernel Image + DTB from dedicated partitions (no filesystem mount needed)
3. Sets up ARM64 boot requirements (MMU state, device tree pointer, kernel args)
4. Jumps directly to the kernel entry point
5. Skips everything else: no display init, no USB enum, no boot menu, no ExtLinux parsing

#### Boot Log Profiling — DONE ✅
UART boot log captured (`boot_log.txt`). Full analysis in `boot_time_analysis.md`.
Stage navigation guide in `boot_log_guide.md`.

**Measured boot time: ~24 seconds** (power-on to login prompt)

| Stage | Duration | % | Optimization |
|-------|----------|---|-------------|
| MB1 | 2.0s | 8% | Disable UART log, reduce carveouts |
| MB2 | 1.5s | 6% | Disable unused FW (DCE, APE, XUSB, PVA, RCE) |
| BL31 + OP-TEE | 0.5s | 2% | Fixed (required) |
| UEFI + L4TLauncher | **4.5s** | **19%** | **→ Replace with kernel trampoline** |
| Kernel (to rootfs) | **10.3s** | **43%** | Minimal kernel, built-in PCIe/NVMe, no initrd |
| systemd → login | 4.9s | 20% | Minimal rootfs, simple init |

#### Implementation Phases
1. **Quick BCT wins** — Disable unused MB2 FW, disable UART logging
2. **Build kernel trampoline UEFI app** — ✅ **DONE** — Custom EFI app replacing L4TLauncher
3. **Kernel-in-partition** — Store kernel + DTB in QSPI/GPT partitions
4. **Minimal kernel** — Built-in PCIe/NVMe/ext4, no initrd, strip unused drivers
5. **Minimal rootfs** — Replace Ubuntu + systemd with minimal init

#### Phase 2 Results — Kernel Trampoline UEFI App ✅
**Status**: Built and compiled successfully. Ready for flash testing.

**What was built**:
- **KernelTrampoline.efi** (36KB) replaces **L4TLauncher.efi** (108KB) — 3x smaller
- Minimal UEFI image with stripped defconfig: **2.8MB** (down from 3.2MB stock)
- Build time: 28 seconds (incremental)

**How it works**:
1. Gets A/B boot chain from `BootChainFwCurrent` / `BootChainOsCurrent` UEFI variables
2. Finds `kernel` and `kernel-dtb` GPT partitions via PartitionInfo protocol (supports A_kernel/B_kernel naming)
3. Reads Android-style boot image header → allocates exact size → reads kernel
4. Reads DTB partition, validates FDT header, installs as system config table (4x expanded for overlays)
5. Calls `AndroidBootImgBoot()` which decompresses kernel, sets up ARM64 boot, jumps to entry point
6. **Skipped**: GRUB, extlinux parsing, rootfs validation, encryption, secure boot, boot menu

**What's stripped from UEFI** (via minimal defconfig):
- No Xavier SOC support, no networking stack, no display init, no USB enumeration
- No eMMC/SD/UFS/SATA drivers, no TPM, no SMBIOS, no RTC, no fastboot
- Note: Kconfig auto-dependencies still pull in some extras (USB, networking, shell) — needs FDF surgery for further reduction

**Source files** (in workspace):
- `customize/uefi-build/KernelTrampoline/KernelTrampoline.c` — main app
- `customize/uefi-build/KernelTrampoline/KernelTrampoline.inf` — build config
- `customize/uefi-build/KernelTrampoline/KernelTrampoline.uni` — strings

**Build location**: `/build/nvidia-uefi/` (edkrepo combo `uefi-202405.3`, tag `r36.4.4`)

**Build command**:
```bash
cd /build/nvidia-uefi
sg docker -c "docker run -it --rm -w '\$(pwd)' -v '\${HOME}':'\${HOME}' \
  -e EDK2_DOCKER_USER_HOME='\${HOME}' -v '/build':'/build' \
  'ghcr.io/tianocore/containers/ubuntu-22-dev:latest' \
  bash -c 'source venv/bin/activate && pip install \"setuptools<81\" -q && \
  edk2-nvidia/Platform/NVIDIA/Jetson/build.sh --skip-env-setup'"
```

**Files modified in edk2-nvidia** (relative to `/build/nvidia-uefi/edk2-nvidia/`):
- `Silicon/NVIDIA/Application/KernelTrampoline/` — new app (3 files)
- `Platform/NVIDIA/Jetson/Jetson.defconfig` — replaced with minimal config
- `Platform/NVIDIA/Jetson/PlatformBuild.py` — `GetBootAppName()` → `KernelTrampoline.efi`
- `Platform/NVIDIA/NVIDIA.common.dsc.inc` — added KernelTrampoline.inf
- `Platform/NVIDIA/NVIDIA.fvmain.fdf.inc` — added INF to FV

**Next step**: Flash `uefi_Jetson_RELEASE.bin` to device QSPI and measure boot time via UART

#### UART Console Setup
- **Cable**: FTDI C232HD-DDHSP-0 (3.3V TTL USB cable)
- **Header**: J14 on P3768 carrier board
- **Wiring**: Black=GND→Pin1, Red=RX→Pin2(board TX), Yellow=TX→Pin3(board RX)
- **Baud**: 115200
- **Host credentials**: ubuntu / ubuntu

---

## BSP File Location Reference (on new computer)
After downloading and extracting L4T BSP R36.5, the key paths are:
```
Linux_for_Tegra/
├── bootloader/
│   ├── tegraflash_impl_t234.py        # Flash implementation (has run_cpp_tool, run_dtc_tool)
│   ├── tegraflash.py                   # Main flash script
│   ├── generic/BCT/                    # Top-level BCT DTS files
│   ├── tegra234-mb1-bct-misc-common.dtsi  # MB1 common config (log_level is here!)
│   ├── tegra234-mb2-bct-common.dtsi       # MB2 common config (FW enables here!)
│   ├── mb1_t234_prod.bin               # MB1 binary (closed source)
│   ├── mb2_t234.bin                    # MB2 binary (closed source)
│   ├── uefi_jetson.bin                 # UEFI binary
│   └── L4TConfiguration.dtbo          # UEFI config overlay (QuickBootEnabled)
├── flash.sh                            # Legacy flash script
├── tools/kernel_flash/
│   └── l4t_initrd_flash.sh            # NVMe flash script
├── jetson-orin-nano-devkit.conf        # Board config
└── p3767.conf.common                   # Module config (lists all BCT file variables)
```

## .gitignore Recommendation
```
customize/output/
customize/mb1-bct/*-preprocessed.dts
customize/mb2-bct/*-preprocessed.dts
```
The `*-MERGED.dts` and `*-FULL.dts` files ARE worth committing (they're the readable reference).

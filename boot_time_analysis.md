# Orin Nano Boot Time Analysis Report

> **Date**: 16 April 2026  
> **Hardware**: NVIDIA Orin Nano Developer Kit (P3767-0005 + P3768)  
> **BSP**: L4T R36.4.4 (JetPack 6) — `uefi_jetson.bin` built 2025-06-16  
> **Storage**: 320GB NVMe SSD (Realtek RTS5765DL, `10ec:5765`)  
> **Boot Log**: `boot_log.txt` (captured via UART at 115200 baud, FTDI C232HD)

---

## 1. Executive Summary

**Total boot time: ~24 seconds** (power-on to login prompt)

The boot was captured via UART during a `sudo reboot`. The timestamps below are reconstructed from MB1 `[0000.xxx]` timestamps, MB2 relative positioning, and kernel `[x.xxxxxx]` timestamps.

### Top-Level Timing

| Stage | Absolute Time | Duration | % of Total |
|-------|--------------|----------|------------|
| MB1 (Microboot1) | 0.0s → 2.0s | **2.0s** | 8% |
| MB2 (Microboot2) | 2.0s → 3.5s | **1.5s** | 6% |
| BL31 + OP-TEE | 3.5s → 4.0s | **0.5s** | 2% |
| UEFI + L4TLauncher | 4.0s → 8.5s | **4.5s** | 19% |
| Linux Kernel (to rootfs mount) | 8.5s → 18.8s | **10.3s** | 43% |
| systemd → login prompt | 18.8s → 23.7s | **4.9s** | 20% |
| **TOTAL** | | **~23.7s** | 100% |

> Note: The kernel timestamp `[0.000000]` corresponds to absolute time ~8.5s. Kernel's `[10.3]` = absolute ~18.8s. Login prompt appears at kernel `[15.1]` = absolute ~23.6s.

---

## 2. Detailed Stage Analysis

### 2.1 MB1 — Microboot1 (2.0 seconds)

**Processor**: BPMP (Cortex-R5) | **Memory**: AOTZRAM (SRAM), then SDRAM after init

| Sub-task | Timestamp | Duration | Notes |
|----------|-----------|----------|-------|
| MB1 entry | `[0000.063]` | — | Version 1.4.0.4 |
| HW checks (SE, CRC, crypto) | `[0000.063]` → `[0000.246]` | 0.18s | Security Engine, NVRNG health |
| Boost clocks (NAFLL, PLLC2) | `[0000.246]` → `[0000.293]` | 0.05s | BPMP NAFLL + AXI_CBB |
| UPHY init | `[0000.282]` → `[0000.293]` | 0.01s | HSIO UPHY, GBE skipped |
| Boot device init (QSPI) | `[0000.293]` → `[0000.313]` | 0.02s | Macronix 64MB QSPI |
| Load MEM-BCT | `[0000.316]` → `[0000.416]` | 0.10s | Read + verify from QSPI |
| Carveout allocation | `[0000.419]` → `[0000.709]` | 0.29s | **30 carveouts allocated** |
| **SDRAM init** | **`[0000.943]`** → **`[0000.979]`** | **0.04s** | LPDDR5 type 4, 8GB total |
| DRAM post-init (ECC, alias) | `[0000.982]` → `[0001.023]` | 0.04s | |
| Load MCE | `[0001.032]` → `[0001.107]` | 0.08s | CCPLEX microcode |
| Load BPMP-FW + DTB | `[0001.149]` → `[0001.315]` | 0.17s | ~1MB BPMP-FW + 192KB DTB |
| Load PSC-FW | `[0001.319]` → `[0001.398]` | 0.08s | ~300KB |
| Load NVDEC-FW | `[0001.398]` → `[0001.487]` | 0.09s | ~280KB |
| GPIO, SC7 context save | `[0001.494]` → `[0001.872]` | 0.38s | Multiple binaries loaded |
| **Load MB2** | **`[0001.875]`** → **`[0001.950]`** | **0.08s** | 430KB MB2 binary |
| MB1 finalize | `[0001.957]` → `[0001.999]` | 0.04s | Firewalls, WDT, carveouts |

**Key observations:**
- SDRAM init itself is fast (0.04s) — the prep work (MEM-BCT load, carveout allocation) takes longer
- 30 carveouts are allocated — many for firmware that may not be needed
- Loading 7+ firmware binaries from QSPI takes ~0.7s total
- Pinmux init prints many "skipped" lines — cosmetic, not a real time issue

### 2.2 MB2 — Microboot2 (1.5 seconds)

**Processor**: CCPLEX (Cortex-A78AE) | **Memory**: SDRAM (DRAM)

MB2 does NOT print timestamps, so durations are estimated from message ordering and known behavior.

| Sub-task | Est. Duration | Notes |
|----------|---------------|-------|
| MB2 init + crypto | ~0.1s | SE check, CCPLEX WDT, TZDRAM |
| NVMe device init | ~0.3s | **PCIe link-up + NVMe enumeration** |
| Partition manager | ~0.1s | 60 QSPI + 15 NVMe partitions found |
| **Load aux FW (SPE, RCE, DCE, APE, XUSB, PVA)** | **~0.5s** | **6 firmware blobs, some compressed** |
| Load cpu-bootloader (UEFI) | ~0.3s | 3.6MB, compressed, decompressed to ~3.5MB |
| Load TOS (OP-TEE) | ~0.1s | 4MB secure-os |
| Load EKS + finalize | ~0.1s | Encryption keys, firewalls, audit |

**Key observations:**
- **DCE-FW** (Display Controller Engine) is 5MB compressed → decompressed to **12MB** — largest single blob
- **PVA-FW** is decompressed to ~2.1MB — not needed if no PVA/DLA inference at boot
- **XUSB-FW** is loaded — not needed if USB isn't required during early boot
- **APE-FW** is 2MB — audio processing, unlikely needed at boot
- NVMe init happens here AND again in the kernel — redundant

### 2.3 BL31 + OP-TEE (0.5 seconds)

| Component | Notes |
|-----------|-------|
| ARM Trusted Firmware (BL31) | v2.8, built 2025-06-16 |
| OP-TEE | v4.2, insecure test config warnings |
| fTPM | Not enabled |

**Key observations:**
- OP-TEE prints security warnings — "insecure configuration", "Test OEM keys" — normal for dev builds
- This stage is essentially fixed overhead, not easily optimizable

### 2.4 UEFI + L4TLauncher (4.5 seconds)

| Sub-task | Est. Duration | Notes |
|----------|---------------|-------|
| UEFI early init | ~1.0s | Hardware enumeration, driver dispatch |
| UEFI display init + boot logo | ~1.5s | Many blank lines in UART = display rendering |
| "ESC to enter Setup" wait | ~1.0s | Timeout period for user input |
| System firmware version display | ~0.5s | |
| L4TLauncher: Direct Boot | ~0.5s | ExtLinux config parsing, kernel load |

**Key observations:**
- The UART output shows ~190 blank lines between UEFI banner and system firmware version — this is display initialization and the boot timeout
- L4TLauncher uses "Direct Boot" mode (ExtLinux) — reads `/boot/extlinux/extlinux.conf` from NVMe
- `QuickBootEnabled` is NOT enabled (default disabled) — **easy win**
- Boot timeout is non-zero — **set to 0**

### 2.5 Linux Kernel (10.3 seconds to rootfs mount)

This is the **single largest bottleneck** at 43% of total boot time.

| Sub-task | Kernel Time | Duration | Notes |
|----------|-------------|----------|-------|
| Kernel early init | `[0.000]` → `[0.275]` | 0.28s | CPU init, SMP (6 CPUs), SMMU |
| tegra-bpmp probe | `[0.275]` | — | Triggers deferred probes |
| **Mysterious gap** | **`[0.486]`** → **`[4.805]`** | **4.3s** | initrd unpack → clocksource gap |
| Freeing initrd | `[0.486]` | — | 15MB initrd |
| HID/optee/USB audio | `[4.805]` → `[4.883]` | 0.08s | |
| Kernel modules loading | `[4.883]` → `[5.153]` | 0.27s | GPCDMA, serial, I2C, RTC, XUSB |
| Run /init (initrd) | `[5.154]` | — | initrd's init process |
| USB hub enumeration | `[5.319]` → `[5.763]` | 0.44s | USB 2.0 + USB 3.1 hubs |
| **WiFi PCIe init (14100000)** | **`[9.702]`** → **`[9.830]`** | **0.13s** | Realtek RTL8822CE WiFi card |
| **NVMe PCIe init (14160000)** | **`[9.831]`** → **`[9.959]`** | **0.13s** | PCIe controller 14160000 |
| **NVMe driver init** | **`[9.960]`** → **`[10.173]`** | **0.21s** | 64MB HMB alloc, namespace scan |
| NVMe partition scan | `[10.173]` | — | 15 partitions on nvme0n1 |
| **EXT4 rootfs mount** | **`[10.288]`** | — | Rootfs mounted |
| Switch from initrd | `[10.303]` | — | Pivot to real root |

**Critical finding — the 4.3-second gap (`[0.486]` → `[4.805]`):**
Between `Freeing initrd memory` and `clocksource: tsc`, there's a **4.3-second gap** with no kernel output. This is likely:
1. Kernel deferred probe resolution (waiting for dependencies)
2. nvmap page pool initialization (allocating 952MB = 243,836 pages of zeroed memory!)
3. Potential firmware loading timeouts

**Critical finding — PCIe starts at +9.7s:**
The NVMe SSD is on PCIe controller `14160000`. The kernel doesn't even start PCIe probe until `[9.702]` — nearly 10 seconds into kernel boot. This is because:
1. PCIe depends on tegra-bpmp, which triggers deferred probes
2. USB enumeration happens first and takes ~0.5s
3. There may be probe ordering delays

### 2.6 systemd → Login Prompt (4.9 seconds)

| Sub-task | Kernel Time | Notes |
|----------|-------------|-------|
| systemd start | `[10.340]` | System time adjustment |
| systemd detected arch | `[10.373]` | arm64 |
| Hardware watchdog | `[10.381]` | Tegra186 WDT, 2min timeout |
| Core services start | `[10.615]` → `[10.872]` | Journal, udev, fsck, modules |
| nvmap page pool | `[10.779]` | 952MB page pool allocation |
| nvgpu syncpt init | `[10.842]` | GPU init |
| Started Journal | `[10.872]` | |
| Camera FW (RCE) | `[11.605]` | IVC channels, driver missing warnings |
| WiFi cfg80211 | `[11.733]` | Regulatory database |
| DCE bootstrap | — | Display Controller Engine RPC init |
| USB ethernet (random MAC) | `[14.842]` | USB gadget mode |
| **Login prompt** | **`[15.107]`** | **ubuntu login:** |

---

## 3. Hardware Detected During Boot

| Device | Bus | PCI ID | Description |
|--------|-----|--------|-------------|
| NVMe SSD | PCIe 14160000 (x4) | `10ec:5765` | Realtek RTS5765DL, 320GB, FW CE00A100 |
| WiFi | PCIe 14100000 (x1) | `10ec:c822` | Realtek RTL8822CE WiFi |
| USB Hub (HS) | USB bus 1 | — | High-speed hub, 4 ports |
| USB Hub (SS) | USB bus 2 | — | SuperSpeed+ Gen 2x1 hub, 4 ports |
| QSPI Flash | SPI | — | Macronix 64MB |
| SD Card slot | SDHCI 3400000 | — | Present with CD GPIO |

---

## 4. Firmware Loaded During MB2

| Firmware | Partition | Size (raw) | Decompressed | Purpose | Needed? |
|----------|-----------|-----------|--------------|---------|---------|
| SPE-FW | A_spe-fw | 590KB | — | Safety Processor Engine | Maybe |
| RCE-FW | A_rce-fw | 1MB | — | Camera ISP real-time engine | No (unless camera used) |
| DCE-FW | A_dce-fw | 5MB | **12MB** | Display Controller Engine | No (if headless) |
| APE-FW | A_adsp-fw | 2MB | — | Audio Processing Engine | No (unless audio used) |
| XUSB-FW | A_xusb-fw | 262KB | — | USB controller firmware | No (if USB not needed at boot) |
| PVA-FW | A_pva-fw | 262KB | **2.1MB** | Programmable Vision Accel. | No (unless DLA/PVA inference) |
| BPMP-FW | (MB1 loaded) | 1MB | — | Boot/Power Management | **Required** |
| PSC-FW | (MB1 loaded) | 300KB | — | Platform Security Controller | **Required** |
| TOS (OP-TEE) | A_secure-os | 4MB | — | Trusted OS | **Required** |
| UEFI | A_cpu-bootloader | 3.6MB | 3.5MB | CPU Bootloader | **Required** |

---

## 5. Bottleneck Ranking

| Rank | Bottleneck | Duration | Optimization Approach |
|------|-----------|----------|----------------------|
| **#1** | Kernel: 4.3s mystery gap + PCIe/NVMe late init | **~10s** | Minimal kernel, built-in PCIe/NVMe, eliminate initrd, remove nvmap 952MB pool |
| **#2** | UEFI: hardware enum + timeout + display init | **~4.5s** | QuickBootEnabled, timeout=0, build minimal UEFI without display/USB drivers |
| **#3** | systemd: full Ubuntu service startup | **~4.9s** | Minimal rootfs, replace systemd with simple init, disable unused services |
| **#4** | MB1: carveout alloc + FW loading | **~2.0s** | Reduce carveouts (remove unused CO), cannot change MB1 binary |
| **#5** | MB2: aux FW loading | **~1.5s** | Disable DCE, APE, XUSB, PVA, RCE firmware |
| **#6** | BL31 + OP-TEE | **~0.5s** | Not optimizable (required for security) |

---

## 6. Optimization Recommendations

### Phase 1: Quick Wins (no rebuild, est. savings: 3-4 seconds)

1. **MB2-BCT: Disable unused firmware**
   - `enable_xusb_fw = <0>` — saves ~0.1s
   - `enable_pva_fw = <0>` — saves ~0.2s (decompression)
   - Disable DCE aux processor (`auxp_controls@3`) — saves ~0.3s (12MB decompression!)
   - Disable APE aux processor (`auxp_controls@4`) — saves ~0.1s
   - Disable RCE aux processor (`auxp_controls@0`) — saves ~0.1s

2. **MB1-BCT: Disable UART logging**
   - `log_level = <0>` in `tegra234-mb1-bct-misc-common.dtsi`

3. **UEFI: Enable fast boot**
   - Set `QuickBootEnabled = [01]` in L4TConfiguration.dtbo
   - Set `DefaultBootPriority = "nvme"` only
   - Set boot timeout to 0

### Phase 2: Build Minimal UEFI (est. savings: 2-3 seconds)

4. Build stripped `uefi_jetson.bin` from `edk2-nvidia` without:
   - USB drivers, display drivers, network stack, UEFI shell, SMBIOS
   - Keep: PCIe, NVMe, ext4, L4TLauncher

### Phase 3: Minimal Kernel (est. savings: 5-8 seconds)

5. Custom kernel config:
   - Build PCIe + NVMe + ext4 as **built-in** (not modules)
   - Remove initrd entirely
   - Disable: WiFi, Bluetooth, USB audio, camera (RCE), most network drivers
   - Reduce nvmap page pool from 952MB to minimum needed
   - Add `quiet` to kernel cmdline
   - Investigate the 4.3s gap (likely deferred probe or nvmap)

### Phase 4: Minimal rootfs/init (est. savings: 3-4 seconds)

6. Replace full Ubuntu with minimal rootfs
7. Replace systemd with simple init script
8. Disable unnecessary services (snapd, NetworkManager, etc.)

### Projected Results

| Configuration | Est. Boot Time |
|---------------|---------------|
| Current (stock) | ~24s |
| + Phase 1 (quick wins) | ~20s |
| + Phase 2 (minimal UEFI) | ~17s |
| + Phase 3 (minimal kernel) | ~10s |
| + Phase 4 (minimal rootfs) | ~7s |
| + Kernel-in-QSPI partition | ~5s |
| + EFI stub direct boot | ~3-4s |

To reach **2 seconds** would require additionally eliminating UEFI entirely (custom MB2 payload — not feasible with closed-source MB2) or using suspend-to-RAM (SC7) instead of cold boot.

---

## 7. NVMe SSD Details

```
Vendor: Realtek
Model:  VTPM24CEXI320-0011
Serial: 65962-0003
FW Rev: CE00A100
PCIe:   Controller 14160000 (x4 Gen2)
PCI ID: 10ec:5765
Capacity: 625,142,448 blocks × 512 = ~320GB
Partitions: 15 (GPT)
Host Memory Buffer: 64 MiB allocated by kernel
```

---

## 8. Key Kernel Command Line

```
root=PARTUUID=6f4c16bb-4937-45a1-94b2-9d7b39118542
rw rootwait rootfstype=ext4
mminit_loglevel=4
console=ttyTCU0,115200
firmware_class.path=/etc/firmware
fbcon=map:0
video=efifb:off
console=tty0
```

Notable: `video=efifb:off` is already set (good), `mminit_loglevel=4` could be reduced to 0.

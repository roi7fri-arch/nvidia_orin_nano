# Boot Log Navigation Guide — boot_log.txt

> This file maps every boot stage to exact line numbers in `boot_log.txt`.
> Use this to quickly jump to any part of the boot process.

---

## Quick Reference

| Stage | Start Line | End Line | Key Marker |
|-------|-----------|----------|------------|
| [Pre-boot (reboot cmd)](#pre-boot) | 1 | 16 | `sudo reboot` |
| [MB1 — Microboot1](#mb1--microboot1) | 17 | 435 | `[0000.063] I> MB1 (version:` |
| [MB2 — Microboot2](#mb2--microboot2) | 436 | 887 | `I> MB2 (version:` |
| [BL31 — ARM Trusted Firmware](#bl31--arm-trusted-firmware) | 889 | 891 | `NOTICE:  BL31:` |
| [OP-TEE — Trusted OS](#op-tee--trusted-os) | 892 | 901 | `I/TC: OP-TEE version:` |
| [UEFI — Firmware Init](#uefi--firmware-init) | 902 | 1093 | `Jetson UEFI firmware` |
| [UEFI — Boot Menu](#uefi--boot-menu) | 1094 | 1096 | `ESC   to enter Setup.` |
| [L4TLauncher](#l4tlauncher) | 1097 | 1100 | `L4TLauncher: Attempting Direct Boot` |
| [EFI Stub](#efi-stub) | 1098 | 1106 | `EFI stub: Booting Linux Kernel...` |
| [Linux Kernel — Early Init](#linux-kernel--early-init) | 1107 | 1403 | `Booting Linux on physical CPU` |
| [Linux Kernel — 4.3s Gap](#linux-kernel--43s-gap) | 1404 | 1405 | `Freeing initrd` → `clocksource: tsc` |
| [Linux Kernel — Driver Init](#linux-kernel--driver-init) | 1405 | 1463 | `clocksource: tsc` → `Run /init` |
| [initrd — Init Process](#initrd--init-process) | 1464 | 1550 | `Run /init` → `Switching from initrd` |
| [Linux Kernel — PCIe/NVMe](#linux-kernel--pcienvme) | 1475 | 1548 | `tegra194-pcie` → `nvme0n1:` |
| [Rootfs Mount](#rootfs-mount) | 1549 | 1551 | `EXT4-fs (nvme0n1p1): mounted` |
| [systemd — Init](#systemd--init) | 1552 | 1661 | `systemd[1]: systemd 249` → `login:` |

---

## Detailed Stage Map

### Pre-boot
**Lines 1–16** | Reboot command and shutdown sequence

| Line | Content | Significance |
|------|---------|-------------|
| 1 | `sudo reboot` | User-initiated reboot |
| 7–8 | `nvgpu: ... PMU wait timeout expired` | GPU shutdown timeout (normal) |
| 13 | `reboot: Restarting system` | Kernel initiates reboot |
| 14 | `Shutdown state requested 1` | SoC-level shutdown |
| 15 | `Rebooting system ...` | Power cycle |

---

### MB1 — Microboot1
**Lines 17–435** | Timestamp: `[0000.063]` → `[0001.999]` | Duration: **~2.0 seconds**

#### MB1 Entry & Identification (Lines 17–66)
| Line | Timestamp | Content |
|------|-----------|---------|
| 17 | `[0000.063]` | **MB1 start** — version 1.4.0.4 |
| 18 | `[0000.068]` | Chip: t234-A01-1-Silicon |
| 19 | `[0000.073]` | Boot-mode: Coldboot |
| 20 | `[0000.076]` | Entry timestamp: 0x00000000 |

#### MB1 Security & Init (Lines 24–75)
| Line | Timestamp | Content |
|------|-----------|---------|
| 24 | `[0000.091]` | SE error check |
| 27 | `[0000.104]` | CRC check |
| 30 | `[0000.115]` | Crypto init |
| 33 | `[0000.122]` | NVRNG health check — success |

#### MB1 Fuse/SKU Info (Lines 46–66)
| Line | Timestamp | Content |
|------|-----------|---------|
| 52 | `[0000.200]` | NVENC disabled |
| 55 | `[0000.218]` | BOOTROM_PATCH_VERSION = 7 |
| 60 | `[0000.233]` | **SKU_INFO = 0xd5** (Orin Nano 8GB) |
| 63 | `[0000.241]` | SKU: Prod |

#### MB1 Clock Boost (Lines 64–72)
| Line | Timestamp | Content |
|------|-----------|---------|
| 64 | `[0000.243]` | Task: Boost clocks |
| 67 | `[0000.257]` | BPMP NAFLL lock success |
| 70 | `[0000.269]` | PLLC2 init for AXI_CBB |

#### MB1 UPHY & Boot Device (Lines 73–82)
| Line | Timestamp | Content |
|------|-----------|---------|
| 73 | `[0000.282]` | UPHY init |
| 75 | `[0000.290]` | HSIO UPHY done, GBE skipped |
| 77 | `[0000.297]` | Boot device: QSPI_FLASH instance 0 |
| 80 | `[0000.305]` | **QSPI Flash: Macronix 64MB** |

#### MB1 MEM-BCT & SDRAM (Lines 83–214)
| Line | Timestamp | Content |
|------|-----------|---------|
| 83 | `[0000.316]` | Task: Load membct |
| 99 | `[0000.395]` | MEM-BCT-0 loaded successfully |
| 104 | `[0000.416]` | Task: Carveout allocate |
| 105 | `[0000.419]` | RCM blob carveout skipped |
| 107–143 | `[0000.429]`→`[0000.702]` | **30 carveouts allocated** |
| 144 | `[0000.709]` | NSDRAM range: 0x80000000 → ~7.9GB |
| 207 | `[0000.943]` | **Task: SDRAM init** |
| 208 | `[0000.946]` | MemoryType: 4 (LPDDR5) |
| 213 | `[0000.979]` | **SDRAM initialized!** 8GB total |

#### MB1 Firmware Loading (Lines 226–430)
| Line | Timestamp | Content |
|------|-----------|---------|
| 232 | `[0001.032]` | Load MCE (CCPLEX microcode) |
| 245 | `[0001.107]` | MCE loaded (176KB) |
| 251 | `[0001.149]` | Load BPMP-FW |
| 271 | `[0001.315]` | BPMP-FW + DTB loaded |
| 285 | `[0001.319]` | Load PSC-FW |
| 303 | `[0001.398]` | Load NVDEC-FW |
| 320 | `[0001.487]` | NVDEC loaded |
| 322 | `[0001.494]` | GPIO interrupt map |
| 325 | `[0001.501]` | SC7 context save begins |
| 406 | `[0001.875]` | **Task: Load MB2** |
| 425 | `[0001.950]` | MB2 loaded (430KB) |

#### MB1 Finalize (Lines 426–435)
| Line | Timestamp | Content |
|------|-----------|---------|
| 430 | `[0001.980]` | Disable/Reload WDT |
| 434 | `[0001.995]` | SLCG Global override = 0x0 |
| 435 | `[0001.999]` | **MB1: MSS reconfig completed** (MB1 END) |

---

### MB2 — Microboot2
**Lines 436–887** | Duration: **~1.5 seconds** (no timestamps in MB2)

#### MB2 Entry (Lines 436–458)
| Line | Content |
|------|---------|
| 436 | **MB2 start** — version 0.0.0.0 |
| 437 | Chip: t234-A01-1-Silicon |
| 438 | Boot-mode: Coldboot |
| 440 | Entry timestamp: 0x001ef38b |

#### MB2 NVMe Init (Lines 465–501)
| Line | Content |
|------|---------|
| 465 | Secondary storage: NVME instance 4 |
| 467 | **Initializing nvme controller** |
| 473 | PCIe controller-4 link is up |
| 481 | PCIe devices: NVMe bridge `229c10de` + NVMe `576510ec` |
| 493 | **NVMe serial: 65962-0003, Model: VTPM24CEXI320-0011** |
| 494 | NVMe FW: CE00A100 |
| 495 | Block count: 625,142,448 (320GB) |

#### MB2 Partition Discovery (Lines 502–508)
| Line | Content |
|------|---------|
| 505 | Found **60 partitions in QSPI_FLASH** |
| 506 | Found **15 partitions in NVME** |

#### MB2 Auxiliary Firmware Loading (Lines 509–600)
| Line | Content | Size |
|------|---------|------|
| 511 | Register SPE FW load | 590KB |
| 512 | Register RCE FW load | 1MB |
| 513 | Register DCE FW load | 5MB → **12MB decompressed** |
| 516 | Register APE FW load | 2MB |
| 518 | Register XUSB FW load | 262KB |
| 519 | Register PVA FW load | 262KB → **2.1MB decompressed** |
| 530 | SPE loaded successfully | |
| 537 | RCE loaded successfully | |
| 553 | **DCE decompressed to 12,062,432 bytes** | |
| 560 | APE loading begins | |
| 567 | XUSB loaded successfully | |
| 579 | **PVA decompressed to 2,156,512 bytes** | |
| 580 | PVA loaded successfully | |

#### MB2 SPE/BPMP Init (Lines 601–694)
| Line | Content |
|------|---------|
| 605 | Unhalting SPE |
| 606 | Enabling combined UART |
| 607–615 | SPE early_init: SafeRTOS v8.4 |
| 624–626 | SPE: scheduler started |
| 630 | BPMP init begins |
| 694 | **bpmp: init complete** |

#### MB2 DCE Init (Lines 695–701)
| Line | Content |
|------|---------|
| 695–701 | DCE Admin/Print/RM/SHA Tasks |
| 698 | DCE: FW Boot Complete |

#### MB2 UEFI + TOS Loading (Lines 702–887)
| Line | Content |
|------|---------|
| 702 | Load and authenticate registered FWs |
| 703 | **Loading A_cpu-bootloader** (UEFI) — 3.6MB |
| 716–727 | UEFI decompressed to 3,543,168 bytes |
| 729 | Loading A_secure-os (OP-TEE) — 4MB |
| 740 | UEFI loaded successfully |
| 741 | TOS loaded successfully |
| 751 | Loading A_eks (encryption keys) |
| 887 | **MB2 finished** |

---

### BL31 — ARM Trusted Firmware
**Lines 889–891** | Duration: **< 0.1 seconds**

| Line | Content |
|------|---------|
| 889 | `NOTICE:  BL31: v2.8(release):e12e3fa93` |
| 890 | `NOTICE:  BL31: Built : 08:24:36, Jun 16 2025` |

---

### OP-TEE — Trusted OS
**Lines 892–901** | Duration: **~0.4 seconds**

| Line | Content |
|------|---------|
| 892 | `I/TC: Non-secure external DT found` |
| 893 | **OP-TEE version: 4.2** |
| 894–895 | WARNING: insecure configuration (dev build) |
| 896 | Primary CPU initializing |
| 897 | Test OEM keys warning |
| 898–899 | fTPM not enabled |
| 901 | **Primary CPU switching to normal world boot** |

---

### UEFI — Firmware Init
**Lines 902–1093** | Duration: **~4.0 seconds**

| Line | Content |
|------|---------|
| 902 | **Jetson UEFI firmware (version 36.4.4-gcid-41062509)** |
| 903–1091 | ~190 blank/display lines (display init + boot logo rendering) |
| 1092 | **Jetson System firmware version 36.4.4** displayed |

---

### UEFI — Boot Menu
**Lines 1094–1096** | Duration: **~0.5 seconds** (timeout)

| Line | Content |
|------|---------|
| 1094 | `ESC   to enter Setup.` |
| 1095 | `F11   to enter Boot Manager Menu.` |
| 1096 | `Enter to continue boot.` |

---

### L4TLauncher
**Lines 1097–1100** | Duration: **< 0.5 seconds**

| Line | Content |
|------|---------|
| 1097 | `......L4TLauncher: Attempting Direct Boot` |
| 1098 | `EFI stub: Booting Linux Kernel...` |
| 1099 | `EFI stub: Using DTB from configuration table` |
| 1100 | `EFI stub: Loaded initrd from LINUX_EFI_INITRD_MEDIA_GUID device path` |

---

### EFI Stub
**Lines 1101–1106** | Duration: **< 0.1 seconds**

| Line | Content |
|------|---------|
| 1101 | `EFI stub: Exiting boot services...` |
| 1103 | OP-TEE re-init messages |
| 1106 | (transition to kernel) |

---

### Linux Kernel — Early Init
**Lines 1107–1403** | Kernel time: `[0.000]` → `[0.275]` | Duration: **0.3 seconds**

| Line | Kernel Time | Content |
|------|-------------|---------|
| 1107 | `[0.000000]` | **Booting Linux on physical CPU 0x0** |
| 1108 | `[0.000000]` | Linux version 5.15.148-tegra |
| 1109 | `[0.000000]` | Machine model: NVIDIA Jetson Orin Nano Developer Kit |
| 1115 | `[0.000000]` | **8GB RAM** (7517MB available, 353MB reserved) |
| 1131 | `[0.000000]` | **Kernel command line** (root=PARTUUID=...) |
| 1165–1170 | `[0.005]` | **6 CPUs brought up** (SMP) |
| 1182 | `[0.052]` | devtmpfs initialized |
| 1196 | `[0.101]` | Serial: AMBA PL011 UART driver |
| 1198 | `[0.115]` | platform bpmp: Fixing cyclic dependency |
| 1403 | `[0.275]` | tegra-bpmp firmware loaded |

---

### Linux Kernel — 4.3s Gap (THE BIG BOTTLENECK)
**Lines 1404–1405** | Kernel time: `[0.486]` → `[4.805]` | Duration: **4.3 seconds**

| Line | Kernel Time | Content |
|------|-------------|---------|
| 1404 | `[0.486]` | **Freeing initrd memory: 15492K** |
| 1405 | `[4.805]` | **clocksource: tsc** ← 4.3 seconds later! |

**This 4.3-second gap has NO kernel output.** Likely causes:
- nvmap page pool zero-fill (952MB)
- Deferred probe resolution
- Firmware loading timeouts

---

### Linux Kernel — Driver Init
**Lines 1405–1463** | Kernel time: `[4.805]` → `[5.153]` | Duration: **0.35 seconds**

| Line | Kernel Time | Content |
|------|-------------|---------|
| 1408 | `[4.805]` | HID raw events driver |
| 1413 | `[4.872]` | optee: dynamic shared memory enabled |
| 1424 | `[4.922]` | tegra-gpcdma DMA controller |
| 1428 | `[4.928]` | Serial: ttyTHS1, ttyTHS2 |
| 1430 | `[4.930]` | Tegra RTC |
| 1438 | `[4.964]` | cpufreq: CPU4 frequency correction |
| 1440 | `[4.968]` | **tegra-xusb USB controller** init |
| 1442 | `[4.984]` | XUSB firmware loaded (2023-02-10) |
| 1459 | `[5.104]` | SDHCI controller (SD card slot) |
| 1462 | `[5.153]` | Freeing unused kernel memory: 7680K |

---

### initrd — Init Process
**Lines 1464–1550** | Kernel time: `[5.154]` → `[10.303]` | Duration: **5.1 seconds**

| Line | Kernel Time | Content |
|------|-------------|---------|
| 1464 | `[5.154]` | **Run /init as init process** (initrd init) |
| 1465 | `[5.170]` | Checking overlayfs setting |
| 1467 | `[5.188]` | Root device found: PARTUUID=... |
| 1468 | `[5.319]` | USB high-speed device number 2 |
| 1471 | `[5.608]` | USB SuperSpeed+ Gen 2x1 device |
| 1474 | `[5.763]` | USB full-speed device number 3 |

---

### Linux Kernel — PCIe/NVMe (MAJOR BOTTLENECK)
**Lines 1475–1548** | Kernel time: `[9.702]` → `[10.173]` | Duration: **0.47 seconds**

(But note: PCIe doesn't START until `[9.702]` — that's 4+ seconds after USB init!)

#### WiFi PCIe Controller (14100000)
| Line | Kernel Time | Content |
|------|-------------|---------|
| 1475 | `[9.702]` | **tegra194-pcie 14100000** — WiFi PCIe controller |
| 1484 | `[9.811]` | WiFi PCIe: Link up |
| 1493 | `[9.816]` | WiFi: Realtek RTL8822CE (`10ec:c822`) |

#### NVMe PCIe Controller (14160000)
| Line | Kernel Time | Content |
|------|-------------|---------|
| 1508 | `[9.831]` | **tegra194-pcie 14160000** — NVMe PCIe controller |
| 1515 | `[9.939]` | NVMe PCIe: Link up |
| 1536 | `[9.960]` | nvme nvme0: pci function 0004:01:00.0 |
| 1545 | `[10.100]` | nvme nvme0: allocated 64 MiB host memory buffer |
| 1546 | `[10.137]` | nvme nvme0: 4/0/0 default/read/poll queues |
| 1548 | `[10.173]` | **nvme0n1: p1 p2 p3 ... p15** (partition scan) |

#### Third PCIe Controller (141e0000) — started but no device
| Line | Kernel Time | Content |
|------|-------------|---------|
| 1538 | `[9.960]` | tegra194-pcie 141e0000 — third controller |

---

### Rootfs Mount
**Lines 1549–1551** | Kernel time: `[10.288]` → `[10.303]`

| Line | Kernel Time | Content |
|------|-------------|---------|
| 1549 | `[10.288]` | **EXT4-fs (nvme0n1p1): mounted filesystem** |
| 1550 | `[10.295]` | Rootfs mounted over PARTUUID=... |
| 1551 | `[10.303]` | **Switching from initrd to actual rootfs** |

---

### systemd — Init
**Lines 1552–1661** | Kernel time: `[10.340]` → `[15.107]` | Duration: **~4.8 seconds**

| Line | Kernel Time | Content |
|------|-------------|---------|
| 1552 | `[10.341]` | systemd: System time before build time, advancing |
| 1556 | `[10.373]` | **systemd 249.11** running in system mode |
| 1557 | `[10.373]` | Detected architecture arm64 |
| 1559 | `[10.381]` | Hardware watchdog: Tegra186 WDT (2min) |
| 1563 | `[10.615]` | Queued start job for Graphical Interface |
| 1568 | `[10.619]` | Reached target: Slice Units |
| 1580 | `[10.631]` | Mounting Huge Pages, POSIX MQ, Debug FS, Trace FS |
| 1585 | `[10.695]` | Starting Set console keyboard layout |
| 1600 | `[10.760]` | Started Nameserver information manager |
| 1602 | `[10.763]` | Starting Load Kernel Modules |
| 1605 | `[10.771]` | nvsciipc module loaded |
| 1607 | `[10.779]` | **nvmap page pool: 243,836 pages (952 MB)** |
| 1635 | `[10.872]` | Started Journal Service |
| 1636 | `[10.984]` | systemd-journald: flush runtime journal |
| 1646 | `[11.733]` | cfg80211: WiFi regulatory database loaded |
| 1654 | `[14.842]` | USB ethernet: random MAC address |
| 1661 | — | **`ubuntu login:`** (BOOT COMPLETE) |

---

## Timeline Visualization

```
Time (seconds)
0         5         10        15        20        25
|---------|---------|---------|---------|---------|
[== MB1 ==]                                         0.0 - 2.0s
          [MB2]                                      2.0 - 3.5s
            [BL]                                     3.5 - 4.0s
            [=== UEFI ===]                           4.0 - 8.5s
                          [====== KERNEL ======]     8.5 - 18.8s
                          gap  PCIe NVMe mount
                                              [sys] 18.8 - 23.7s
                                                  |
                                            LOGIN PROMPT
```

# Orin Nano Developer Kit — Flash JetPack 6 to NVMe SSD (Command Line)

> **Device**: Orin Nano Developer Kit (P3767 module + P3768 carrier)
> **Target**: 320 GB NVMe SSD
> **Host**: Ubuntu 22.04 x86_64
> **Method**: Manual L4T `flash.sh` (command line)

---

## Prerequisites Checklist

- [ ] Orin Nano Developer Kit with NVMe SSD installed (M.2 slot under the carrier)
- [ ] Micro SD card slot **empty** (remove any SD card)
- [ ] USB-C cable connecting host PC ↔ devkit USB-C port (next to 40-pin header)
- [ ] HDMI display connected
- [ ] USB keyboard + mouse connected
- [ ] Ethernet cable connected (recommended)
- [ ] DC power supply ready (**not plugged in yet**)
- [ ] Ubuntu 22.04 x86_64 host PC with ~50 GB free disk space

---

## Step 1 — Install Required Packages on Host PC

```bash
sudo apt update
sudo apt install -y \
    build-essential \
    python3 \
    python3-pip \
    libxml2-utils \
    device-tree-compiler \
    abootimg \
    sshpass \
    nfs-kernel-server \
    qemu-user-static \
    binfmt-support \
    libusb-1.0-0-dev \
    lz4 \
    openssh-client \
    dosfstools \
    uuid-runtime
```

---

## Step 2 — Download L4T BSP and Root Filesystem

Go to a working directory with enough space (~50 GB):

```bash
mkdir -p ~/nvidia/jetpack6
cd ~/nvidia/jetpack6
```

Download the two required packages from NVIDIA (JetPack 6 / L4T R36.4.x):

```bash
# L4T Driver Package (BSP)
wget https://developer.nvidia.com/downloads/embedded/l4t/r36_release_v4.3/release/jetson_linux_r36.4.3_aarch64.tbz2

# Sample Root Filesystem
wget https://developer.nvidia.com/downloads/embedded/l4t/r36_release_v4.3/release/tegra_linux_sample-root-filesystem_r36.4.3_aarch64.tbz2
```

> **Note**: URLs change with each L4T release. If 404, check:
> https://developer.nvidia.com/embedded/jetson-linux-archive
> Look for the latest R36.x release for Jetson Orin Nano.
> You need two files: "L4T Driver Package (BSP)" and "Sample Root Filesystem".

---

## Step 3 — Extract and Set Up the BSP

```bash
cd ~/nvidia/jetpack6

# Extract the BSP
sudo tar xpf jetson_linux_r36.4.3_aarch64.tbz2

# Extract the root filesystem INTO the BSP's rootfs directory
cd Linux_for_Tegra/rootfs/
sudo tar xpf ../../tegra_linux_sample-root-filesystem_r36.4.3_aarch64.tbz2

# Go back to Linux_for_Tegra
cd ..

# Apply NVIDIA binaries (installs NVIDIA drivers, firmware, etc. into the rootfs)
sudo ./apply_binaries.sh

# Create default user (optional but recommended — avoids oem-config wizard)
# This creates user "nvidia" with password "nvidia"
sudo ./tools/l4t_create_default_user.sh -u nvidia -p nvidia -a --accept-license
```

---

## Step 4 — Put the Orin Nano Devkit into Recovery Mode

This is the physical step. Follow this **exact sequence**:

1. **Make sure the devkit is powered OFF** (DC power NOT plugged in)
2. **Connect the USB-C cable** from your host PC to the devkit's USB-C connector
   (the USB-C port near the 40-pin GPIO header — NOT the USB-A ports)
3. **Locate the 3 buttons** on the carrier board near the module:
   - **Power button** (leftmost)
   - **Reset button** (middle)
   - **Recovery (FC REC) button** (rightmost, closest to the module edge)

4. **Press and HOLD the Recovery button**
5. While still holding Recovery, **plug in the DC power supply** (barrel jack)
   - The devkit will power on — green LED should light up
6. **Continue holding Recovery for 2–3 more seconds**, then release it

### Verify Recovery Mode on Host PC

```bash
lsusb | grep -i nvidia
```

You should see something like:
```
Bus 00X Device 0YY: ID 0955:7523 NVIDIA Corp. APX
```

**If you see `0955:7523`** — the device is in recovery mode. Proceed to Step 5.

**If you DON'T see it**:
- Try a different USB-C cable (some are charge-only, no data)
- Make sure you're using the USB-C port near the 40-pin header, not any other port
- Retry the button sequence

---

## Step 5 — Flash to NVMe SSD

From the `Linux_for_Tegra` directory on your host PC:

```bash
cd ~/nvidia/jetpack6/Linux_for_Tegra

# Flash QSPI (bootloader) + NVMe (rootfs)
# jetson-orin-nano-devkit = P3767 module + P3768 carrier
# nvme0n1p1 = NVMe SSD as the root filesystem target
sudo ./flash.sh jetson-orin-nano-devkit nvme0n1p1
```

### What This Does

| Action | Target Storage | Description |
|--------|---------------|-------------|
| Flash bootloader (QSPI) | On-module 64 MB QSPI-NOR flash | BCT, MB1, MB2, UEFI, firmware — everything from your boot sequence guide |
| Flash rootfs (NVMe) | 320 GB NVMe SSD | Root filesystem, kernel, DTB, initrd, extlinux.conf |

### Expected Output

The flash process takes **10–30 minutes**. You'll see output like:

```
...
[ 0.0283 ] Generating br-bct
[ 0.0285 ] Updating bootloader binaries
...
[ 0.XXXX ] Writing partition BCT
[ 0.XXXX ] Writing partition MB1
...
[ 0.XXXX ] Writing partition APP (this is the rootfs → NVMe — takes the longest)
...
*** The target t234 has been flashed successfully. ***
Reset the board to boot from internal storage.
```

**Wait for "flashed successfully"** — do NOT unplug or interrupt.

---

## Step 6 — First Boot

After successful flashing:

1. The devkit may **reboot automatically**. If not:
   - Unplug DC power
   - Wait 5 seconds
   - Plug DC power back in (normal power-on, no need for recovery buttons)

2. Watch the HDMI display:
   - **NVIDIA logo** appears (UEFI running)
   - **Boot text scrolling** (Linux kernel booting)
   - If you used `l4t_create_default_user.sh`: straight to **desktop login**
   - If you didn't: **oem-config wizard** appears (choose language, user, password, etc.)

3. **Login** with the credentials you created (e.g., `nvidia` / `nvidia`)

---

## Step 7 — Post-Flash Verification

Run these commands on the Orin Nano (via HDMI+keyboard or SSH):

```bash
# Check L4T version
head -1 /etc/nv_tegra_release
# Expected: # R36 (release), REVISION: 4.3 ...

# Check JetPack version
sudo apt-cache show nvidia-jetpack 2>/dev/null | grep Version
# Expected: Version: 6.x

# Verify NVMe is the root filesystem
df -h /
# Expected: /dev/nvme0n1p1  ... mounted on /

# Check NVMe SSD details
lsblk
# Expected: nvme0n1 with partition nvme0n1p1

# Verify QSPI bootloader
cat /opt/nvidia/l4t-packages/.nv-l4t-release 2>/dev/null || echo "check /etc/nv_tegra_release"

# Check CPU
lscpu
# Expected: 6x Cortex-A78AE

# Check GPU
cat /sys/devices/gpu.0/device/type 2>/dev/null || echo "GPU info via nvidia-smi not available on Jetson"

# Check available RAM
free -h
# Expected: ~7.4 GB total (8 GB minus firmware carveouts) for 8GB model

# Check CUDA
nvcc --version 2>/dev/null || dpkg -l | grep cuda-toolkit
# CUDA should be available after installing SDK components

# Check power mode
sudo nvpmodel -q
# Expected: Power Mode info
```

---

## Step 8 — Install CUDA and SDK Components (Optional)

The base flash includes the OS and NVIDIA drivers but NOT the full SDK (CUDA, cuDNN, TensorRT, etc.). To install:

### Option A — Install from NVIDIA APT repository (on the Jetson itself)

```bash
# Update package lists
sudo apt update

# Install the full JetPack meta-package (CUDA, cuDNN, TensorRT, VPI, etc.)
sudo apt install -y nvidia-jetpack

# This may take 15-30 minutes and ~5 GB of disk space
# Reboot after installation
sudo reboot
```

### Option B — Install via SDK Manager from host PC

1. Keep the USB-C cable connected
2. On host PC, install and run SDK Manager
3. Select your Jetson Orin Nano and JetPack version
4. Choose "SDK Components" only (skip OS flash since already done)
5. Enter the Jetson's IP address and credentials when prompted

---

## Troubleshooting

| Issue | Solution |
|-------|----------|
| `lsusb` doesn't show NVIDIA device | Try different USB-C cable (must support data), try different USB port on host, retry recovery mode sequence |
| Flash fails with "not able to determine the type" | Ensure you use exact board name: `jetson-orin-nano-devkit` |
| Flash fails at partition APP | NVMe SSD may not be seated properly — power off, reseat the M.2 drive |
| Boots to black screen after flash | Connect serial console (debug UART), check if UEFI output appears |
| `nvme0n1` not found during flash | SSD not detected — check M.2 connection, try another NVMe drive |
| Flash takes >1 hour | Normal for USB 2.0 speed; USB-C on devkit uses USB 2.0 protocol for recovery |

---

## Boot Flow Recap (What You Just Flashed)

After flashing, your Orin Nano boots like this:

```
Power On
  → PSCROM (on-die ROM, PSC core)
  → BootROM (on-die ROM, BPMP core)
  → MB1 (from QSPI-NOR flash)          ← you just flashed this
  → MB2 (from QSPI-NOR flash)          ← you just flashed this
  → UEFI (from QSPI-NOR flash)         ← you just flashed this
  → L4TLauncher (from NVMe ESP)        ← you just flashed this
  → Linux Kernel (from NVMe /boot/)    ← you just flashed this
  → Root FS (NVMe /dev/nvme0n1p1)      ← you just flashed this
```

For the full detailed boot sequence, see: boot_sequence_guide_orin_nano_p3767.md

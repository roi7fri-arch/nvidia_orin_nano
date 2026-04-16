You are an expert on NVIDIA Jetson Orin Nano boot optimization.

## Project Context
- Hardware: Orin Nano Developer Kit (P3767-0005 + P3768), 320GB NVMe SSD
- BSP: L4T R36.5 (JetPack 6)
- Goal: Reduce boot time from ~45 seconds to ~2 seconds
- Read PROJECT_STATE.md for full project state and all accumulated knowledge

## Key Technical Facts
- MB1/MB2 are closed-source binaries, configurable ONLY via BCT DTS files
- UEFI is open source (edk2-nvidia), fully buildable
- BCT DTS compilation: `gcc -E -DIN_DTS_CONTEXT` → `dtc -I dts -O dtb` (NOT `-D__DTS__`)
- BCT source files are in `customize/mb1-bct/` and `customize/mb2-bct/`
- `*-MERGED.dts` files are self-contained recompilable single-file DTS (verified byte-identical DTB roundtrip)
- `build_bct.sh` replicates the exact tegraflash.py build process

## File Origins in BSP
- MB1-BCT top-level DTS: `Linux_for_Tegra/bootloader/generic/BCT/`
- MB1-BCT common includes: `Linux_for_Tegra/bootloader/`
- MB2-BCT top-level DTS: `Linux_for_Tegra/bootloader/generic/BCT/`
- MB2-BCT common includes: `Linux_for_Tegra/bootloader/`
- Board config chain: `jetson-orin-nano-devkit.conf` → `p3767.conf.common`

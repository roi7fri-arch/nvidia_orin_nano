#!/bin/bash
# =============================================================================
# build_bct.sh — Build MB1-BCT and MB2-BCT blobs for Orin Nano Developer Kit
# =============================================================================
# Board: P3767-0005 (Orin Nano 8GB) + P3768 carrier
# BSP:   L4T R36.5 (JetPack 6)
#
# This script replicates exactly what tegraflash does internally:
#   1. cpp  (C preprocessor) → resolve #include directives → _cpp.dts
#   2. dtc  (device tree compiler) → compile DTS to binary DTB blob
#
# Usage:
#   ./build_bct.sh              # Build all BCT blobs
#   ./build_bct.sh --install    # Build + copy DTBs back into BSP bootloader/
#   ./build_bct.sh --preprocess # Only regenerate the *-FULL.dts reference files
#   ./build_bct.sh --clean      # Remove all generated files
#
# Prerequisites: cpp (gcc), dtc (device-tree-compiler)
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MB1_DIR="$SCRIPT_DIR/mb1-bct"
MB2_DIR="$SCRIPT_DIR/mb2-bct"
OUT_DIR="$SCRIPT_DIR/output"

# BSP path — adjust if your BSP is elsewhere
BSP_DIR="/media/roifr/482a837d-d424-44cd-9783-464d9403e86e/nvidia/jetpack6/Linux_for_Tegra"

# Color output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

info()  { echo -e "${CYAN}[INFO]${NC}  $*"; }
ok()    { echo -e "${GREEN}[OK]${NC}    $*"; }
warn()  { echo -e "${YELLOW}[WARN]${NC}  $*"; }
fail()  { echo -e "${RED}[FAIL]${NC}  $*"; exit 1; }

# ---------------------------------------------------------------------------
# Check prerequisites
# ---------------------------------------------------------------------------
check_tools() {
    command -v cpp >/dev/null 2>&1 || fail "cpp (C preprocessor) not found. Install gcc."
    command -v dtc >/dev/null 2>&1 || fail "dtc (device tree compiler) not found. Install: sudo apt install device-tree-compiler"
    ok "Tools found: cpp=$(cpp --version | head -1), dtc=$(dtc --version)"
}

# ---------------------------------------------------------------------------
# run_cpp: Preprocess a DTS file (resolve #include directives)
#   $1 = input .dts file
#   $2 = include search directory
#   Output: same name with _cpp.dts suffix, in $OUT_DIR
# ---------------------------------------------------------------------------
run_cpp() {
    local input="$1"
    local inc_dir="$2"
    local basename
    basename="$(basename "${input}" .dts)"
    basename="${basename%.dtsi}"
    local output="$OUT_DIR/${basename}_cpp.dts"

    cpp -nostdinc \
        -x assembler-with-cpp \
        -D IN_DTS_CONTEXT \
        -I "$inc_dir" \
        "$input" \
        "$output" 2>/dev/null

    echo "$output"
}

# ---------------------------------------------------------------------------
# run_dtc: Compile preprocessed DTS → DTB binary blob
#   $1 = input _cpp.dts file
#   Output: same name with .dtb suffix
# ---------------------------------------------------------------------------
run_dtc() {
    local input="$1"
    local basename
    basename="$(basename "${input}" .dts)"
    local output="$OUT_DIR/${basename%.dtb}.dtb"

    dtc -I dts -O dtb \
        -o "$output" \
        "$input" 2>/dev/null

    echo "$output"
}

# ---------------------------------------------------------------------------
# build_one: Full pipeline for one BCT config file
#   $1 = source .dts/.dtsi file
#   $2 = include directory
#   $3 = config label (for display)
# ---------------------------------------------------------------------------
build_one() {
    local src="$1"
    local inc_dir="$2"
    local label="$3"

    if [[ ! -f "$src" ]]; then
        warn "Skipping $label — source not found: $src"
        return
    fi

    local cpp_out dtb_out
    cpp_out=$(run_cpp "$src" "$inc_dir")
    dtb_out=$(run_dtc "$cpp_out")

    local dtb_size
    dtb_size=$(stat -c%s "$dtb_out" 2>/dev/null || echo "?")
    ok "$label → $(basename "$dtb_out") (${dtb_size} bytes)"
}

# ---------------------------------------------------------------------------
# generate_full_dts: Create preprocessed reference files (*-FULL.dts)
#   $1 = source .dts file
#   $2 = include directory
#   $3 = output FULL.dts path
#   $4 = description
# ---------------------------------------------------------------------------
generate_full_dts() {
    local src="$1"
    local inc_dir="$2"
    local output="$3"
    local desc="$4"

    if [[ ! -f "$src" ]]; then
        warn "Skipping FULL generation — source not found: $src"
        return
    fi

    local lines
    cpp -nostdinc -x assembler-with-cpp -undef -D__DTS__ \
        -I "$inc_dir" "$src" 2>/dev/null | \
        grep -v '^#' | sed '/^$/N;/^\n$/d' > "$output.tmp"

    lines=$(wc -l < "$output.tmp")

    cat > "$output" << HEADER
/*
 * ============================================================================
 * $(basename "$output" .dts) — PREPROCESSED (all #includes resolved)
 * ============================================================================
 * Board: Orin Nano Developer Kit (P3767-0005 + P3768)
 * BSP:   L4T R36.5 (JetPack 6)
 * Lines: ${lines}
 * Desc:  ${desc}
 *
 * This is a READ-ONLY reference file generated by build_bct.sh.
 * DO NOT EDIT THIS FILE — edit the individual source .dts/.dtsi files instead,
 * then re-run ./build_bct.sh to regenerate.
 * ============================================================================
 */

HEADER
    cat "$output.tmp" >> "$output"
    rm -f "$output.tmp"
    ok "FULL: $(basename "$output") ($lines lines)"
}

# ===========================================================================
# MB1-BCT file → board config variable mapping
# ===========================================================================
#   Config Variable      │ DTS Source File                              │ Flash Parameter
#   ─────────────────────┼──────────────────────────────────────────────┼──────────────────────
#   MISC_CONFIG          │ tegra234-mb1-bct-misc-p3767-0000.dts        │ --misc_config
#   DEVICE_CONFIG        │ tegra234-mb1-bct-device-p3767-0000.dts      │ --device_config
#   PMIC_CONFIG          │ tegra234-mb1-bct-pmic-p3767-0000-a02.dts    │ --pmic_config
#   PROD_CONFIG          │ tegra234-mb1-bct-prod-p3767-0000.dts        │ --prod_config
#   DEVICEPROD_CONFIG    │ tegra234-mb1-bct-cprod-p3767-0000.dts       │ --deviceprod_config
#   BOOTROM_CONFIG       │ tegra234-mb1-bct-reset-p3767-0000.dts       │ --br_cmd_config
#   MINRATCHET_CONFIG    │ tegra234-mb1-bct-ratchet-p3767-0000.dts     │ --minratchet_config
#   GPIOINT_CONFIG       │ tegra234-mb1-bct-gpioint-p3767-0000.dts     │ --gpioint_config
#   PINMUX_CONFIG        │ tegra234-mb1-bct-pinmux-p3767-dp-a03.dtsi   │ --pinmux_config
#   PMC_CONFIG           │ tegra234-mb1-bct-padvoltage-p3767-dp-a03.dtsi│ --pmc_config
#   UPHYLANE_CONFIG      │ tegra234-mb1-bct-uphylane-si.dtsi           │ --uphy_config
#
# MB2-BCT file → board config variable mapping
#   MB2_BCT              │ tegra234-mb2-bct-misc-p3767-0000.dts        │ --misc_cold_boot_config
#   SCR_CONFIG           │ tegra234-mb2-bct-scr-p3767-0000.dts         │ --scr_config
# ===========================================================================

# ---------------------------------------------------------------------------
# build_all: Build all MB1-BCT and MB2-BCT blobs
# ---------------------------------------------------------------------------
build_all() {
    mkdir -p "$OUT_DIR"

    echo ""
    echo "==========================================="
    echo "  Building MB1-BCT blobs"
    echo "==========================================="

    build_one "$MB1_DIR/tegra234-mb1-bct-misc-p3767-0000.dts"           "$MB1_DIR" "MB1 misc (carveouts, memory)"
    build_one "$MB1_DIR/tegra234-mb1-bct-device-p3767-0000.dts"         "$MB1_DIR" "MB1 device (SDMMC/QSPI config)"
    build_one "$MB1_DIR/tegra234-mb1-bct-pmic-p3767-0000-a02.dts"       "$MB1_DIR" "MB1 PMIC (power rails)"
    build_one "$MB1_DIR/tegra234-mb1-bct-prod-p3767-0000.dts"           "$MB1_DIR" "MB1 prod (fuse overrides)"
    build_one "$MB1_DIR/tegra234-mb1-bct-cprod-p3767-0000.dts"          "$MB1_DIR" "MB1 cprod (customer prod)"
    build_one "$MB1_DIR/tegra234-mb1-bct-reset-p3767-0000.dts"          "$MB1_DIR" "MB1 reset (bootrom config)"
    build_one "$MB1_DIR/tegra234-mb1-bct-ratchet-p3767-0000.dts"        "$MB1_DIR" "MB1 ratchet (anti-rollback)"
    build_one "$MB1_DIR/tegra234-mb1-bct-gpioint-p3767-0000.dts"        "$MB1_DIR" "MB1 GPIO interrupt routing"
    build_one "$MB1_DIR/tegra234-mb1-bct-pinmux-p3767-dp-a03.dtsi"      "$MB1_DIR" "MB1 pinmux (pad config)"
    build_one "$MB1_DIR/tegra234-mb1-bct-padvoltage-p3767-dp-a03.dtsi"  "$MB1_DIR" "MB1 pad voltage levels"
    build_one "$MB1_DIR/tegra234-mb1-bct-uphylane-si.dtsi"              "$MB1_DIR" "MB1 UPHY lane (PCIe/USB3)"

    echo ""
    echo "==========================================="
    echo "  Building MB2-BCT blobs"
    echo "==========================================="

    build_one "$MB2_DIR/tegra234-mb2-bct-misc-p3767-0000.dts"  "$MB2_DIR" "MB2 misc (FW enables, aux procs)"
    build_one "$MB2_DIR/tegra234-mb2-bct-scr-p3767-0000.dts"   "$MB2_DIR" "MB2 SCR (security/firewall regs)"

    echo ""
    echo "==========================================="
    echo "  Generated blobs in: $OUT_DIR/"
    echo "==========================================="
    ls -lh "$OUT_DIR"/*.dtb 2>/dev/null || warn "No DTB files found!"
}

# ---------------------------------------------------------------------------
# preprocess: Regenerate *-FULL.dts reference files
# ---------------------------------------------------------------------------
preprocess_all() {
    echo ""
    echo "==========================================="
    echo "  Regenerating preprocessed FULL reference files"
    echo "==========================================="

    generate_full_dts \
        "$MB1_DIR/tegra234-mb1-bct-misc-p3767-0000.dts" \
        "$MB1_DIR" \
        "$MB1_DIR/mb1-bct-misc-FULL.dts" \
        "MB1 misc: memory carveouts, log level, DRAM config, debug settings"

    generate_full_dts \
        "$MB1_DIR/tegra234-mb1-bct-device-p3767-0000.dts" \
        "$MB1_DIR" \
        "$MB1_DIR/mb1-bct-device-FULL.dts" \
        "MB1 device: SDMMC and QSPI boot device parameters"

    generate_full_dts \
        "$MB2_DIR/tegra234-mb2-bct-misc-p3767-0000.dts" \
        "$MB2_DIR" \
        "$MB2_DIR/mb2-bct-misc-FULL.dts" \
        "MB2 misc: firmware enables, aux processors, watchdog, EEPROM, AST"

    generate_full_dts \
        "$MB2_DIR/tegra234-mb2-bct-scr-p3767-0000.dts" \
        "$MB2_DIR" \
        "$MB2_DIR/mb2-bct-scr-FULL.dts" \
        "MB2 SCR: 46K+ lines of security config registers and firewall rules"
}

# ---------------------------------------------------------------------------
# install: Copy built DTBs back into BSP bootloader/ for flashing
# ---------------------------------------------------------------------------
install_to_bsp() {
    if [[ ! -d "$BSP_DIR/bootloader" ]]; then
        fail "BSP not found at: $BSP_DIR"
    fi

    echo ""
    echo "==========================================="
    echo "  Installing DTBs to BSP bootloader/"
    echo "==========================================="

    local count=0

    # MB1-BCT blobs → bootloader/generic/BCT/ (where originals live)
    local mb1_blobs=(
        "tegra234-mb1-bct-misc-p3767-0000_cpp.dtb"
        "tegra234-mb1-bct-device-p3767-0000_cpp.dtb"
        "tegra234-mb1-bct-pmic-p3767-0000-a02_cpp.dtb"
        "tegra234-mb1-bct-prod-p3767-0000_cpp.dtb"
        "tegra234-mb1-bct-cprod-p3767-0000_cpp.dtb"
        "tegra234-mb1-bct-reset-p3767-0000_cpp.dtb"
        "tegra234-mb1-bct-ratchet-p3767-0000_cpp.dtb"
        "tegra234-mb1-bct-gpioint-p3767-0000_cpp.dtb"
        "tegra234-mb1-bct-pinmux-p3767-dp-a03_cpp.dtb"
        "tegra234-mb1-bct-padvoltage-p3767-dp-a03_cpp.dtb"
        "tegra234-mb1-bct-uphylane-si_cpp.dtb"
    )

    # MB2-BCT blobs
    local mb2_blobs=(
        "tegra234-mb2-bct-misc-p3767-0000_cpp.dtb"
        "tegra234-mb2-bct-scr-p3767-0000_cpp.dtb"
    )

    for blob in "${mb1_blobs[@]}" "${mb2_blobs[@]}"; do
        if [[ -f "$OUT_DIR/$blob" ]]; then
            cp "$OUT_DIR/$blob" "$BSP_DIR/bootloader/generic/BCT/"
            ok "Installed: $blob"
            ((count++))
        fi
    done

    info "Installed $count blobs to $BSP_DIR/bootloader/generic/BCT/"

    echo ""
    warn "IMPORTANT: These pre-compiled DTBs are for reference only."
    warn "During flash, tegraflash.py re-compiles from DTS sources."
    warn "To use your customizations during flash, copy the modified"
    warn ".dts/.dtsi sources back to the BSP instead:"
    echo ""
    echo "  # Copy modified MB1-BCT sources back to BSP:"
    echo "  cp $MB1_DIR/tegra234-mb1-bct-*.dts  $BSP_DIR/bootloader/generic/BCT/"
    echo "  cp $MB1_DIR/tegra234-mb1-bct-*.dtsi $BSP_DIR/bootloader/generic/BCT/"
    echo "  cp $MB1_DIR/tegra234-mb1-bct-*-common.dtsi $BSP_DIR/bootloader/"
    echo "  cp $MB1_DIR/tegrabl_carveout_id.h $BSP_DIR/bootloader/"
    echo ""
    echo "  # Copy modified MB2-BCT sources back to BSP:"
    echo "  cp $MB2_DIR/tegra234-mb2-bct-*.dts  $BSP_DIR/bootloader/generic/BCT/"
    echo "  cp $MB2_DIR/tegra234-mb2-bct-common.dtsi $BSP_DIR/bootloader/"
    echo "  cp $MB2_DIR/tegra234-chip.dtsi $BSP_DIR/bootloader/"
    echo ""
}

# ---------------------------------------------------------------------------
# clean: Remove all generated files
# ---------------------------------------------------------------------------
clean() {
    echo "Cleaning generated files..."
    rm -rf "$OUT_DIR"
    rm -f "$MB1_DIR"/*-FULL.dts "$MB1_DIR"/*_cpp.dts
    rm -f "$MB2_DIR"/*-FULL.dts "$MB2_DIR"/*_cpp.dts
    ok "Clean complete"
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
main() {
    echo "============================================================"
    echo "  BCT Build Tool — Orin Nano Developer Kit (P3767 + P3768)"
    echo "============================================================"

    check_tools

    case "${1:-}" in
        --clean)
            clean
            ;;
        --preprocess)
            preprocess_all
            ;;
        --install)
            build_all
            install_to_bsp
            ;;
        "")
            build_all
            preprocess_all
            ;;
        *)
            echo "Usage: $0 [--install|--preprocess|--clean]"
            echo ""
            echo "  (no args)     Build all DTB blobs + regenerate FULL reference files"
            echo "  --install     Build + copy DTBs to BSP bootloader/"
            echo "  --preprocess  Only regenerate *-FULL.dts reference files"
            echo "  --clean       Remove all generated files"
            exit 1
            ;;
    esac

    echo ""
    ok "Done!"
}

main "$@"

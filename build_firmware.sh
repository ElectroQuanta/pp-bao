#!/bin/sh

BASE_DIR="$PWD/firmware"
BIN_DIR="$PWD/bin"
CROSS_COMPILE=aarch64-none-elf-
UART5=1
# Export environment variables
ARCH=aarch64
PLATFORM=rpi4
export CROSS_COMPILE ARCH PLATFORM


##################### Pretty print ###################
# Define ANSI escape codes for syntax highlighting
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
ORANGE='\033[0;91m'
BLUE='\033[0;34m'
BOLD='\033[1m'
RESET='\033[0m'

echo_with_syntax_highlighting() {
	local color="$1"
	local text="$2"
	echo -e "${color}${text}${RESET}"
}

pr_info() {
	echo_with_syntax_highlighting "$GREEN$BOLD" "[Firmware]: $1"
}

pr_warn() {
	echo_with_syntax_highlighting "$YELLOW$BOLD" "[Firmware]: $1"
}

pr_error() {
	echo_with_syntax_highlighting "$RED$BOLD" "[Firmware]: $1"
}
########################################################################
# 1) Prerequisites: toolchain and environment
########################################################################

test_toolchain() {
    if ! "${CROSS_COMPILE}gcc" --version >/dev/null 2>&1; then
        pr_error "Cross-compilation toolchain not found... Please install a suitable toolchain"
        exit 1
    fi
}

setup_env(){
    mkdir -p "$BIN_DIR"
}

########################################################################
# 1) Build Firmware
########################################################################
FW_REPO="https://github.com/raspberrypi/firmware.git"
FW_VER=1.20241008
FW_DIR="$BASE_DIR"
FW_SRC="$FW_DIR/rpi_fw"
download_fw(){
    if [ ! -d "$FW_DIR" ]; then
	mkdir -p "$FW_DIR"
    fi
    if [ ! -d "$FW_SRC/.git" ]; then
	mkdir -p "$FW_DIR"
	pr_info "Downloading RPi firmware..."
	git clone --depth 1 --branch "$FW_VER" "$FW_REPO" "$FW_SRC"
    fi

    pr_info "Updating firmware submodules (just in case)..."
    git -C "$FW_SRC" submodule update --init --recursive
}


########################################################################
# 2) Build U-boot
########################################################################
UBOOT_REPO=https://github.com/u-boot/u-boot.git
UBOOT_VER=v2024.07
UBOOT_SRC="$FW_DIR/u-boot"
UBOOT_DEFCONFIG=rpi_4_defconfig
build_uboot(){
    if [ ! -d "$FW_DIR" ]; then
	mkdir -p "$FW_DIR"
    fi
    if [ ! -d "UBOOT_SRC/.git" ]; then
	pr_info "Cloning U-boot..."
	git clone --depth 1 --branch $UBOOT_VER $UBOOT_REPO $UBOOT_SRC
    fi
    pr_info "Configuring U-boot..."
    make -C "$UBOOT_SRC" "$UBOOT_DEFCONFIG"
    pr_info "Building U-boot..."
    make -C "$UBOOT_SRC" -j$(nproc)
    pr_info "Copying U-boot to $BIN_DIR..."
    cp "$UBOOT_SRC/u-boot.bin" "$BIN_DIR"
}


ATF_REPO=https://github.com/ARM-software/arm-trusted-firmware.git
ATF_SRC=$FW_DIR/atf-${ARCH}
ATF_VER=lts-v2.10.4

build_atf() {
    if [ ! -d "$FW_DIR" ]; then
	mkdir -p "$FW_DIR"
    fi
    if [ ! -d "$ATF_SRC/.git" ]; then
	pr_info "Cloning ATF..."
	git clone --depth 1 --branch $ATF_VER $ATF_REPO $ATF_SRC
    fi

    if [ "$UART5" -eq 1 ]; then
	pr_warn "ATF: Fix UART5 PL011 for PilotPi..."
	sed -i 's/serial0/serial5/g' ${ATF_SRC}/plat/rpi/rpi4/rpi4_bl31_setup.c # Replace serial0 by serial5 (required by PilotPi)
	sed -i 's/#define RPI4_IO_PL011_UART_OFFSET\tULL(0x00201000)/#define RPI4_IO_PL011_UART_OFFSET\tULL(0x00201a00)/' ${ATF_SRC}/plat/rpi/rpi4/include/rpi_hw.h ## Replace UART offset to point to serial5
    fi

    pr_info "Building ATF..."
    make -C $ATF_SRC bl31 PLAT=rpi4
    pr_info "Copying bl31.bin to $BIN_DIR..."
    cp ${ATF_SRC}/build/rpi4/release/bl31.bin "$BIN_DIR"
}

############################ MAIN ############################
test_toolchain
setup_env
download_fw
build_uboot
build_atf


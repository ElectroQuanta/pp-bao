#!/bin/sh

BASE_DIR="$PWD/guests"
BIN_DIR="$PWD/bin"
PX4_SRC_DIR="$PWD/px4"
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
	echo_with_syntax_highlighting "$GREEN$BOLD" "[Guests]: $1"
}

pr_warn() {
	echo_with_syntax_highlighting "$YELLOW$BOLD" "[Guests]: $1"
}

pr_error() {
	echo_with_syntax_highlighting "$RED$BOLD" "[Guests]: $1"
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
    pr_info "======== Environment"
    pr_info "TOOLCHAIN: ${CROSS_COMPILE}"
    pr_info "ARCH: $ARCH"
    pr_info "PLATFORM: $PLATFORM"
}

########################################################################
# 2) Setup rootfs overlays for PX4 and Camera's Buildroot
########################################################################

setup_px4_rootfs_overlays() {
    px4_home_fs="$PX4_GUEST_DIR/buildroot/rootfs_overlays/home/px4"
    px4_rootfs_src="$PX4_SRC_DIR/rootfs_overlays"

    mkdir -p "$px4_home_fs"
    
    pr_info "Setting PX4 Root filesystem overlays [$px4_home_fs]"
    # Copying init script
    cp "$PX4_SRC_DIR/px4_init.sh" $px4_home_fs/..
    # Preserve PX4 directory attributes
    rsync -av \
	  "$px4_rootfs_src/bin" \
	  "$px4_rootfs_src/etc" \
	  "$px4_rootfs_src/log" \
	  "$px4_rootfs_src/parameters.bson" \
	  "$px4_rootfs_src/pilotpi_mc.config" \
	  "$px4_home_fs"
}


########################################################################
# 3) Build Linux
########################################################################
PX4_GUEST_DIR=${BASE_DIR}/px4
CAM_GUEST_DIR=${BASE_DIR}/cam
LLOADER_DIR=${BASE_DIR}/lloader

LINUX_REPO="https://github.com/raspberrypi/linux.git"
LINUX_VERSION="stable_20241008"
LINUX_SRC=${BASE_DIR}/linux-${LINUX_VERSION}
LINUX_PATCHES_BASE=$(ls $PX4_GUEST_DIR/patches/${LINUX_VERSION}/*.patch)
export LINUX_OVERRIDE_SRCDIR=${LINUX_SRC}

setup_linux_kernel() {
    linux_patches="$1"

    if [ ! -d "$LINUX_SRC/.git" ]; then
	pr_info "Downloading Linux kernel $LINUX_VERSION..."
	git clone --depth 1 --branch "$LINUX_VERSION" "$LINUX_REPO" "$LINUX_SRC"
    fi

    if git -C "${LINUX_SRC}" apply --check ${linux_patches}; then
	pr_warn "Applying patches: $linux_patches"
	git -C "${LINUX_SRC}" apply ${linux_patches}
    else 
	pr_warn "Patch does not apply cleanly. It might already be applied or conflict with the current code."
    fi
}
########################################################################
# 4) Build Buildroot image
########################################################################
BUILDROOT_REPO=https://github.com/buildroot/buildroot.git
BUILDROOT_VERSION=2025.05
BUILDROOT_SRC=${BASE_DIR}/br-${ARCH}-${LINUX_VERSION}
BUILDROOT_IMG=${BR_IMGS_DIR}/Image-${PLATFORM}

build_br_img() {
    target="$1"
    bdir="$2"
    pretarget="$3"
    
    br_dir="$bdir"/buildroot
    pr_info "Building BR image [$target]"
    br_defconfig=${br_dir}/${ARCH}.config
    linux_cfg_frag=${bdir}/configs/pp.config

    if [ ! -d "$BUILDROOT_SRC/.git" ]; then
	pr_info "Downloading Buildroot $BUILDROOT_VERSION..."
	git clone --depth 1 --branch "$BUILDROOT_VERSION" "$BUILDROOT_REPO" "$BUILDROOT_SRC"
    fi

    if [ ! -z "$pretarget" ]; then
	make -C "$BUILDROOT_SRC" "$pretarget"
    fi

    pr_info "Updating Buildroot defconfig $br_defconfig"
    echo "BR2_ROOTFS_OVERLAY=\"${br_dir}/rootfs_overlays\"" >> $br_defconfig
    echo "BR2_LINUX_KERNEL_CONFIG_FRAGMENT_FILES=\"${linux_cfg_frag}\"" >> $br_defconfig

    pr_info "Configuring Buildroot"
    make -C "$BUILDROOT_SRC" defconfig BR2_DEFCONFIG=$br_defconfig

    pr_info "Building..."
    make -C "$BUILDROOT_SRC" linux-reconfigure all

    pr_info "Copying Buildroot image [$1]..."
    mv "$BUILDROOT_SRC/output/images/Image"\
       "$BIN_DIR/Image-$target"
}


########################################################################
# 5) Static Loader
########################################################################
LLOADER_REPO=https://github.com/bao-project/bao-guest-static-loader
LLOADER_VERSION=main
LLOADER_SRC=${BASE_DIR}/lloader

DTS_DIR=${BASE_DIR}/devicetrees/${PLATFORM}

compile_dtb() {
    target="$1"
	base="$DTS_DIR/linux_${target}"
    dtc "$base".dts > "${base}".dtb
}

blob_guest() {
    target="$1"

    if [ ! -d "$LLOADER_SRC/.git" ]; then
		pr_info "Downloading Static loader [$LLOADER_VERSION]..."
		git clone --depth 1 --branch "$LLOADER_VERSION" "$LLOADER_REPO" "$LLOADER_SRC"
    fi

	pr_info "Blobbing guest [$target]"
	make -C $LLOADER_SRC\
		 ARCH=$ARCH\
		 IMAGE=${BIN_DIR}/Image-$target\
		 DTB=${DTS_DIR}/linux_${target}.dtb\
		 TARGET=${BIN_DIR}/linux_${target}
}

########################################################################
# 6) Bao hypervisor
########################################################################
BAO_REPO=https://github.com/ElectroQuanta/bao-hypervisor-porting.git
BAO_VERSION=rpi4/uart5
BAO_SRC=${BASE_DIR}/bao-hyp
BAO_CFG_REPO=${BASE_DIR}/../bao/configs/  

bao_deploy() {
    target="$1"

	rm -rf $BAO_SRC
    if [ ! -d "$BAO_SRC/.git" ]; then
		pr_info "Downloading Bao Hypervisor [$BAO_VERSION]..."
		git clone --depth 1 --branch "$BAO_VERSION" "$BAO_REPO" "$BAO_SRC"
    fi

	pr_info "Updating submodules..."
	git -C $BAO_SRC submodule init
	git -C $BAO_SRC submodule update --recursive

	# Make
	pr_info "Deploying Bao..."
	make -C ${BAO_SRC}\
		PLATFORM=${PLATFORM}\
		CONFIG_REPO=${BAO_CFG_REPO}\
		CONFIG=${PLATFORM} \
		CPPFLAGS=-DBIN_DIR=${BIN_DIR}

	# Copy binary
	pr_info "Copying bao.bin..."
	cp -v ${BAO_SRC}/bin/${PLATFORM}/${PLATFORM}/bao.bin ${BIN_DIR}/bao.bin
}


############################ MAIN ############################
test_toolchain
setup_env

# Setup PX4 Root filesystem overlays from the newly built ones
setup_px4_rootfs_overlays

# Setup a base linux kernel to use
setup_linux_kernel "$LINUX_PATCHES_BASE"

# Build PX4 and Cam buildroot images
build_br_img "px4" "$PX4_GUEST_DIR"
build_br_img "cam" "$CAM_GUEST_DIR" "distclean"

# Compile DTB and blob each guest
compile_dtb "px4"
blob_guest "px4"
compile_dtb "cam"
blob_guest "cam"

# Deploy guests with Bao
bao_deploy



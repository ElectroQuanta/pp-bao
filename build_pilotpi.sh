#!/bin/sh

BASE_DIR="$PWD/px4"
PX4_DIR="$BASE_DIR/PX4-Autopilot"
PX4_REPO_URL="https://github.com/PX4/PX4-Autopilot.git"
PX4_TARGET="scumaker_pilotpi_arm64"
PX4_ROOTFS="$BASE_DIR/rootfs_overlays"

# Base PX4 dev image (check https://hub.docker.com/r/px4io/px4-dev)
BASE_IMAGE="px4io/px4-dev:v1.16.1-rc1"

# Custom image that will have the aarch64 toolchain baked in
CUSTOM_IMAGE="${CUSTOM_IMAGE:-my/px4-dev-pilotpi:arm64}"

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
	echo_with_syntax_highlighting "$GREEN$BOLD" "[PX4]: $1"
}

pr_warn() {
	echo_with_syntax_highlighting "$YELLOW$BOLD" "[PX4]: $1"
}

pr_error() {
	echo_with_syntax_highlighting "$RED$BOLD" "[PX4]: $1"
}
########################################################################
# 1) Ensure PX4-Autopilot repository exists (clone if needed)
########################################################################

ensure_px4_repo() {
    if [ ! -d "$PX4_DIR/.git" ]; then
	mkdir -p "$PX4_DIR"
	pr_info "Cloning PX4-Autopilot into: $PX4_DIR"
	git clone --recursive "$PX4_REPO_URL" "$PX4_DIR"
    fi

  pr_info "PX4-Autopilot cloned. Updating submodules (just in case)..."
  cd "$PX4_DIR"
  git submodule update --init --recursive
}

#########################################################################
# 2) Ensure custom Docker image with aarch64 toolchain exists
#########################################################################

ensure_docker_image() {
  if docker image inspect "$CUSTOM_IMAGE" > /dev/null 2>&1; then
    pr_warn "Custom image already exists: $CUSTOM_IMAGE"
    return
  fi

  pr_warn "Custom image not found. Building it from base image: $BASE_IMAGE"

  # Clean up any previous setup container if it exists
  docker rm -f px4-pilotpi-setup > /dev/null 2>&1 || true

  # Run base image as root, install aarch64 toolchain, then exit
  pr_info "Running temporary container to install aarch64 toolchain..."
  docker run --name px4-pilotpi-setup \
    "$BASE_IMAGE" \
    bash -lc 'apt-get update && \
              apt-get install -y gcc-aarch64-linux-gnu g++-aarch64-linux-gnu && \
              apt-get clean'

  # Commit this container as the reusable custom image
  pr_info "Committing temporary container as image: $CUSTOM_IMAGE"
  docker commit px4-pilotpi-setup "$CUSTOM_IMAGE" > /dev/null

  # Remove the temporary container
  docker rm px4-pilotpi-setup > /dev/null

  pr_info "Custom image built successfully: $CUSTOM_IMAGE"
}

#########################################################################
# 3) Build scumaker_pilotpi_arm64 inside Docker as current user
#########################################################################

build_pilotpi() {
  pr_info "Starting Docker build using image: $CUSTOM_IMAGE"
  pr_info "PX4 directory: $PX4_DIR"

  # Run container as the current host user (no root-owned artifacts)
  docker run --rm -it \
    --user "$(id -u):$(id -g)" \
    -v "$PX4_DIR":/PX4-Autopilot \
    -w /PX4-Autopilot \
    "$CUSTOM_IMAGE" \
    bash -lc "make $PX4_TARGET"

  pr_info "Build finished... Artifacts in $PX4_DIR/build/$PX4_TARGET/"
}

#########################################################################
# 4) Copy build artifacts to create rootfs_overlay
#########################################################################
copy_px4_files() {
    mkdir -p "$PX4_ROOTFS"
    cd "$PX4_DIR/build/$PX4_TARGET"
    # preserve attributes
    pr_info "Copying PX4 files to $PX4_ROOTFS..."
    rsync -av bin etc "$PX4_ROOTFS"
    # copy skeleton log and custom parameters and pilotpi config
    cd "$BASE_DIR"
    cp -rv log "$PX4_ROOTFS"
    cp -v parameters.bson pilotpi_mc.config "$PX4_ROOTFS"
}


#########################################################################
# 5) Main
#########################################################################
ensure_px4_repo
ensure_docker_image
build_pilotpi
copy_px4_files

#!/bin/bash
# Download the official 25.12 x86_64 SDK and build the host Go compilers once.
# Passwall and fchomo workflows restore this tree and do not repeat this work.
set -euo pipefail

source "$(dirname "$0")/lib.sh"
init_paths
rm -f "$WORK/.sdk-built-now"

if [ "${FORCE_REBUILD:-false}" = "true" ]; then
    rm -rf "$SDK_DIR"
fi

go_bin() {
    local version="$1" f
    for f in "$SDK_DIR"/staging_dir/hostpkg/lib/go-"${version}"/bin/go \
             "$SDK_DIR"/staging_dir/hostpkg/*/lib/go-"${version}"/bin/go; do
        if [ -x "$f" ]; then
            echo "$f"
            return 0
        fi
    done
    return 1
}

if [ -f "$SDK_DIR/.sdk-ready" ] && [ "$(cat "$SDK_DIR/.sdk-ready")" = "$RELEASE" ]; then
    go126="$(go_bin 1.26 || true)"
    go127="$(go_bin 1.27 || true)"
    if [ -n "$go126" ] && [ -n "$go127" ]; then
        echo "SDK for $RELEASE is already prepared"
        "$go126" version
        "$go127" version
        if ! kernel_tree_ready; then
            restore_kernel_tree
            touch "$WORK/.sdk-built-now"
        fi
        exit 0
    fi
fi

download_extract 'openwrt-sdk-' "$SDK_DIR"
sed -i 's/src-git-full/src-git/g' "$SDK_DIR/feeds.conf.default"

cd "$SDK_DIR"
./scripts/feeds update -a
./scripts/feeds install golang
./scripts/feeds install golang1.27

# A fresh SDK has no .config. Compiling then opens menuconfig, which exits
# in Actions with "Error opening terminal: unknown."
touch .config
make defconfig

echo "$(nproc) threads compile host Go 1.26 and Go 1.27"
make package/golang/host/compile -j"$(nproc)" || make package/golang/host/compile -j1 V=s
make package/golang1.27/host/compile -j"$(nproc)" || make package/golang1.27/host/compile -j1 V=s

go126="$(go_bin 1.26 || true)"
go127="$(go_bin 1.27 || true)"
if [ -z "$go126" ] || [ -z "$go127" ]; then
    echo "ERROR: host Go compilers were not installed"
    find staging_dir/hostpkg -type f -name go | head -20 || true
    exit 1
fi
"$go126" version
"$go127" version

# Keep build_dir/target-*. It holds the SDK kernel tree. Deleting it makes
# luci-app-fchomo and Passwall try to compile package/kernel/linux and fail.
rm -rf dl bin logs tmp build_dir/host build_dir/hostpkg
echo "$RELEASE" > "$SDK_DIR/.sdk-ready"
touch "$WORK/.sdk-built-now"
echo "Prepared SDK for $RELEASE"

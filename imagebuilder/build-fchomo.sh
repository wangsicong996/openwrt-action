#!/bin/bash
# Compile only fchomo against an already prepared SDK.
set -euo pipefail

source "$(dirname "$0")/lib.sh"
init_paths
require_prepared_sdk

FCHOMO_URL="${FCHOMO_URL:-https://github.com/wangsicong996/openwrt-fchomo.git}"
FCHOMO_REF="${FCHOMO_REF:-main}"
OUT="${DIST}/fchomo"

cd "$SDK_DIR"
restore_kernel_tree
./scripts/feeds install yq
install_luci_host
rm -rf package/openwrt-fchomo
echo "fchomo: ${FCHOMO_URL} ${FCHOMO_REF}"
git clone --depth 1 --branch "$FCHOMO_REF" --single-branch --no-checkout \
    "$FCHOMO_URL" package/openwrt-fchomo
(
    cd package/openwrt-fchomo
    umask 022
    git checkout
    git submodule update --init --recursive
    chmod +x luci-app-fchomo/.prepare.sh mihomo/.prepare.sh
)

cp "$GITHUB_WORKSPACE/imagebuilder/sdk-fchomo.config" .config
make defconfig
if ! grep -q '^CONFIG_PACKAGE_luci-app-fchomo=y' .config \
    || ! grep -q '^CONFIG_PACKAGE_mihomo=y' .config; then
    echo "ERROR: fchomo packages were not selected after defconfig"
    exit 1
fi

BUILD_TARGETS=(
    package/mihomo/compile
    package/luci-app-fchomo/compile
)
DOWNLOAD_TARGETS=("${BUILD_TARGETS[@]/\/compile/\/download}")
echo "Downloading sources for: ${DOWNLOAD_TARGETS[*]}"
make "${DOWNLOAD_TARGETS[@]}" -j8
echo "$(nproc) threads compile fchomo"
make "${BUILD_TARGETS[@]}" -j"$(nproc)" || make "${BUILD_TARGETS[@]}" -j1 V=s

rm -rf "$OUT"
mkdir -p "$OUT"
found=0
while IFS= read -r -d '' pkg; do
    cp -v "$pkg" "$OUT/"
    found=1
done < <(find bin/packages -type f \( -name '*.apk' -o -name '*.ipk' \) \
    \( -name 'mihomo-*.apk' -o -name 'mihomo_*.ipk' -o -name 'mihomo-*.ipk' \
    -o -name 'luci-app-fchomo*' -o -name 'luci-i18n-fchomo*' \) -print0)
if [ "$found" != "1" ]; then
    echo "ERROR: SDK produced no fchomo packages"
    find bin/packages -type f | head -50 || true
    exit 1
fi
require_pkg "$OUT" mihomo
require_pkg "$OUT" luci-app-fchomo
sha="$(git -C package/openwrt-fchomo rev-parse HEAD)"
printf 'sha=%s\n' "$sha" > "$OUT/source.txt"
echo "fchomo packages:"
ls -lh "$OUT"

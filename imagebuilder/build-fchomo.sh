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

# The first-boot "initial.tgz" upload only appears when GeoIP and GeoSite
# versions are missing. Ship that pack inside the package so an upgrade
# already contains the dashboard archive and the IP/domain lists.
INITIAL_URL="${FCHOMO_INITIAL_URL:-https://github.com/fcshark-org/openwrt-fchomo/raw/refs/heads/initialpack/initial.tgz}"
FCHOMO_ETC="$SDK_DIR/package/openwrt-fchomo/luci-app-fchomo/root/etc/fchomo"
mkdir -p "$FCHOMO_ETC"
echo "Downloading initial resource pack"
curl -fL --retry 5 -o "$WORK/initial.tgz" "$INITIAL_URL"
tar -C "$FCHOMO_ETC" -xzf "$WORK/initial.tgz"
rm -f "$WORK/initial.tgz"
if [ ! -s "$FCHOMO_ETC/resources/zephyruso_zashboard.tgz" ]; then
	echo "ERROR: initial pack did not contain resources/zephyruso_zashboard.tgz"
	find "$FCHOMO_ETC" -maxdepth 2 -type f | head -40 || true
	exit 1
fi

# 25.12.7 busybox tar stops before index.html in this archive. The init
# script calls tar, so the image must provide GNU tar, and a partial
# dashboard directory must not be served.
python3 - << 'PY'
from pathlib import Path
path = Path("package/openwrt-fchomo/luci-app-fchomo/root/etc/init.d/fchomo")
text = path.read_text()
old = """\t\tif [ -n \"$dashboard_repo\" -a ! -d \"$RUN_DIR/ui\" ]; then
\t\t\ttar -xzf \"$HM_DIR/resources/$(echo \"$dashboard_repo\" | sed 's|\\W|_|g').tgz\" -C \"$RUN_DIR/\"
\t\t\tmv \"$RUN_DIR/\"*-gh-pages/ \"$RUN_DIR/ui/\"
\t\tfi
"""
new = """\t\tif [ -n \"$dashboard_repo\" -a ! -d \"$RUN_DIR/ui\" ]; then
\t\t\tpack=\"$HM_DIR/resources/$(echo \"$dashboard_repo\" | sed 's|\\W|_|g').tgz\"
\t\t\trm -rf \"$RUN_DIR/\"*-gh-pages
\t\t\tif ! tar -xzf \"$pack\" -C \"$RUN_DIR/\"; then
\t\t\t\tlog \"Error: failed to unpack dashboard $pack\"
\t\t\t\treturn 1
\t\t\tfi
\t\t\tmv \"$RUN_DIR/\"*-gh-pages/ \"$RUN_DIR/ui/\" || {
\t\t\t\tlog \"Error: dashboard archive has no gh-pages directory\"
\t\t\t\treturn 1
\t\t\t}
\t\t\tif [ ! -f \"$RUN_DIR/ui/index.html\" ]; then
\t\t\t\tlog \"Error: dashboard index.html missing after unpack\"
\t\t\t\trm -rf \"$RUN_DIR/ui\"
\t\t\t\treturn 1
\t\t\tfi
\t\tfi
"""
if old not in text:
    raise SystemExit("dashboard unpack block not found in fchomo init script")
path.write_text(text.replace(old, new, 1))
PY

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

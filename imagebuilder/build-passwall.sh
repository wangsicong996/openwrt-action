#!/bin/bash
# Compile only Passwall against an already prepared SDK.
set -euo pipefail

source "$(dirname "$0")/lib.sh"
init_paths
require_prepared_sdk

PASSWALL_PACKAGES_URL="${PASSWALL_PACKAGES_URL:-https://github.com/Openwrt-Passwall/openwrt-passwall-packages.git}"
PASSWALL_PACKAGES_REF="${PASSWALL_PACKAGES_REF:-main}"
PASSWALL_LUCI_URL="${PASSWALL_LUCI_URL:-https://github.com/Openwrt-Passwall/openwrt-passwall.git}"
PASSWALL_LUCI_REF="${PASSWALL_LUCI_REF:-main}"
OUT="${DIST}/passwall"

cd "$SDK_DIR"
restore_kernel_tree
install_luci_host
{
    echo "src-git passwall_packages ${PASSWALL_PACKAGES_URL};${PASSWALL_PACKAGES_REF}"
    echo "src-git passwall_luci ${PASSWALL_LUCI_URL};${PASSWALL_LUCI_REF}"
    grep -v -E 'passwall_packages|passwall_luci' feeds.conf.default
} > feeds.conf.default.tmp
mv feeds.conf.default.tmp feeds.conf.default

echo "Passwall packages: ${PASSWALL_PACKAGES_URL} ${PASSWALL_PACKAGES_REF}"
echo "Passwall luci: ${PASSWALL_LUCI_URL} ${PASSWALL_LUCI_REF}"
./scripts/feeds update passwall_packages
./scripts/feeds update passwall_luci
./scripts/feeds install -a -p passwall_packages
./scripts/feeds install luci-app-passwall

xray_mk="feeds/passwall_packages/xray-core/Makefile"
if [ ! -f "$xray_mk" ]; then
    echo "ERROR: xray-core Makefile missing"
    exit 1
fi
sed -i 's|PKG_BUILD_DEPENDS:=golang/host|PKG_BUILD_DEPENDS:=golang1.27/host|' "$xray_mk"
if ! grep -q 'PKG_BUILD_DEPENDS:=golang1.27/host' "$xray_mk"; then
    echo "ERROR: failed to point xray-core at Go 1.27"
    exit 1
fi

cp "$GITHUB_WORKSPACE/imagebuilder/sdk-passwall.config" .config
make defconfig

echo "Passwall options after defconfig:"
grep -E 'passwall|sing-box|xray-core|Geoview|Simple_Obfs|V2ray_Plugin|Iptables_Transparent|SmartDNS|Shadowsocks_Rust' .config | grep -v '^#' || true
unwanted_passwall=(
    CONFIG_PACKAGE_luci-app-passwall_INCLUDE_Geoview=y
    CONFIG_PACKAGE_luci-app-passwall_INCLUDE_V2ray_Plugin=y
    CONFIG_PACKAGE_luci-app-passwall_INCLUDE_SmartDNS=y
    CONFIG_PACKAGE_luci-app-passwall_INCLUDE_Simple_Obfs=y
    CONFIG_PACKAGE_luci-app-passwall_INCLUDE_Shadowsocks_Rust_Client=y
    CONFIG_PACKAGE_luci-app-passwall_Iptables_Transparent_Proxy=y
)
for sym in "${unwanted_passwall[@]}"; do
    if grep -q "^${sym}" .config; then
        echo "ERROR: unwanted Passwall option re-selected: ${sym}"
        exit 1
    fi
done

BUILD_TARGETS=(
    package/luci-app-passwall/compile
    package/sing-box/compile
    package/xray-core/compile
    package/chinadns-ng/compile
    package/v2ray-geodata/compile
    package/shadowsocksr-libev/compile
    package/ipt2socks/compile
    package/dns2socks/compile
    package/microsocks/compile
    package/tcping/compile
)
DOWNLOAD_TARGETS=("${BUILD_TARGETS[@]/\/compile/\/download}")
echo "Downloading sources for: ${DOWNLOAD_TARGETS[*]}"
make "${DOWNLOAD_TARGETS[@]}" -j8
echo "$(nproc) threads compile Passwall"
make "${BUILD_TARGETS[@]}" -j"$(nproc)" || make "${BUILD_TARGETS[@]}" -j1 V=s

rm -rf "$OUT"
mkdir -p "$OUT"
found=0
while IFS= read -r -d '' pkg; do
    cp -v "$pkg" "$OUT/"
    found=1
done < <(find bin/packages -type f \( -name '*.apk' -o -name '*.ipk' \) \
    \( -path '*/passwall_packages/*' -o -path '*/passwall_luci/*' \
    -o -name 'luci-app-passwall*' -o -name 'luci-i18n-passwall*' \
    -o -name 'sing-box*' -o -name 'xray-core*' -o -name 'Xray-core*' \
    -o -name 'chinadns-ng*' -o -name 'v2ray-geo*' \
    -o -name 'shadowsocksr-libev*' -o -name 'ipt2socks*' \
    -o -name 'dns2socks*' -o -name 'microsocks*' -o -name 'tcping*' \) -print0)
if [ "$found" != "1" ]; then
    echo "ERROR: SDK produced no Passwall packages"
    find bin/packages -type f | head -50 || true
    exit 1
fi
require_pkg "$OUT" luci-app-passwall
require_pkg "$OUT" sing-box
require_pkg "$OUT" xray-core
packages_sha="$(git -C feeds/passwall_packages rev-parse HEAD)"
luci_sha="$(git -C feeds/passwall_luci rev-parse HEAD)"
cat > "$OUT/source.txt" << EOF
packages_sha=${packages_sha}
luci_sha=${luci_sha}
EOF
echo "Passwall packages:"
ls -lh "$OUT"

#!/bin/bash
# Install already built Passwall and fchomo packages into the official ImageBuilder.
set -euo pipefail

source "$(dirname "$0")/lib.sh"
init_paths

PACKAGES_FILE="${PACKAGES_FILE:-imagebuilder/packages-2512.txt}"
if [[ "$PACKAGES_FILE" != /* ]]; then
    PACKAGES_FILE="${GITHUB_WORKSPACE}/${PACKAGES_FILE}"
fi
if [ ! -f "$PACKAGES_FILE" ]; then
    echo "ERROR: packages file not found: $PACKAGES_FILE"
    exit 1
fi
if [ ! -d "${DIST}/passwall" ] || [ ! -d "${DIST}/fchomo" ]; then
    echo "ERROR: dist/passwall and dist/fchomo are both required."
    echo "Run Build Passwall and Build fchomo before assembling the image."
    exit 1
fi

download_extract 'openwrt-imagebuilder-' "$IB_DIR"
mkdir -p "$IB_DIR/packages"
find "${DIST}/passwall" "${DIST}/fchomo" -type f \( -name '*.apk' -o -name '*.ipk' \) -exec cp -v {} "$IB_DIR/packages/" \;
require_pkg "$IB_DIR/packages" luci-app-passwall
require_pkg "$IB_DIR/packages" sing-box
require_pkg "$IB_DIR/packages" xray-core
require_pkg "$IB_DIR/packages" mihomo
require_pkg "$IB_DIR/packages" luci-app-fchomo

bash "$GITHUB_WORKSPACE/imagebuilder/prepare-files.sh" "$FILES_DIR"

PACKAGES="$(grep -vE '^\s*(#|$)' "$PACKAGES_FILE" | tr '\n' ' ')"
filtered=""
for p in $PACKAGES; do
    case "$p" in
        luci-app-passwall|luci-i18n-passwall-zh-cn|sing-box|xray-core|chinadns-ng|v2ray-geoip|v2ray-geosite|shadowsocksr-libev-*|ipt2socks|dns2socks|dns2tcp|microsocks|tcping|luci-app-fchomo|luci-i18n-fchomo-zh-cn|mihomo)
            if pkg_present "$IB_DIR/packages" "$p"; then
                filtered="$filtered $p"
            else
                echo "WARNING: skip $p (package file not present)"
            fi
            ;;
        *)
            filtered="$filtered $p"
            ;;
    esac
done
PACKAGES="$filtered"
echo "ImageBuilder PROFILE=$PROFILE PACKAGES=$PACKAGES"

cd "$IB_DIR"
if ls packages/*.apk >/dev/null 2>&1; then
    APK_BIN="$IB_DIR/staging_dir/host/bin/apk"
    if [ ! -x "$APK_BIN" ]; then
        echo "ERROR: local apk packages exist but ImageBuilder apk tool is missing"
        exit 1
    fi
    echo "Generating local apk index"
    # SDK packages are signed with the SDK key, and the ImageBuilder packages
    # are signed with the release key. apk rejects both unless this flag is set.
    # ImageBuilder's own package_index target uses the same flag.
    (cd packages && "$APK_BIN" mkndx --allow-untrusted --output packages.adb ./*.apk)
fi
make image \
    PROFILE="$PROFILE" \
    PACKAGES="$PACKAGES" \
    FILES="$FILES_DIR" \
    ROOTFS_PARTSIZE="$ROOTFS_PARTSIZE"

OUT="$IB_DIR/bin/targets/${TARGET}/${SUBTARGET}"
ls -lh "$OUT"
if [ -f "$OUT/sha256sums" ]; then
    cat "$OUT/sha256sums"
fi

shopt -s nullglob
for f in "$OUT"/*ext4-combined-efi.img.gz \
         "$OUT"/*ext4-combined.img.gz \
         "$OUT"/*squashfs-combined*.img.gz \
         "$OUT"/sha256sums \
         "$OUT"/*.buildinfo \
         "$OUT"/*.manifest \
         "$OUT"/profiles.json; do
    [ -f "$f" ] && cp "$f" "$FW_DIR/"
done
echo "Firmware artifacts:"
ls -lh "$FW_DIR"
if ! ls "$FW_DIR"/*ext4-combined-efi.img.gz >/dev/null 2>&1; then
    echo "ERROR: ext4-combined-efi image missing"
    ls -la "$OUT" || true
    exit 1
fi
if ! ls "$FW_DIR"/*squashfs-combined-efi.img.gz >/dev/null 2>&1; then
    echo "ERROR: squashfs-combined-efi image missing"
    echo "This is the image uploaded in LuCI to upgrade an existing OpenWrt."
    ls -la "$OUT" || true
    exit 1
fi

# Images are already gzipped. A later Actions upload must not recompress them.
# GitHub Release and artifact uploads reject a single file at 2GB. The toolchain
# upload that previously succeeded split at 1900M; do the same here.
MAX_BYTES=$((1900 * 1024 * 1024))
for f in "$FW_DIR"/*.img.gz; do
    [ -f "$f" ] || continue
    size="$(stat -c%s "$f")"
    echo "$(basename "$f") ${size} bytes"
    if [ "$size" -ge "$MAX_BYTES" ]; then
        echo "Splitting $(basename "$f") into 1900M parts"
        split -d -b 1900M "$f" "${f}."
        rm -f "$f"
    fi
done

cat > "$FW_DIR/UPGRADE.txt" << 'EOF'
在已经装好的 OpenWrt 里升级：系统 -> 备份与升级 -> 刷写新的固件镜像。
上传文件名里带 squashfs-combined-efi.img.gz 的那一个。它比整盘镜像小，适合网页上传。

ext4-combined-efi.img.gz 是整盘镜像，用来写入新硬盘，不要拿它在网页里升级。

如果某个文件被拆成 .img.gz.00、.img.gz.01，先在电脑上拼回去再上传：
  cat 文件名.img.gz.00 文件名.img.gz.01 > 文件名.img.gz
EOF

echo "Firmware ready to upload:"
ls -lh "$FW_DIR"

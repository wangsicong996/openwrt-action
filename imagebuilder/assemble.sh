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
ASSEMBLE_PACKAGES="${ASSEMBLE_PACKAGES:-both}"
case "$ASSEMBLE_PACKAGES" in
    both|passwall|fchomo) ;;
    *)
        echo "ERROR: ASSEMBLE_PACKAGES must be both, passwall, or fchomo"
        exit 1
        ;;
esac

sources=()
if [ "$ASSEMBLE_PACKAGES" = "both" ] || [ "$ASSEMBLE_PACKAGES" = "passwall" ]; then
    if [ ! -d "${DIST}/passwall" ]; then
        echo "ERROR: dist/passwall is required. Run Build Passwall first."
        exit 1
    fi
    sources+=("${DIST}/passwall")
fi
if [ "$ASSEMBLE_PACKAGES" = "both" ] || [ "$ASSEMBLE_PACKAGES" = "fchomo" ]; then
    if [ ! -d "${DIST}/fchomo" ]; then
        echo "ERROR: dist/fchomo is required. Run Build fchomo first."
        exit 1
    fi
    sources+=("${DIST}/fchomo")
fi

# Only the packages we built. ImageBuilder already ships base-files and others
# whose versions contain '~'; those install from the official repository.
python3 "$GITHUB_WORKSPACE/imagebuilder/fix-apk-tilde.py" "${sources[@]}"
if find "${sources[@]}" -name '*.apk' -name '*~*' | grep -q .; then
    echo "ERROR: built apk filenames still contain '~', ImageBuilder cannot fetch them"
    find "${sources[@]}" -name '*.apk' -name '*~*'
    exit 1
fi

download_extract 'openwrt-imagebuilder-' "$IB_DIR"
mkdir -p "$IB_DIR/packages"
find "${sources[@]}" -type f \( -name '*.apk' -o -name '*.ipk' \) -exec cp -v {} "$IB_DIR/packages/" \;
if [ "$ASSEMBLE_PACKAGES" = "both" ] || [ "$ASSEMBLE_PACKAGES" = "passwall" ]; then
    require_pkg "$IB_DIR/packages" luci-app-passwall
    require_pkg "$IB_DIR/packages" sing-box
    require_pkg "$IB_DIR/packages" xray-core
fi
if [ "$ASSEMBLE_PACKAGES" = "both" ] || [ "$ASSEMBLE_PACKAGES" = "fchomo" ]; then
    require_pkg "$IB_DIR/packages" mihomo
    require_pkg "$IB_DIR/packages" luci-app-fchomo
fi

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
# Drop the stock index. make image signs a new one with keys/local-private-key.pem.
# An index we sign ourselves is opened as UNTRUSTED, so apk sees none of the
# packages that were copied into packages/.
rm -f packages/packages.adb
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

case "$ASSEMBLE_PACKAGES" in
    passwall)
        echo "这次镜像只放入最近一次成功的 Passwall 包，没有 FullCombo Shark。" >> "$FW_DIR/UPGRADE.txt"
        ;;
    fchomo)
        echo "这次镜像只放入最近一次成功的 FullCombo Shark 包，没有 Passwall。" >> "$FW_DIR/UPGRADE.txt"
        ;;
    *)
        echo "这次镜像放入最近一次成功的 Passwall 和 FullCombo Shark 包。" >> "$FW_DIR/UPGRADE.txt"
        ;;
esac

echo "Firmware ready to upload:"
ls -lh "$FW_DIR"

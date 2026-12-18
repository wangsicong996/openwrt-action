#!/bin/bash
# Overlay for official ImageBuilder (banner, LAN IP, model name).
set -euo pipefail

DEST="${1:?usage: prepare-files.sh DEST_DIR}"
ROOT="$GITHUB_WORKSPACE"
mkdir -p "$DEST/etc/uci-defaults" "$DEST/etc/hotplug.d/iface"

cp "$ROOT/data/etc/banner" "$DEST/etc/banner"
cp "$ROOT/data/etc/model.sh" "$DEST/etc/model.sh"
chmod 0755 "$DEST/etc/model.sh"
cp "$ROOT/data/etc/92-ula-prefix" "$DEST/etc/hotplug.d/iface/92-ula-prefix"
chmod 0755 "$DEST/etc/hotplug.d/iface/92-ula-prefix"

cat > "$DEST/etc/uci-defaults/99-lan-ip" << 'EOF'
#!/bin/sh
# Fresh install only. A sysupgrade that keeps settings restores the old
# /etc/config/network, then runs this script again. Host keys are part of
# that backup and do not exist yet on a first boot, so their presence means
# the saved LAN address must be left alone.
if [ -s /etc/dropbear/dropbear_ed25519_host_key ] \
	|| [ -s /etc/dropbear/dropbear_rsa_host_key ] \
	|| [ -s /etc/uhttpd.key ]; then
	exit 0
fi
uci -q set network.lan.ipaddr='192.168.2.1'
uci -q commit network
exit 0
EOF
chmod 0755 "$DEST/etc/uci-defaults/99-lan-ip"

install -D -m 0644 "$ROOT/data/usr/share/luci/menu.d/luci-app-localpkg.json" \
    "$DEST/usr/share/luci/menu.d/luci-app-localpkg.json"
install -D -m 0644 "$ROOT/data/usr/share/rpcd/acl.d/luci-app-localpkg.json" \
    "$DEST/usr/share/rpcd/acl.d/luci-app-localpkg.json"
install -D -m 0644 "$ROOT/data/www/luci-static/resources/view/localpkg.js" \
    "$DEST/www/luci-static/resources/view/localpkg.js"
install -D -m 0755 "$ROOT/data/usr/libexec/localpkg-install" \
    "$DEST/usr/libexec/localpkg-install"

echo "ImageBuilder files overlay ready: $DEST"

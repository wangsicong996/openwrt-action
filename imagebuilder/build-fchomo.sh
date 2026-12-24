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

# Keep an already extracted dashboard in the package. If the router tar
# cannot unpack the archive, mihomo serves these files instead.
DASH_TMP="$WORK/zashboard-ui"
UI_DIR="$SDK_DIR/package/openwrt-fchomo/luci-app-fchomo/root/usr/share/fchomo/ui"
rm -rf "$DASH_TMP" "$UI_DIR"
mkdir -p "$DASH_TMP" "$UI_DIR"
tar -C "$DASH_TMP" -xzf "$FCHOMO_ETC/resources/zephyruso_zashboard.tgz"
dash_src=""
for dashdir in "$DASH_TMP/"*-gh-pages; do
	if [ -f "$dashdir/index.html" ]; then
		dash_src="$dashdir"
		break
	fi
done
if [ -z "$dash_src" ]; then
	echo "ERROR: zashboard archive did not contain index.html"
	find "$DASH_TMP" -maxdepth 2 -type f | head -40 || true
	exit 1
fi
cp -a "$dash_src/." "$UI_DIR/"
rm -rf "$DASH_TMP"
test -f "$UI_DIR/index.html"

# LuCI only draws an option title when it is a plain string. The blue
# span titles never appeared, and the star titles are not wanted.
python3 - << 'PY'
from pathlib import Path
path = Path("package/openwrt-fchomo/luci-app-fchomo/htdocs/luci-static/resources/view/fchomo/global.js")
text = path.read_text()
repls = [
    ("E('span', { 'style': 'color:#4da3ff' }, _('客户端状态(mihomo是否启动)'))", "_('客户端状态(mihomo是否启动)')"),
    ("_('客户端状态(mihomo是否启动)⭐')", "_('客户端状态(mihomo是否启动)')"),
    ("_('Client status')", "_('客户端状态(mihomo是否启动)')"),
    ("E('span', { 'style': 'color:#4da3ff' }, _('面板版本(切换节点用)'))", "_('面板版本(切换节点用)')"),
    ("_('面板版本(切换节点用)⭐')", "_('面板版本(切换节点用)')"),
    ("_('Dashboard version')", "_('面板版本(切换节点用)')"),
    ("E('span', { 'style': 'color:#4da3ff' }, _('运行规则(全局or规则)'))", "_('运行规则(全局or规则)')"),
    ("_('运行规则(全局or规则)⭐')", "_('运行规则(全局or规则)')"),
    ("_('Operation mode')", "_('运行规则(全局or规则)')"),
    ("E('span', { 'style': 'color:#4da3ff' }, _('api令牌(必须填写)'))", "_('api令牌(必须填写)')"),
    ("_('api令牌(必须填写)⭐')", "_('api令牌(必须填写)')"),
    ("_('API secret')", "_('api令牌(必须填写)')"),
]
for old, new in repls:
    text = text.replace(old, new)
if "⭐" in text or "color:#4da3ff" in text:
    raise SystemExit("dashboard labels still contain a star or a blue span")
if "_('客户端状态(mihomo是否启动)')" not in text:
    raise SystemExit("client status label was not restored")
# Tab titles stay unchanged. Only in-page option titles are rewritten.
# If the cloned view does not already force the label, add the same
# fallback used by the local source. LuCI skips a title that is not a string.
if "widget.cbid.fchomo.%s._client_status" not in text:
    needle = "\t\tso = ss.option(form.DummyValue, '_client_status', _('客户端状态(mihomo是否启动)'));\n\t\tso.cfgvalue = function() { return hm.renderStatus('_client_bar', CisRunning ? { ...CclashAPI, dashboard_repo: dashboard_repo } : false, 'mihomo-c') }\n"
    insert = needle + """\t\tso.render = function(option_index, section_id, in_table) {
\t\t\treturn Promise.resolve(form.DummyValue.prototype.render.call(this, option_index, section_id, in_table)).then((node) => {
\t\t\t\tif (in_table || (node.firstElementChild && node.firstElementChild.classList.contains('cbi-value-title')))
\t\t\t\t\treturn node;

\t\t\t\tconst field = E('div', { 'class': 'cbi-value-field' });
\t\t\t\twhile (node.firstChild)
\t\t\t\t\tfield.appendChild(node.firstChild);
\t\t\t\tnode.appendChild(E('label', {
\t\t\t\t\t'class': 'cbi-value-title',
\t\t\t\t\t'for': 'widget.cbid.fchomo.%s._client_status'.format(section_id)
\t\t\t\t}, _('客户端状态(mihomo是否启动)')));
\t\t\t\tnode.appendChild(field);
\t\t\t\treturn node;
\t\t\t});
\t\t};
"""
    if needle not in text:
        raise SystemExit("client status option block not found")
    text = text.replace(needle, insert, 1)
path.write_text(text)
PY

# Unpack the dashboard before the client config is generated. A partial
# archive is discarded. If index.html is still missing, generate_client.uc
# points external-ui at the files shipped in the package. A dashboard
# failure must not stop mihomo.
python3 - << 'PY'
from pathlib import Path

path = Path("package/openwrt-fchomo/luci-app-fchomo/root/etc/init.d/fchomo")
text = path.read_text()
deploy = """\t\t# Deploy Clash API Dashboard before the config is generated, so
\t\t# external-ui can point at a directory that already has index.html.
\t\tlocal dashboard_repo
\t\tconfig_get dashboard_repo "api" "dashboard_repo" ""

\t\tif [ -n "$dashboard_repo" ]; then
\t\t\tpack="$HM_DIR/resources/$(echo "$dashboard_repo" | sed 's|\\W|_|g').tgz"
\t\t\tif [ ! -f "$RUN_DIR/ui/index.html" ]; then
\t\t\t\trm -rf "$RUN_DIR/ui" "$RUN_DIR/ui-unpack"
\t\t\t\tfor dashdir in "$RUN_DIR/"*-gh-pages; do
\t\t\t\t\t[ -d "$dashdir" ] && rm -rf "$dashdir"
\t\t\t\tdone
\t\t\t\ttar_bin="tar"
\t\t\t\t[ -x /usr/bin/tar ] && tar_bin="/usr/bin/tar"
\t\t\t\tif [ -s "$pack" ]; then
\t\t\t\t\tmkdir -p "$RUN_DIR/ui-unpack"
\t\t\t\t\tif "$tar_bin" -xzf "$pack" -C "$RUN_DIR/ui-unpack" >>"$LOG_PATH" 2>&1; then
\t\t\t\t\t\tfor dashdir in "$RUN_DIR/ui-unpack/"*-gh-pages; do
\t\t\t\t\t\t\tif [ -f "$dashdir/index.html" ]; then
\t\t\t\t\t\t\t\tmv "$dashdir" "$RUN_DIR/ui"
\t\t\t\t\t\t\t\tbreak
\t\t\t\t\t\t\tfi
\t\t\t\t\t\tdone
\t\t\t\t\telse
\t\t\t\t\t\tlog "Error: $tar_bin failed to unpack dashboard $pack"
\t\t\t\t\tfi
\t\t\t\t\trm -rf "$RUN_DIR/ui-unpack"
\t\t\t\tfi
\t\t\t\t# A partial archive must not be published. The package already
\t\t\t\t# contains the extracted dashboard on the root disk.
\t\t\t\tif [ ! -f "$RUN_DIR/ui/index.html" ]; then
\t\t\t\t\tlog "Error: dashboard index.html missing after unpack"
\t\t\t\t\trm -rf "$RUN_DIR/ui"
\t\t\t\tfi
\t\t\tfi
\t\tfi

"""
start = text.find("\t\t# Deploy Clash API Dashboard")
if start < 0:
    raise SystemExit("dashboard unpack block not found in fchomo init script")
ends = []
for marker in (
    "\t\t# Generate/Validate client config\n",
    "\t\t# Generate runtime ruleset\n",
):
    pos = text.find(marker, start + 1)
    if pos > start:
        ends.append(pos)
if not ends:
    raise SystemExit("dashboard unpack block end not found in fchomo init script")
text = text[:start] + text[min(ends):]
marker = "\t\t# Generate/Validate client config\n"
pos = text.find(marker)
if pos < 0:
    raise SystemExit("client config generation block not found in fchomo init script")
text = text[:pos] + deploy + text[pos:]
text = text.replace(
    '\t# Remove Clash API Dashboard\n\trm -rf "$RUN_DIR/ui"\n',
    '\t# Remove Clash API Dashboard\n\trm -rf "$RUN_DIR/ui" "$RUN_DIR/ui-unpack"\n',
    1,
)
if "ui-unpack" not in text or text.find("# Deploy Clash API Dashboard") > text.find("# Generate/Validate client config"):
    raise SystemExit("dashboard unpack was not moved ahead of client config generation")
path.write_text(text)

client = Path("package/openwrt-fchomo/luci-app-fchomo/root/usr/share/fchomo/generate_client.uc")
client_text = client.read_text()
client_text = client_text.replace(
    "import { readfile, writefile } from 'fs';",
    "import { readfile, writefile, stat } from 'fs';",
    1,
)
client_text = client_text.replace(
    "HM_DIR, RUN_DIR, PRESET_OUTBOUND, RULES_LOGICAL_TYPE",
    "HM_DIR, RUN_DIR, SDL_DIR, PRESET_OUTBOUND, RULES_LOGICAL_TYPE",
    1,
)
old_ui = 'config["external-ui"] = RUN_DIR + \'/ui\';'
new_ui = """let dashboard_ui = RUN_DIR + '/ui';
if (stat(dashboard_ui + '/index.html') == null && stat(SDL_DIR + '/ui/index.html') != null)
	dashboard_ui = SDL_DIR + '/ui';
config["external-ui"] = dashboard_ui;"""
if old_ui in client_text:
    client_text = client_text.replace(old_ui, new_ui, 1)
elif "dashboard_ui = SDL_DIR + '/ui'" not in client_text:
    raise SystemExit("external-ui assignment not found")
if "import { readfile, writefile, stat } from 'fs';" not in client_text:
    raise SystemExit("generate_client.uc did not import stat")
if "SDL_DIR" not in client_text.split("from 'fchomo';", 1)[0]:
    raise SystemExit("generate_client.uc did not import SDL_DIR")
client.write_text(client_text)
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
if [ "$(find build_dir -path '*luci-app-fchomo*/usr/share/fchomo/ui/index.html' | wc -l)" -eq 0 ]; then
	echo "ERROR: built luci-app-fchomo does not contain the prebuilt dashboard"
	find build_dir -path '*luci-app-fchomo*' -name 'index.html' | head -20 || true
	exit 1
fi
sha="$(git -C package/openwrt-fchomo rev-parse HEAD)"
printf 'sha=%s\n' "$sha" > "$OUT/source.txt"
echo "fchomo packages:"
ls -lh "$OUT"

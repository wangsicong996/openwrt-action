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

# The LuCI dashboard list is zashboard, metacubexd, yacd-meta and razord-meta.
# Ship every one of them, already extracted, so a panel can be opened even
# when the router tar stops before index.html.
UI_ROOT="$SDK_DIR/package/openwrt-fchomo/luci-app-fchomo/root/usr/share/fchomo/ui"
DASH_STORE="$SDK_DIR/package/openwrt-fchomo/luci-app-fchomo/root/usr/share/fchomo/dash"
rm -rf "$UI_ROOT" "$DASH_STORE"
mkdir -p "$UI_ROOT" "$DASH_STORE" "$FCHOMO_ETC/resources"
for repo in zephyruso/zashboard metacubex/metacubexd metacubex/yacd-meta metacubex/razord-meta; do
	id="$(echo -n "$repo" | sed 's|\W|_|g' | tr 'A-Z' 'a-z')"
	pack="$FCHOMO_ETC/resources/$id.tgz"
	echo "Downloading dashboard $repo"
	curl -fL --retry 5 -o "$WORK/$id.tgz" "https://codeload.github.com/$repo/tar.gz/refs/heads/gh-pages"
	tar -tzf "$WORK/$id.tgz" >/dev/null
	cp "$WORK/$id.tgz" "$pack"
	cp "$WORK/$id.tgz" "$DASH_STORE/$id.tgz"
	rm -f "$WORK/$id.tgz"

	dash_tmp="$WORK/dash-$id"
	rm -rf "$dash_tmp"
	mkdir -p "$dash_tmp" "$UI_ROOT/$id"
	tar -C "$dash_tmp" -xzf "$pack"
	dash_src=""
	if [ -f "$dash_tmp/index.html" ]; then
		dash_src="$dash_tmp"
	else
		for dashdir in "$dash_tmp/"*; do
			if [ -f "$dashdir/index.html" ]; then
				dash_src="$dashdir"
				break
			fi
		done
	fi
	if [ -z "$dash_src" ]; then
		echo "ERROR: $repo archive did not contain index.html"
		find "$dash_tmp" -maxdepth 2 -type f | head -40 || true
		exit 1
	fi
	cp -a "$dash_src/." "$UI_ROOT/$id/"
	rm -rf "$dash_tmp"
	test -f "$UI_ROOT/$id/index.html"

	dash_ver="$(curl -fsSL --retry 3 "https://api.github.com/repos/$repo/releases/latest" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("tag_name") or "")' || true)"
	if [ -z "$dash_ver" ]; then
		dash_ver="$(date -u '+%Y%m%d%H%M')"
	fi
	printf '%s %s %s\n' "$id" "$repo" "$dash_ver" >> "$WORK/dashboard-versions.txt"
done
cp -a "$UI_ROOT/zephyruso_zashboard/." "$UI_ROOT/"
test -f "$UI_ROOT/index.html"
python3 - "$FCHOMO_ETC/resources.json" "$WORK/dashboard-versions.txt" << 'PY'
import json
import sys
from pathlib import Path

resources_path = Path(sys.argv[1])
versions_path = Path(sys.argv[2])
resources = json.loads(resources_path.read_text()) if resources_path.exists() else {}
dashboard = resources.setdefault("dashboard", {})
for line in versions_path.read_text().splitlines():
    dash_id, repo, version = line.split(" ", 2)
    dashboard[dash_id] = {"repo": repo, "version": version}
resources_path.write_text(json.dumps(resources, indent=2) + "\n")
PY
rm -f "$WORK/dashboard-versions.txt"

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
\t\tlocal dashboard_repo dash_id
\t\tconfig_get dashboard_repo "api" "dashboard_repo" "zephyruso/zashboard"
\t\tdash_id="$(echo "$dashboard_repo" | sed 's|\\W|_|g')"

\t\tfor bundled in zephyruso_zashboard metacubex_metacubexd metacubex_yacd_meta metacubex_razord_meta; do
\t\t\tif [ ! -s "$HM_DIR/resources/$bundled.tgz" ] && [ -s "$SDL_DIR/dash/$bundled.tgz" ]; then
\t\t\t\tmkdir -p "$HM_DIR/resources"
\t\t\t\tcp "$SDL_DIR/dash/$bundled.tgz" "$HM_DIR/resources/$bundled.tgz"
\t\t\tfi
\t\tdone

\t\tif [ -n "$dashboard_repo" ]; then
\t\t\tpack="$HM_DIR/resources/$dash_id.tgz"
\t\t\tif [ ! -f "$RUN_DIR/ui/index.html" ] || [ "$(cat "$RUN_DIR/ui.repo" 2>/dev/null)" != "$dash_id" ]; then
\t\t\t\trm -rf "$RUN_DIR/ui" "$RUN_DIR/ui-unpack" "$RUN_DIR/ui.repo"
\t\t\t\ttar_bin="tar"
\t\t\t\t[ -x /usr/bin/tar ] && tar_bin="/usr/bin/tar"
\t\t\t\tif [ -s "$pack" ]; then
\t\t\t\t\tmkdir -p "$RUN_DIR/ui-unpack"
\t\t\t\t\tif "$tar_bin" -xzf "$pack" -C "$RUN_DIR/ui-unpack" >>"$LOG_PATH" 2>&1; then
\t\t\t\t\t\tif [ -f "$RUN_DIR/ui-unpack/index.html" ]; then
\t\t\t\t\t\t\tmv "$RUN_DIR/ui-unpack" "$RUN_DIR/ui"
\t\t\t\t\t\telse
\t\t\t\t\t\t\tfor dashdir in "$RUN_DIR/ui-unpack/"*; do
\t\t\t\t\t\t\t\tif [ -f "$dashdir/index.html" ]; then
\t\t\t\t\t\t\t\t\tmv "$dashdir" "$RUN_DIR/ui"
\t\t\t\t\t\t\t\t\tbreak
\t\t\t\t\t\t\t\tfi
\t\t\t\t\t\t\tdone
\t\t\t\t\t\tfi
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
\t\t\t\telse
\t\t\t\t\techo "$dash_id" > "$RUN_DIR/ui.repo"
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
    '\t# Remove Clash API Dashboard\n\trm -rf "$RUN_DIR/ui" "$RUN_DIR/ui-unpack" "$RUN_DIR/ui.repo"\n',
    1,
)
text = text.replace(
    '\t# Remove Clash API Dashboard\n\trm -rf "$RUN_DIR/ui" "$RUN_DIR/ui-unpack"\n',
    '\t# Remove Clash API Dashboard\n\trm -rf "$RUN_DIR/ui" "$RUN_DIR/ui-unpack" "$RUN_DIR/ui.repo"\n',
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
new_ui = """let dash_repo = uci.get(uciconf, uciapi, 'dashboard_repo') || 'zephyruso/zashboard';
let dash_id = replace(dash_repo, /[^A-Za-z0-9_]/g, '_');
let dashboard_ui = RUN_DIR + '/ui';
if (stat(dashboard_ui + '/index.html') == null) {
	let packaged_ui = SDL_DIR + '/ui/' + dash_id;
	if (stat(packaged_ui + '/index.html') != null)
		dashboard_ui = packaged_ui;
	else if (stat(SDL_DIR + '/ui/index.html') != null)
		dashboard_ui = SDL_DIR + '/ui';
}
config["external-ui"] = dashboard_ui;"""
old_ui = 'config["external-ui"] = RUN_DIR + \'/ui\';'
prev_ui = """let dashboard_ui = RUN_DIR + '/ui';
if (stat(dashboard_ui + '/index.html') == null && stat(SDL_DIR + '/ui/index.html') != null)
	dashboard_ui = SDL_DIR + '/ui';
config["external-ui"] = dashboard_ui;"""
if "let dash_id = replace(dash_repo" in client_text:
    pass
elif old_ui in client_text:
    client_text = client_text.replace(old_ui, new_ui, 1)
elif prev_ui in client_text:
    client_text = client_text.replace(prev_ui, new_ui, 1)
else:
    raise SystemExit("external-ui assignment not found")
client_text = client_text.replace(
    'config["external-ui-url"] = `https://codeload.github.com/${uci.get(uciconf, uciapi, \'dashboard_repo\')}/zip/refs/heads/gh-pages`;',
    'config["external-ui-url"] = `https://codeload.github.com/${dash_repo}/zip/refs/heads/gh-pages`;',
    1,
)
if "import { readfile, writefile, stat } from 'fs';" not in client_text:
    raise SystemExit("generate_client.uc did not import stat")
if "SDL_DIR" not in client_text.split("from 'fchomo';", 1)[0]:
    raise SystemExit("generate_client.uc did not import SDL_DIR")
client.write_text(client_text)

rpcd = Path("package/openwrt-fchomo/luci-app-fchomo/root/usr/share/rpcd/ucode/luci.fchomo")
rpcd_text = rpcd.read_text()
old_ver = """\t\t\t\tfor (let obj in values(versions))
\t\t\t\t\tif (obj.repo === req.args?.repo)
\t\t\t\t\t\treturn { version: obj.version };

\t\t\t\treturn { version: null };"""
new_ver = """\t\t\t\tif (versions) {
\t\t\t\t\tfor (let obj in values(versions))
\t\t\t\t\t\tif (obj.repo === req.args?.repo)
\t\t\t\t\t\t\treturn { version: obj.version };
\t\t\t\t}

\t\t\t\tconst dash_id = replace(req.args.repo, /[^A-Za-z0-9_]/g, '_');
\t\t\t\tif (lstat(`${SDL_DIR}/ui/${dash_id}/index.html`))
\t\t\t\t\treturn { version: '自带' };

\t\t\t\treturn { version: null };"""
if "SDL_DIR}/ui/${dash_id}/index.html" not in rpcd_text:
    if old_ver not in rpcd_text:
        raise SystemExit("dashboard version lookup not found")
    rpcd.write_text(rpcd_text.replace(old_ver, new_ver, 1))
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
for dash_id in zephyruso_zashboard metacubex_metacubexd metacubex_yacd_meta metacubex_razord_meta; do
	if [ "$(find build_dir -path "*luci-app-fchomo*/usr/share/fchomo/ui/$dash_id/index.html" | wc -l)" -eq 0 ]; then
		echo "ERROR: built luci-app-fchomo does not contain dashboard $dash_id"
		find build_dir -path '*luci-app-fchomo*' -name 'index.html' | head -20 || true
		exit 1
	fi
done
sha="$(git -C package/openwrt-fchomo rev-parse HEAD)"
printf 'sha=%s\n' "$sha" > "$OUT/source.txt"
echo "fchomo packages:"
ls -lh "$OUT"

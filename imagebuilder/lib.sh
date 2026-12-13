# Shared paths and download helpers for the 25.12 x86_64 SDK scripts.

init_paths() {
    : "${RELEASE:?RELEASE is required, e.g. 25.12.6}"
    : "${GITHUB_WORKSPACE:?GITHUB_WORKSPACE is required}"
    TARGET="${TARGET:-x86}"
    SUBTARGET="${SUBTARGET:-64}"
    PROFILE="${PROFILE:-generic}"
    ROOTFS_PARTSIZE="${ROOTFS_PARTSIZE:-768}"
    WORK="${GITHUB_WORKSPACE}/workspace"
    SDK_DIR="${WORK}/sdk"
    IB_DIR="${WORK}/imagebuilder"
    FILES_DIR="${WORK}/ib-files"
    FW_DIR="${GITHUB_WORKSPACE}/firmware"
    DIST="${GITHUB_WORKSPACE}/dist"
    DL_BASE="https://downloads.openwrt.org/releases/${RELEASE}/targets/${TARGET}/${SUBTARGET}"
    mkdir -p "$WORK" "$FW_DIR" "$DIST"
}

fetch_sha256sums() {
    echo "Fetching index from $DL_BASE"
    curl -fsSL "$DL_BASE/sha256sums" -o "$WORK/sha256sums"
}

pick_tarball() {
    local needle="$1"
    awk -v needle="$needle" '{
        f = $2
        sub(/^\*/, "", f)
        if (index(f, needle) == 1) { print f; exit }
    }' "$WORK/sha256sums"
}

download_extract() {
    local needle="$1"
    local dest="$2"
    fetch_sha256sums
    local tarname
    tarname="$(pick_tarball "$needle")"
    if [ -z "$tarname" ]; then
        echo "ERROR: $needle tarball not found in $DL_BASE/sha256sums"
        grep -e "$needle" "$WORK/sha256sums" || true
        exit 1
    fi
    echo "Downloading $tarname"
    curl -fL --retry 5 -o "$WORK/$tarname" "$DL_BASE/$tarname"
    rm -rf "$dest"
    tar --zstd -xf "$WORK/$tarname" -C "$WORK"
    rm -f "$WORK/$tarname"
    local extracted="" d
    for d in "$WORK"/${needle}*; do
        [ -d "$d" ] || continue
        extracted="$d"
        break
    done
    if [ -z "$extracted" ]; then
        echo "ERROR: extracted directory for $needle not found"
        exit 1
    fi
    mv "$extracted" "$dest"
}

kernel_tree_ready() {
    local f
    for f in "$SDK_DIR"/build_dir/target-*/linux-*/linux-*/modules.builtin; do
        if [ -f "$f" ] && [ -f "${f%/modules.builtin}/.config" ]; then
            return 0
        fi
    done
    return 1
}

# The official SDK ships a prepared kernel tree. Later package builds need
# linux-*/.config and modules.builtin. They are not rebuilt here.
restore_kernel_tree() {
    if kernel_tree_ready; then
        echo "SDK kernel tree is present"
        return 0
    fi
    echo "SDK kernel tree is missing; restoring it from the official SDK"
    fetch_sha256sums
    local tarname extracted d
    tarname="$(pick_tarball 'openwrt-sdk-')"
    if [ -z "$tarname" ]; then
        echo "ERROR: openwrt-sdk tarball not found"
        exit 1
    fi
    curl -fL --retry 5 -o "$WORK/$tarname" "$DL_BASE/$tarname"
    rm -rf "$WORK/sdk-kernel"
    mkdir -p "$WORK/sdk-kernel"
    tar --zstd -xf "$WORK/$tarname" -C "$WORK/sdk-kernel"
    rm -f "$WORK/$tarname"
    extracted=""
    for d in "$WORK"/sdk-kernel/openwrt-sdk-*; do
        [ -d "$d/build_dir" ] || continue
        extracted="$d"
        break
    done
    if [ -z "$extracted" ]; then
        echo "ERROR: official SDK build_dir not found"
        exit 1
    fi
    rm -rf "$SDK_DIR/build_dir"
    mkdir -p "$SDK_DIR/build_dir"
    cp -a "$extracted/build_dir/." "$SDK_DIR/build_dir/"
    rm -rf "$WORK/sdk-kernel"
    if ! kernel_tree_ready; then
        echo "ERROR: restored SDK still has no kernel tree"
        exit 1
    fi
}

install_luci_host() {
    ./scripts/feeds install luci-base
    ./scripts/feeds install lua
    ./scripts/feeds install csstidy
    ./scripts/feeds install luasrcdiet
}

require_prepared_sdk() {
    if [ ! -f "$SDK_DIR/.sdk-ready" ] || [ "$(cat "$SDK_DIR/.sdk-ready")" != "$RELEASE" ]; then
        echo "ERROR: prepared SDK for $RELEASE is missing."
        echo "Run the Prepare SDK workflow first, or rerun this workflow so it can build the SDK cache."
        exit 1
    fi
}

pkg_present() {
    local dir="$1"
    local name="$2"
    ls "$dir/${name}"-*.apk >/dev/null 2>&1 \
        || ls "$dir/${name}_"*.ipk >/dev/null 2>&1 \
        || ls "$dir/${name}"-*.ipk >/dev/null 2>&1
}

require_pkg() {
    local dir="$1"
    local name="$2"
    if pkg_present "$dir" "$name"; then
        return 0
    fi
    echo "ERROR: required package missing: $name"
    ls -lh "$dir" || true
    exit 1
}

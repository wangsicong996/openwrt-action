#!/bin/bash
# Publish or restore the prepared SDK as a GitHub Release.
# Releases stay until deleted. Actions cache and artifacts do not.
set -euo pipefail

source "$(dirname "$0")/lib.sh"
init_paths

latest_release_tag() {
    local prefix="$1"
    local page
    page="$(mktemp)"
    if ! gh api --paginate "repos/${GITHUB_REPOSITORY}/releases?per_page=100" \
        --jq ".[] | select(.tag_name|startswith(\"${prefix}\")) | .tag_name" > "$page"; then
        rm -f "$page"
        echo "ERROR: cannot list releases" >&2
        exit 1
    fi
    awk 'NR==1 { print; exit }' "$page"
    rm -f "$page"
}

publish_sdk() {
    : "${GH_TOKEN:?GH_TOKEN is required}"
    : "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is required}"
    : "${GITHUB_RUN_ID:?GITHUB_RUN_ID is required}"
    if [ ! -f "$SDK_DIR/.sdk-ready" ] || [ "$(cat "$SDK_DIR/.sdk-ready")" != "$RELEASE" ]; then
        echo "ERROR: prepared SDK for $RELEASE is missing, cannot publish"
        exit 1
    fi

    local stage archive limit size tag notes
    stage="$WORK/sdk-release"
    rm -rf "$stage"
    mkdir -p "$stage"
    archive="$stage/sdk.tar.zst"
    # build_dir is the kernel tree. Package builds restore it from the official SDK.
    tar --zstd -cf "$archive" \
        --exclude='sdk/build_dir' \
        --exclude='sdk/dl' \
        --exclude='sdk/tmp' \
        --exclude='sdk/logs' \
        --exclude='sdk/bin' \
        -C "$WORK" sdk

    limit=$((1900 * 1024 * 1024))
    size="$(stat -c%s "$archive")"
    if [ "$size" -gt "$limit" ]; then
        split -b "$limit" -d -a 2 "$archive" "${archive}.part"
        rm -f "$archive"
    fi

    tag="sdk-x86_64-${RELEASE}-${GITHUB_RUN_ID}"
    notes="$stage/SDK.txt"
    cat > "$notes" << EOF
不要下载。这是 Action 1 的 SDK，不是固件，也不是安装包。

Action 2 编译时会自动取用。刷机请下载标题是 OpenWrt 镜像的那个 Release。
EOF
    shopt -s nullglob
    local files=("$stage"/sdk.tar.zst "$stage"/sdk.tar.zst.part*)
    if [ "${#files[@]}" -eq 0 ]; then
        echo "ERROR: SDK archive was not created"
        exit 1
    fi
    gh release create "$tag" "${files[@]}" \
        --title "【SDK，不要下载】OpenWrt ${RELEASE} x86_64" \
        --latest=false \
        --notes-file "$notes"
    echo "Published SDK release $tag"
}

restore_sdk() {
    if [ -f "$SDK_DIR/.sdk-ready" ] && [ "$(cat "$SDK_DIR/.sdk-ready")" = "$RELEASE" ]; then
        echo "Prepared SDK for $RELEASE is already on disk"
        return 0
    fi
    : "${GH_TOKEN:?GH_TOKEN is required}"
    : "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is required}"

    local tag dest archive
    tag="$(latest_release_tag "sdk-x86_64-${RELEASE}-")"
    if [ -z "$tag" ]; then
        echo "ERROR: 没有找到永久保存的 SDK（Release sdk-x86_64-${RELEASE}-*）。"
        echo "请先手动运行 Action 1。Action 2 不会再自动编译 SDK。"
        exit 1
    fi

    echo "Restoring SDK from release $tag"
    dest="$WORK/sdk-download"
    rm -rf "$dest" "$SDK_DIR"
    mkdir -p "$dest"
    gh release download "$tag" -D "$dest" --clobber
    archive="$dest/sdk.tar.zst"
    if [ ! -f "$archive" ]; then
        shopt -s nullglob
        local parts=("$dest"/sdk.tar.zst.part*)
        if [ "${#parts[@]}" -eq 0 ]; then
            echo "ERROR: release $tag has no SDK archive"
            exit 1
        fi
        cat "${parts[@]}" > "$archive"
    fi
    tar --zstd -xf "$archive" -C "$WORK"
    rm -rf "$dest"
    if [ ! -f "$SDK_DIR/.sdk-ready" ] || [ "$(cat "$SDK_DIR/.sdk-ready")" != "$RELEASE" ]; then
        echo "ERROR: restored SDK is not for $RELEASE"
        exit 1
    fi
    echo "Restored SDK for $RELEASE"
}

case "${1:-}" in
    publish) publish_sdk ;;
    restore) restore_sdk ;;
    *)
        echo "usage: sdk-store.sh publish|restore" >&2
        exit 1
        ;;
esac

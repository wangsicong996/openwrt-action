#!/bin/bash
# check: print true when the newest package Release matches the current git refs.
# download: save that Release into a directory.
set -euo pipefail

usage() {
    echo "usage: package-fresh.sh check|download passwall|fchomo [dest]" >&2
    exit 1
}

cmd="${1:-}"
kind="${2:-}"
dest="${3:-}"
case "$cmd" in
    check|download) ;;
    *) usage ;;
esac
case "$kind" in
    passwall|fchomo) ;;
    *) usage ;;
esac
if [ "$cmd" = "download" ] && [ -z "$dest" ]; then
    usage
fi

: "${RELEASE:?RELEASE is required}"
: "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is required}"
: "${GH_TOKEN:?GH_TOKEN is required}"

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

remote_sha() {
    local url="$1"
    local ref="$2"
    local sha=""
    sha="$(git ls-remote "$url" "refs/heads/${ref}" | awk 'NR==1 { print $1 }')"
    if [ -z "$sha" ]; then
        sha="$(git ls-remote "$url" "refs/tags/${ref}^{}" | awk 'NR==1 { print $1 }')"
    fi
    if [ -z "$sha" ]; then
        sha="$(git ls-remote "$url" "refs/tags/${ref}" | awk 'NR==1 { print $1 }')"
    fi
    if [ -z "$sha" ]; then
        echo "ERROR: cannot resolve ${url} ${ref}" >&2
        exit 1
    fi
    printf '%s\n' "$sha"
}

field() {
    local file="$1"
    local key="$2"
    awk -F= -v key="$key" '$1==key { print substr($0, index($0, "=")+1); exit }' "$file"
}

case "$kind" in
    passwall) prefix="passwall-x86_64-${RELEASE}-" ;;
    fchomo) prefix="fchomo-x86_64-${RELEASE}-" ;;
esac

tag="$(latest_release_tag "$prefix")"

if [ "$cmd" = "download" ]; then
    if [ -z "$tag" ]; then
        echo "ERROR: no permanent ${kind} release (${prefix}*)" >&2
        exit 1
    fi
    echo "Using ${kind} release $tag"
    mkdir -p "$dest"
    gh release download "$tag" -D "$dest" --clobber
    exit 0
fi

if [ -z "$tag" ]; then
    echo "${kind}: 没有永久安装包，算缺失" >&2
    echo false
    exit 0
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
if ! gh release download "$tag" -p source.txt -D "$tmp" --clobber >/dev/null || [ ! -f "$tmp/source.txt" ]; then
    echo "${kind}: Release ${tag} 里没有提交记录。安装包还在，不算缺失；openwrt-action 的修改也不算 ${kind} 有修改。" >&2
    echo true
    exit 0
fi

case "$kind" in
    passwall)
        url_a="${PASSWALL_PACKAGES_URL:-https://github.com/Openwrt-Passwall/openwrt-passwall-packages.git}"
        ref_a="${PASSWALL_PACKAGES_REF:-main}"
        url_b="${PASSWALL_LUCI_URL:-https://github.com/Openwrt-Passwall/openwrt-passwall.git}"
        ref_b="${PASSWALL_LUCI_REF:-main}"
        recorded_packages="$(field "$tmp/source.txt" packages_sha)"
        recorded_luci="$(field "$tmp/source.txt" luci_sha)"
        remote_packages="$(remote_sha "$url_a" "$ref_a")"
        remote_luci="$(remote_sha "$url_b" "$ref_b")"
        if [ "$recorded_packages" = "$remote_packages" ] && [ "$recorded_luci" = "$remote_luci" ]; then
            echo "passwall: 仓库提交没变 ${remote_packages} ${remote_luci}" >&2
            echo true
        else
            echo "passwall: 仓库提交变了。已编译 ${recorded_packages} ${recorded_luci}，现在 ${remote_packages} ${remote_luci}" >&2
            echo false
        fi
        ;;
    fchomo)
        url="${FCHOMO_URL:-https://github.com/wangsicong996/openwrt-fchomo.git}"
        ref="${FCHOMO_REF:-main}"
        recorded="$(field "$tmp/source.txt" sha)"
        remote="$(remote_sha "$url" "$ref")"
        if [ "$recorded" = "$remote" ]; then
            echo "fchomo: 仓库提交没变 ${remote}" >&2
            echo true
        else
            echo "fchomo: 仓库提交变了。已编译 ${recorded}，现在 ${remote}" >&2
            echo false
        fi
        ;;
esac

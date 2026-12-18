#!/bin/sh
# Update dropshade-bin and dropshade PKGBUILDs to the latest upstream release.
#
# Usage: ./scripts/update-dropshade.sh
#
# Queries GitHub for the latest release, bumps pkgver/pkgrel, refreshes checksums,
# verifies the upstream minisigned SHA256SUMS for dropshade-bin, and regenerates
# .SRCINFO files. On failure it restores the previous PKGBUILDs/.SRCINFO files.
# Never commits.

set -eu

repo_root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
cd "$repo_root"

api_url="https://api.github.com/repos/samuelba/dropshade/releases/latest"

need_cmd() {
    if ! command -v "$1" >/dev/null 2>&1; then
        echo "ERROR: required command not found: $1" >&2
        exit 1
    fi
}

need_cmd curl
need_cmd jq
need_cmd sed
need_cmd sha256sum
need_cmd makepkg
need_cmd updpkgsums
need_cmd minisign
need_cmd vercmp

current_ver=$(sed -n 's/^pkgver=//p' dropshade-bin/PKGBUILD | head -n1 | sed 's/[[:space:]].*//')
latest_tag=$(curl -fsSL "$api_url" | jq -r '.tag_name')
latest_ver=${latest_tag#v}

if [ -z "$latest_ver" ] || [ "$latest_ver" = "null" ]; then
    echo "ERROR: could not determine latest dropshade release from $api_url" >&2
    exit 1
fi

case "$latest_ver" in
    [0-9]*)
        ;;
    *)
        echo "ERROR: latest version '$latest_ver' is not a valid package version" >&2
        exit 1
        ;;
esac
if ! printf '%s\n' "$latest_ver" | grep -Eq '^[0-9][0-9A-Za-z._]*$'; then
    echo "ERROR: latest version '$latest_ver' contains unsupported characters for pkgver" >&2
    exit 1
fi

vercmp_out=$(vercmp "$latest_ver" "$current_ver")
if [ "$vercmp_out" -eq 0 ]; then
    echo "dropshade is up to date ($current_ver)"
    exit 0
fi
if [ "$vercmp_out" -lt 0 ]; then
    echo "ERROR: latest upstream release ($latest_ver) is older than current pkgver ($current_ver); refusing to downgrade" >&2
    exit 1
fi

echo "Updating dropshade $current_ver -> $latest_ver"

tmpdir=$(mktemp -d "${TMPDIR:-/tmp}/dropshade-update.XXXXXX")
backup_ok=0

cleanup() {
    if [ "$backup_ok" -ne 1 ]; then
        echo "ERROR: update failed, restoring backups" >&2
        cp "$tmpdir/dropshade-bin.PKGBUILD" dropshade-bin/PKGBUILD 2>/dev/null || true
        cp "$tmpdir/dropshade-bin.SRCINFO" dropshade-bin/.SRCINFO 2>/dev/null || true
        cp "$tmpdir/dropshade.PKGBUILD" dropshade/PKGBUILD 2>/dev/null || true
        cp "$tmpdir/dropshade.SRCINFO" dropshade/.SRCINFO 2>/dev/null || true
    fi
    rm -rf "$tmpdir"
}

trap cleanup EXIT

cp dropshade-bin/PKGBUILD "$tmpdir/dropshade-bin.PKGBUILD"
cp dropshade-bin/.SRCINFO "$tmpdir/dropshade-bin.SRCINFO"
cp dropshade/PKGBUILD "$tmpdir/dropshade.PKGBUILD"
cp dropshade/.SRCINFO "$tmpdir/dropshade.SRCINFO"

# Bump versions and reset pkgrel.
for pkg in dropshade-bin dropshade; do
    sed -i "s/^pkgver=.*/pkgver=$latest_ver # x-release-please-version/" "$pkg/PKGBUILD"
    sed -i "s/^pkgrel=.*/pkgrel=1/" "$pkg/PKGBUILD"
done

# makepkg reuses existing source files by name; SHA256SUMS/SHA256SUMS.minisig are
# versionless, so stale signed sums would be reused. Remove them before refresh.
rm -f dropshade-bin/SHA256SUMS dropshade-bin/SHA256SUMS.minisig
if [ -n "${SRCDEST:-}" ]; then
    rm -f "$SRCDEST/SHA256SUMS" "$SRCDEST/SHA256SUMS.minisig"
fi

# Refresh dropshade-bin checksums (downloads sources, including both arch tarballs).
( cd dropshade-bin && updpkgsums )

# Verify upstream minisigned SHA256SUMS for the new version.
sums_file="dropshade-bin/SHA256SUMS"
sig_file="dropshade-bin/SHA256SUMS.minisig"
if [ ! -f "$sums_file" ] && [ -n "${SRCDEST:-}" ] && [ -f "$SRCDEST/SHA256SUMS" ]; then
    sums_file="$SRCDEST/SHA256SUMS"
fi
if [ ! -f "$sig_file" ] && [ -n "${SRCDEST:-}" ] && [ -f "$SRCDEST/SHA256SUMS.minisig" ]; then
    sig_file="$SRCDEST/SHA256SUMS.minisig"
fi

[ -f "$sums_file" ] || { echo "ERROR: SHA256SUMS not found after updpkgsums" >&2; exit 1; }
[ -f "$sig_file" ] || { echo "ERROR: SHA256SUMS.minisig not found after updpkgsums" >&2; exit 1; }

minisign -Vq -p dropshade-bin/minisign.pub -m "$sums_file" -x "$sig_file" || {
    echo "ERROR: minisign signature verification failed for SHA256SUMS (key id D52A521E8C1A8DB0)" >&2
    echo "       If upstream rotated its release key, refresh dropshade-bin/minisign.pub from" >&2
    echo "       https://github.com/samuelba/dropshade/blob/main/packaging/minisign.pub and bump pkgrel." >&2
    exit 1
}

pkg_name=$(sed -n 's/^_name=//p' dropshade-bin/PKGBUILD | head -n1)
pkg_ver=$(sed -n 's/^pkgver=//p' dropshade-bin/PKGBUILD | head -n1 | sed 's/[[:space:]].*//')
comment=$(sed -n 's/^trusted comment: //p' "$sig_file")
expected="$pkg_name $pkg_ver"
if [ "$comment" != "$expected" ]; then
    echo "ERROR: signed SHA256SUMS is for \"$comment\", expected \"$expected\" (refusing replay)" >&2
    exit 1
fi

sums_dir=$(dirname "$sums_file")
( cd "$sums_dir" && sha256sum -c --ignore-missing "$(basename "$sums_file")" ) || {
    echo "ERROR: sha256sum verification against signed SHA256SUMS failed" >&2
    exit 1
}

# Refresh dropshade source package checksum.
( cd dropshade && updpkgsums )

# Regenerate .SRCINFO files.
( cd dropshade-bin && makepkg --printsrcinfo > .SRCINFO )
( cd dropshade && makepkg --printsrcinfo > .SRCINFO )

backup_ok=1
echo "Updated dropshade-bin and dropshade to $latest_ver"
git diff -- dropshade-bin dropshade

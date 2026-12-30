#!/bin/sh
# Update dropshade-bin and dropshade PKGBUILDs to the latest upstream release.
#
# Usage: ./scripts/update-dropshade.sh
#
# Queries GitHub for the latest release, bumps pkgver/pkgrel, refreshes checksums,
# verifies the upstream PGP signatures and checksums via `makepkg --verifysource`
# (validpgpkeys in both PKGBUILDs), and regenerates .SRCINFO files. On failure it
# restores the previous PKGBUILDs/.SRCINFO files. Never commits.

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
need_cmd makepkg
need_cmd updpkgsums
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

# Bump versions and reset pkgrel. Replace only the value, so trailing
# annotations on these lines survive (updpkgsums still rewrites the checksum
# block wholesale - keep comments outside the sha256sums arrays).
for pkg in dropshade-bin dropshade; do
    sed -i -E "s/^(pkgver=)[^[:space:]#]+/\1$latest_ver/" "$pkg/PKGBUILD"
    sed -i -E "s/^pkgrel=[^[:space:]#]+/pkgrel=1/" "$pkg/PKGBUILD"
done

# Refresh checksums (downloads the release sources) and then let makepkg check
# the PGP signatures and checksums natively against validpgpkeys.
verify_pkg() {
    pkg=$1
    rc=0
    out=$( cd "$pkg" && makepkg --verifysource 2>&1 ) || rc=$?
    if [ "$rc" -eq 0 ]; then
        echo "$pkg: source signatures and checksums verified"
    else
        printf '%s\n' "$out" | tail -n 20
        echo "ERROR: $pkg source verification failed." >&2
        echo "       If the signing key is missing, import it:" >&2
        echo "       gpg --keyserver keyserver.ubuntu.com --recv-keys D8EEAF75CF91C1CE7DCD8375D437AC798AE737C2" >&2
        exit 1
    fi
}

( cd dropshade-bin && updpkgsums )
verify_pkg dropshade-bin
( cd dropshade && updpkgsums )
verify_pkg dropshade

# Regenerate .SRCINFO files.
( cd dropshade-bin && makepkg --printsrcinfo > .SRCINFO )
( cd dropshade && makepkg --printsrcinfo > .SRCINFO )

backup_ok=1
echo "Updated dropshade-bin and dropshade to $latest_ver"
git diff -- dropshade-bin dropshade

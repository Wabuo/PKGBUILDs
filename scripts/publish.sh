#!/bin/sh
# Publish changed packages to the AUR via git subtree split.
#
# Usage:        ./scripts/publish.sh [pkg ...]
#
# For each package:
#   1. git subtree split --prefix=<pkg> main   -> the package's split tip
#   2. reconcile with the AUR repo in a throwaway repo:
#        - no AUR master yet        -> push the split tip (creates the package)
#        - AUR tip is an ancestor   -> push the split tip (fast-forward)
#        - otherwise                -> extend the AUR tip with one commit whose
#                                      tree is exactly the split's, then push
#                                      (linear, fast-forward, no force)
#      The AUR server REJECTS non-fast-forward pushes, so the AUR history is
#      never rewritten (a rebase of its commits could never be pushed back);
#      the monorepo's main is never rewritten or merged into.
#   3. the throwaway repo is deleted again.
#
# AUR_OVERWRITE=1 keeps the old escape hatch: plain force-push. Only useful for
# remotes that accept it - the AUR does not (it denies non-fast-forward).
#
# After the first run, this script must be the ONLY thing that pushes to
# these AUR repos, otherwise pushes become non-fast-forward.
#
# AUR_BASE overrides the remote base (tests point it at a local repo).

set -u

# Shell-output coloring (archwayOS docs/shell-output-coloring.md): blue = step
# header, red = errors. printf only; \033 instead of \e for POSIX sh.
C_BLUE='\033[1;34m'
C_GREEN='\033[1;32m'
C_RED='\033[1;31m'
C_RESET='\033[0m'

aur_base=${AUR_BASE:-ssh://aur@aur.archlinux.org}
aur_pkgs="bar-lobby-git betterleaks dropshade dropshade-bin recoil-engine recoil-engine-rc"
status=0
failed=""

if [ "$#" -gt 0 ]; then
    aur_pkgs="$*"
fi

repo_root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd) || exit 1
cd "$repo_root" || exit 1

for pkg in $aur_pkgs; do
    printf '\n%b==>%b %s\n' "$C_BLUE" "$C_RESET" "$pkg"
    if [ ! -d "$pkg" ] || [ ! -f "$pkg/PKGBUILD" ]; then
        printf '%bERROR%b: no package directory %s found.\n' "$C_RED" "$C_RESET" "$pkg" >&2
        status=1; failed="$failed $pkg"
        continue
    fi
    url="$aur_base/$pkg.git"

    printf '%s: splitting subtree ... ' "$pkg"
    split=$(git subtree split --prefix="$pkg" main)
    if [ -z "$split" ]; then
        echo "ERROR: subtree split for '$pkg' failed." >&2
        status=1; failed="$failed $pkg"
        continue
    fi
    echo "$split"

    if [ "${AUR_OVERWRITE:-0}" = "1" ]; then
        printf 'pushing (forced) ... '
        if git push --force "$url" "$split:refs/heads/master"; then
            echo "ok"
        else
            echo "ERROR: forced push of '$pkg' failed." >&2
            status=1; failed="$failed $pkg"
        fi
        continue
    fi

    tmp=$(mktemp -d "${TMPDIR:-/tmp}/aur-publish.$pkg.XXXXXX") || {
        echo "ERROR: could not create a temp dir." >&2
        status=1; failed="$failed $pkg"
        continue
    }
    if ! git clone -q --no-checkout --shared "$repo_root" "$tmp"; then
        echo "ERROR: could not prepare the reconciliation repo in $tmp." >&2
        rm -rf "$tmp"
        status=1; failed="$failed $pkg"
        continue
    fi

    printf 'pushing ... '
    if ! git -C "$tmp" fetch -q "$url" master:refs/heads/aur 2>/dev/null; then
        # No AUR master yet (new package): plain push.
        if git -C "$tmp" push "$url" "$split:refs/heads/master"; then
            echo "ok"
        else
            echo "ERROR: pushing '$pkg' failed." >&2
            status=1; failed="$failed $pkg"
        fi
        rm -rf "$tmp"
        continue
    fi

    ok=1
    if git -C "$tmp" merge-base --is-ancestor refs/heads/aur "$split"; then
        target=$split
    else
        # Keep the AUR history linear and intact: extend its tip with one
        # commit whose tree is exactly the monorepo's. Rebasing the AUR commits
        # would rewrite them and the server rejects non-fast-forward pushes.
        if git -C "$tmp" checkout -q -B master refs/heads/aur &&
            git -C "$tmp" read-tree -u --reset "$split" &&
            { git -C "$tmp" diff --cached --quiet ||
                git -C "$tmp" commit -q -m "Sync with the Packaging monorepo"; }; then
            target=master
        else
            echo "ERROR: reconciling '$pkg' with the AUR history failed." >&2
            ok=0
            status=1; failed="$failed $pkg"
        fi
    fi

    if [ "$ok" -eq 1 ]; then
        if git -C "$tmp" push "$url" "$target:refs/heads/master"; then
            echo "ok"
        else
            echo "ERROR: pushing '$pkg' failed." >&2
            status=1; failed="$failed $pkg"
        fi
    fi
    rm -rf "$tmp"
done

if [ "$status" -eq 0 ]; then
    printf '%b[✓]%b all packages pushed.\n' "$C_GREEN" "$C_RESET"
else
    printf '%b[✗]%b failed:%s\n' "$C_RED" "$C_RESET" "$failed"
fi

exit $status

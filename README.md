# PKGBUILDs

My PKGBUILDs for the Arch Buble and for AUR packages maintained by me. <br>
PR's welcome ☺.

## Packages

| Package | AUR |
| --- | --- |
| [bar-lobby-git](bar-lobby-git/) | <https://aur.archlinux.org/packages/bar-lobby-git> |
| [betterleaks](betterleaks/) | <https://aur.archlinux.org/packages/betterleaks> |
| [dropshade](dropshade/) | <https://aur.archlinux.org/packages/dropshade> |
| [dropshade-bin](dropshade-bin/) | <https://aur.archlinux.org/packages/dropshade-bin> |
| [recoil-engine](recoil-engine/) | <https://aur.archlinux.org/packages/recoil-engine> |
| [recoil-engine-rc](recoil-engine-rc/) | <https://aur.archlinux.org/packages/recoil-engine-rc> |

## License

Unless stated otherwise, everything in this repository is licensed under the
[0BSD](https://spdx.org/licenses/0BSD.html) license (see LICENSE).

Package directories may contain their own `LICENSE` / `REUSE.toml` files, and
the upstream software built by each PKGBUILD remains under its own license —
those take precedence where they differ.


<br><br><br><br>

_____

<br>

#### Workflow

This repository is the source of truth; the AUR repos are published from it.

- **Releasing changes:** edit / commit here, `git push` to GitHub, then run:

      ./scripts/publish.sh

  Unchanged packages are skipped automatically.
- **Updating dropshade:** `./scripts/update-dropshade.sh` bumps `pkgver` from the
  upstream release, refreshes the checksums, verifies the release's minisign
  signature (needs `minisign`) and regenerates `.SRCINFO`. Review the diff, then
  commit.
- **Pull requests:** very welcome! Once merged into `main`, publishing works
  exactly as above.
- All commits in this repository are SSH-signed.

##### Git hooks

This repository ships its git hooks. They keep `.SRCINFO` files in sync with
the PKGBUILDs, require a `pkgver`/`pkgrel` bump for build-relevant changes and
real checksums for non-VCS sources, run `namcap`, check each package's
licensing with `pkgctl license check`, and scan commits and pushes for leaked
secrets with [betterleaks](https://github.com/betterleaks/betterleaks). After
cloning, enable them once:

    git config core.hooksPath .githooks

##### Publishing to the AUR

`scripts/publish.sh` subtree-splits each package directory and pushes it to
its AUR repo. The AUR server rejects non-fast-forward pushes, so the script
never rewrites AUR history: it fast-forwards when possible and otherwise
extends the AUR tip with one commit whose tree is exactly the monorepo's
(in a throwaway repo, `main` is never touched). The migration from the old
standalone AUR clones needed no force for the same reason - the monorepo was
seeded with the AUR histories, so the split fast-forwarded.

`AUR_OVERWRITE=1` only adds a plain `git push --force`, for remotes that
accept it; the AUR does not, so it is not a resync tool. Afterwards,
`./scripts/publish.sh` must remain the only writer of the AUR repos.

# Releasing Remnants

Remnants ships from a single [GitHub Release](https://github.com/dominikkoenitzer/Remnants/releases)
per version, carrying every platform it supports:

| Asset | Platform |
| --- | --- |
| `RemnantsUserSetup-x64.exe` | Windows x64, per-user installer |
| `RemnantsUserSetup-arm64.exe` | Windows arm64, per-user installer |
| `RemnantsSetup-<arch>.exe` | Windows machine-wide installer |
| `Remnants-win32-<arch>-<version>.zip` | Windows, no installer |
| `Remnants-darwin-arm64-<version>.dmg` | macOS disk image, Apple silicon |
| `Remnants-darwin-x64-<version>.dmg` | macOS disk image, Intel |
| `Remnants-darwin-arm64-<version>.zip` | macOS, Apple silicon |
| `Remnants-darwin-x64-<version>.zip` | macOS, Intel |
| `remnants-<version>-amd64.deb` | Debian, Ubuntu x64 |
| `remnants-<version>-arm64.deb` | Debian, Ubuntu arm64 |
| `remnants-<version>-x86_64.rpm` | Fedora, RHEL, openSUSE x64 |
| `remnants-<version>-aarch64.rpm` | Fedora, RHEL, openSUSE arm64 |
| `Remnants-linux-x64-<version>.tar.gz` | any Linux x64 |
| `Remnants-linux-arm64-<version>.tar.gz` | any Linux arm64 |
| `PKGBUILD` | Arch Linux, builds `remnants-bin` from the x64/arm64 tarball |
| `SHA256SUMS` | checksums for everything above |

Every asset with `<version>` in its name is also published a second time under
the same name without it (`Remnants-darwin-arm64.dmg`, `remnants-amd64.deb`), so
`https://github.com/dominikkoenitzer/Remnants/releases/latest/download/<name>`
always fetches the newest build. Such a link resolves against the latest release
only, so the latest release has to carry every platform. The workflow sees to
that: every release starts as a draft, and `build/finalize-release.sh` publishes it,
with the tag on the commit it built, only once it carries every platform, its notes
and `SHA256SUMS`. It becomes the latest release only when its version is above the
current latest, so re-running an older draft never takes "latest" back.

Every asset also gets a signed provenance attestation
(`actions/attest-build-provenance`), so a download can be traced back to this
workflow with `gh attestation verify <file> -R dominikkoenitzer/Remnants` even
though none of the binaries is code-signed.

The README's [Download](README.md#download) and [Other ways to install](README.md#other-ways-to-install) sections point users there.

## Versioning

Remnants tracks the upstream Code - OSS version in `package.json` (`version`, e.g.
`1.125.0`). Tag releases as `v<version>`. To ship another build from the same
upstream base, bump the patch number in `package.json` and `package-lock.json`
(`1.139.4` to `1.139.5`). A suffix such as `1.139.4-remnants.1` does not work:
the rpm `Version` and the PKGBUILD `pkgver` take no hyphen. The workflow checks
both before it builds anything: the version is plain `major.minor.patch`, and it
has no published release. A draft of it may still be completed or rebuilt.

## Cutting a release (GitHub Actions)

`.github/workflows/release.yml` builds every platform on GitHub-hosted runners and
publishes the release. It is **manual only** (`workflow_dispatch`); it never runs on
push. A full run takes roughly 30-45 minutes, with the platforms in parallel.

1. Go to **Actions -> Release -> Run workflow**. Nothing is published unless CI
   passed on that commit of `main`; a commit that changes only docs or `site/`
   starts no CI run, so start one first with **Actions -> CI -> Run workflow**.
2. Leave **version** blank to release the current `package.json` version, or type a
   version; it must match `package.json` (the workflow fails fast otherwise, since
   the assets always report the `package.json` version). The tag is `v<version>`.
3. Pick **platforms**: `all`, or one of `windows` / `linux` / `macos` to build
   just that platform's assets into a draft. Set **draft** if you want to inspect the release
   before it goes public.
4. The build jobs upload their assets as run artifacts; the `publish` job collects
   them, adds the unversioned copies, renders `PKGBUILD`, creates the draft or adds to
   it, writes the notes and `SHA256SUMS`, and publishes it as its last step. A new
   release missing a platform stays a draft until a later run adds it.

A published release is never built again, not even one platform of it. The
builds are not byte-reproducible, so a re-run would give the same version new
checksums, and anyone who already verified a download would find it changed
underneath them. The workflow stops such a run in its setup job, and
`publish-release.sh` refuses to upload to a published release. A fix, even for
something broken, ships under the next patch version. A draft is different:
`publish` re-uploads the assets to it (`--clobber`) and refreshes the notes. Because each
platform is a separate job, a failure on one still ships the others - the `publish`
job runs on `!cancelled()` once CI has passed on the commit, and takes whatever
artifacts exist. A partial set of a new
version is held back as a draft. Use **Re-run failed jobs** on that run, or, if nothing
was merged since, run the workflow again with **platforms** set to just the broken one;
that publishes it. A draft takes
files only from the commit it was started on, so when the fix is a new commit, run
it with **platforms** set to `all`; such a run uploads nothing if one of its platforms
fails. When a run stops
because `SHA256SUMS` would have no line for a file on the release, or is older than one
that run did not build, run it again with **platforms** set to `all`: two runs of one
platform each would block each other.

### Pins that must stay

- **Windows on `windows-2022`**, not `windows-latest`. `.npmrc` sets
  `build_from_source=true`, so every native module compiles with node-gyp, and the
  bundled node-gyp cannot use the Visual Studio 18 toolchain on `windows-latest`
  ("find VS unknown version").
- **`npm_config_arch` on the Windows job.** Both installers are built on the same
  x64 runner; that variable is what makes node-gyp compile the native modules for
  arm64. Without it the arm64 installer would carry x64 `.node` files. The job
  reads the PE header of the packaged `Remnants.exe` afterwards to prove the
  architecture is the one it claims.
- **Node 22 everywhere.** The committed `package-lock.json` is only in sync under
  npm 10's resolver; npm 11 (bundled with Node 24) rejects `npm ci` over the
  `ssh2 > cpu-features` override. `VSCODE_SKIP_NODE_VERSION_CHECK=1` bypasses the
  `.nvmrc` Node 24 pin.
- **Linux on `ubuntu-22.04`**, so the binaries link against an older glibc and stay
  loadable on older distros. glibc is backwards compatible, so this build still runs
  on Arch and current Fedora/Ubuntu.
- **macOS is ad-hoc signed** in `build/darwin/package-zip.sh`. Apple silicon refuses
  to execute an arm64 binary with no valid signature, and the packaging step
  invalidates the one Electron shipped with. Drop that and the app dies at launch
  with "is damaged and can't be opened".

## Building the assets locally

The same scripts the workflow calls, so a local build produces identical layouts.

```sh
npm install
npm run download-builtin-extensions
version=$(node -p "require('./package.json').version")

# Windows (from a Windows machine; swap x64 for arm64 to cross-build the ARM
# installer, with npm_config_arch=arm64 set before npm install)
npm run gulp vscode-win32-x64
npm run gulp vscode-win32-x64-inno-updater
npm run gulp vscode-win32-x64-user-setup
# -> .build\win32-x64\user-setup\VSCodeSetup.exe, rename to RemnantsUserSetup-x64.exe

# Linux tarball
npm run gulp vscode-linux-x64
bash build/linux/package-tarball.sh x64 "$version" dist

# Linux packages (needs dpkg-dev, fakeroot and rpm)
npm run gulp vscode-linux-x64-prepare-deb && npm run gulp vscode-linux-x64-build-deb
npm run gulp vscode-linux-x64-prepare-rpm && npm run gulp vscode-linux-x64-build-rpm
cp .build/linux/deb/amd64/deb/*.deb "dist/remnants-$version-amd64.deb"
cp .build/linux/rpm/x86_64/*.rpm "dist/remnants-$version-x86_64.rpm"

# macOS (from a Mac; x64 assets need an Intel Mac or Rosetta)
npm run gulp vscode-darwin-arm64
bash build/darwin/package-zip.sh arm64 "$version" dist
bash build/darwin/package-dmg.sh arm64 "$version" dist   # after the zip, which signs the bundle

# Unversioned copies, Arch package + checksums, once every asset is in dist/
bash build/stable-names.sh "$version" dist
bash build/linux/render-pkgbuild.sh "$version" dist   # with only one Linux tarball, needs gh signed in (below)
( cd dist && rm -f SHA256SUMS && sha256sum -- * > SHA256SUMS )
```

Then publish with the [GitHub CLI](https://cli.github.com/), authenticated against
this repo (`gh auth login`). One machine builds only its own platforms, so add
`--draft` until the release carries all of them:

```sh
gh release create "v$version" dist/* \
  --title "Remnants v$version" \
  --notes-file <(ls dist > /tmp/assets && bash build/release-notes.sh "$version" /tmp/assets)
```

## What the packaging scripts do

- **`build/linux/package-tarball.sh`** copies `../VSCode-linux-<arch>` to
  `Remnants-linux-<arch>`, renders the desktop entry, URL handler, icon, AppStream
  metadata and MIME type from the templates in `resources/linux` and the shell
  completions from `resources/completions`, adds `install.sh` / `uninstall.sh`, and
  tars it. It needs no sysroot and installs on any distribution, which is why it
  ships next to the deb and the rpm.
- **The deb and rpm gulp tasks** package the same build for apt and dnf. The deb
  task downloads a Chromium sysroot and runs `dpkg-shlibdeps` to compute the distro
  dependencies; `build/linux/dependencies-generator.ts` skips binaries this fork
  does not build (the tunnel CLI) and fails the build when the computed list
  drifts from the reference lists in `build/linux/{debian,rpm}/dep-lists.ts`;
  review the printed diff and update those lists when the change is intended.
  The sysroot cannot see the newer glibc and libstdc++ symbol versions of the
  native modules built on the runner, so `build/linux/debian/calculate-deps.ts`
  reads them from the binaries and states the real libc6 and libstdc++6 floors.
  The Debian and RPM templates in `resources/linux` carry no Microsoft
  repository, key or branding: installing a Remnants package changes no apt or
  yum source.
- **`build/darwin/package-zip.sh`** ad-hoc signs `Remnants.app`, verifies the
  signature, checks the binary runs headlessly, and zips it with `ditto` so
  symlinks and the signature survive.
- **`build/darwin/package-dmg.sh`** builds the disk image from that same signed
  bundle with plain `hdiutil`, adding the `/Applications` symlink to drag onto,
  then mounts the finished image and re-verifies the bundle inside it. Run it
  after `package-zip.sh`: it copies the bundle as it stands, and an unsigned one
  will not launch on Apple silicon.
- **`build/linux/render-pkgbuild.sh`** fills
  `resources/linux/arch/PKGBUILD.template` in with the version, the release URLs and
  the tarball checksums. It covers the architectures this run built, takes the
  others from the release's `SHA256SUMS` through `gh`, and writes nothing when this
  run built no Linux tarball.
- **`build/release-notes.sh`** writes the release body from a list of asset names,
  mentioning only the platforms the release actually has. The publish job feeds it
  the release's own asset list, so re-running one platform never drops the others
  from the notes or from `SHA256SUMS`.
- **`build/describe-release.sh`** writes those notes and `SHA256SUMS` to the
  release. It reads the asset list, this run's checksums and the release's own
  `SHA256SUMS` first, and writes nothing when one of them cannot be read or the
  asset list is empty.
- **`build/release-assets.sh`** lists every file a complete release carries.
  `build/publish-release.sh` only creates the draft or uploads to it, and moves a
  draft started on another commit to this run's commit once this run rebuilt all
  of its files.
- **`build/finalize-release.sh`** publishes the draft: only when every asset of
  `release-assets.sh`, `SHA256SUMS` and the notes are on it, and with `--latest`
  only when its version is above the current latest release.
- **`build/check-release-version.sh`** stops a run whose version has a hyphen, or
  whose version is already published, or that would add one platform to a draft
  started on another commit.
- **`build/release-scripts.test.sh`** tests these scripts against a stand-in `gh`;
  CI runs it on every push and pull request to `main` that changes more than
  docs or `site/`, and every six hours.

## Supported platform floors

The Linux job prints the highest glibc symbol version anything in the build needs
("Needs at least GLIBC_2.34" at the time of writing) and the macOS job prints the
bundle's `LSMinimumSystemVersion`. Both end up in the README and the release notes,
so read them out of the log after a dependency or Electron bump rather than
assuming they held: a single bundled library is enough to move the floor, and the
main executable on its own reports a much older one than the build really needs.

## After releasing

- Every asset is exercised before or right after it is published, on hardware of its
  own architecture wherever a runner exists for it:

  | Asset | What the run proves |
  | --- | --- |
  | Windows x64 installer | silent install, then `remnants --version` from the installed copy |
  | Windows arm64 installer | PE header says ARM64, then a separate `windows-11-arm` job installs and runs it |
  | Windows archive | unpacked and run, on x64 and on ARM hardware |
  | Windows system installer | built and published, not installed: it refuses to sit next to the per-user install the same job just tested. Same payload, different Inno install mode |
  | macOS zip and dmg | ad-hoc signature verified, app launched, image mounted back and re-verified |
  | Linux tarball | install/uninstall round trip plus `remnants --version` |
  | deb | installed on the build host and again in a Debian 12 container |
  | rpm | installed in a Fedora container, so dnf has to resolve the computed dependencies |

  Both macOS jobs and both Linux jobs run on their target architecture, so those
  builds are executed natively, and the Windows arm64 assets are exercised on real
  ARM hardware. The two system installers and the `PKGBUILD` are the only assets
  never installed.
- The README's download links go through the download page, and every
  `/download/<platform>` redirect in `site/vercel.json` points at
  `releases/latest/download/<name>`, so a new release needs no edit there.
- The site's own page is retired: `site/vercel.json` sends `/` to the portfolio
  entry, so no version in `site/` needs updating after a release.

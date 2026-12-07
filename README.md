# runner-images-factory

Build your own GitHub Actions **runner images** — Windows & Linux — the easy way.

This tracks [actions/runner-images](https://github.com/actions/runner-images) (GitHub's
own image-build scripts, pinned to a release) and builds them locally with Packer into a
ready-to-boot **qcow2** for self-hosted runners.

> **Licensing — read this.** The build scripts here are open; the *images* are licensed
> in use. **You bring your own OS media/license** — this repo never ships or downloads
> Windows for you. Build images for **your own use**; do **not** redistribute Windows or
> macOS images. (Same model as `runner-images` itself: open scripts, licensed images.)
> Ubuntu/Linux images are open and freely redistributable.

## Quick start

You need a **Linux host with `/dev/kvm`** for Windows & Linux images (a spare box or a Linux
VM), or an **Apple Silicon Mac** with `tart` + `sshpass` for macOS images.

```bash
git clone https://github.com/premex-ab/runner-images-factory
cd runner-images-factory

./build.sh list

# Linux — fully automatic (pulls the cloud image itself, no media needed):
./build.sh ubuntu-2404

# Windows — you supply the eval ISO (no product key needed):
#   https://www.microsoft.com/en-us/evalcenter/evaluate-windows-server-2025
./build.sh windows-2025 --iso ~/Downloads/server2025-eval.iso
# → out/windows-2025/windows-2025.qcow2  (+ .sha256)

# macOS — on an Apple Silicon Mac via Tart (needs `tart` + `sshpass`), no ISO:
./build.sh macos-tahoe

# arm64 Linux — also on an Apple Silicon Mac via Tart (no arm64 KVM host needed):
./build.sh ubuntu-2404-arm64

# Verify a built image — boots it + runs the toolchain for real (pass/fail):
./build.sh verify ubuntu-2404
```

The first run bootstraps prereqs (`packer`, `qemu`, `vncdotool`); see `lib/common.sh`.
The build drops `out/<name>/<name>.qcow2` (+ `.sha256`) — host it however suits your
runners (object store, a file server, a local registry, your orchestrator's image cache …).

## How it works

- **`images/<name>/`** — our thin Packer overlay per image. The Windows cell stages
  `runner-images` at a **pinned ref** (`images/windows-2025/windows-2025.pkr.hcl` →
  `ri_ref`), puts their `ImageHelpers` module on `PSModulePath`, ships their
  `toolset.json`, stubs out their Pester validation, and runs the **full** set of
  their `Install-*.ps1` — so the toolchain matches `windows-latest`, tracked by the tag
  (see the [parity table](#parity) for the handful of tools deliberately excluded).
  The Ubuntu cell does the same over SSH: it stages their `helpers/` + `build/` scripts +
  `toolset.json` into `/imagegeneration` and runs the full set of `install-*.sh`.
  We never edit their tree (consume, don't fork) → no merge conflicts.
- **`build.sh`** — the single entry point: prereq bootstrap, host checks, Packer + the
  boot-prompt helper, output + checksum.
- **`build.sh verify <image>`** — real verification: boots the built image and *runs* the
  toolchain, pass/fail. Linux uses a cloud-init seed (serial); Windows a cloudbase-init `#ps1`
  (COM1); macOS boots the Tart VM and SSHes in. The genuine functional test — not "scripts
  exited 0".
- **macOS is a different path** — built with **Tart** (Apple Silicon Mac only), not Packer/QEMU.
  It clones the pinned cirruslabs full Xcode image (the "consume" analog), bakes the
  runner, and verifies over SSH. Not redistributable (Apple EULA), which fits the model.
- **arm64 Linux is the same Tart path** — `ubuntu-2404-arm64` builds on an Apple Silicon Mac too
  (there's no arm64 KVM host), cloning the cirruslabs Ubuntu Tart base and provisioning a broad
  toolset over SSH (`build_linux_tart`/`verify_linux_tart`). It's the arm64 sibling of the x86
  `ubuntu-2404` (Packer/qcow2) cell. Scope is a *solid, broad* arm64 toolset (docker, the build
  toolchain, git/git-lfs, Node, Python, Go, .NET, GitHub CLI, the linux-arm64 runner) — **not**
  full `ubuntu-24.04-arm` parity (the runner-images install scripts are x86-centric); the cell's
  `provision.sh` lists the GitHub-hosted tools deliberately left out as arm64 gaps. The Ubuntu
  base is freely redistributable.
- **Keeping up with upstream:** bump the pinned `ri_ref`, rebuild, re-verify.

## Parity

The goal is the **full** runner-images toolset per image — not a curated subset — built and
**boot-verified**. Verification boots the finished image and runs the toolchain for real;
on Windows/Ubuntu it compares the installed tools against GitHub's own `toolset-<ver>.json`
manifest at the pinned ref. See [PARITY.md](PARITY.md) for the per-script checklist.

| Image | Toolset | Boot-verified | Not in parity (excluded on purpose) |
|---|---|---|---|
| `ubuntu-2204` | full set (77/77 scripts) | ✅ toolchain | — none |
| `ubuntu-2404` | full set (67/67 scripts) | ✅ manifest parity | — none |
| `ubuntu-2404-arm64` <sup>(Tart, Apple Silicon)</sup> | broad arm64 toolset <sup>[5]</sup> | ▢ via Tart (`verify ubuntu-2404-arm64`) | browsers/Selenium, Android SDK, cloud CLIs, pwsh, toolcache <sup>[5]</sup> |
| `windows-2025` | full set + Visual Studio 2022 | ✅ manifest parity | Android SDK <sup>[1]</sup>; 2 VS extensions <sup>[2]</sup> |
| `windows-2022` | full set + Visual Studio 2022 | ✅ cell <sup>[3]</sup> | Android SDK <sup>[1]</sup>; 2 VS extensions <sup>[2]</sup> |
| `macos-15` | pinned cirruslabs Xcode 26.3 + GitHub runner | ✅ device + simulator compilation and execution, including reboot (2026-09-12) | n/a <sup>[4]</sup> |
| `macos-13/14/26` | pinned cirruslabs Xcode + GitHub runner | requires fresh functional gate | n/a <sup>[4]</sup> |

Everything else GitHub ships **is** in parity: the languages (Python/Go/Node/Ruby/PHP/Rust/Java
8-25/Kotlin/…), the toolcache, .NET 8/9/10 SDKs, the databases (MySQL/PostgreSQL/MongoDB), the
cloud CLIs (Azure/AWS/GCP), browsers + Selenium, and the build tooling — including Visual Studio
2022 with the rest of its workloads and extensions.

**Deliberately excluded until fixed** (the build skips these rather than failing on them — both are
[memory-pressure](docs/windows-image-build.md) build failures on a tight host, not missing-tool bugs):

1. **Android SDK** — skipped pending [#32](https://github.com/premex-ab/runner-images-factory/issues/32):
   the multi-package `sdk install` batch hits a JVM native OOM ("Failed to commit metaspace") under
   full build load. Re-enabled by re-adding one line to the toolset loop once #32 has a working fix.
2. **2 Visual Studio extensions** — *Installer Projects* and *Analysis Services Modeling Projects*,
   dropped pending [#23](https://github.com/premex-ab/runner-images-factory/issues/23):
   `VSIXInstaller.exe` `STATUS_STACK_OVERFLOW` (`0xC00000FD`) under memory pressure. The other VS
   extensions (e.g. SQL Server Reporting/Report Projects) install normally.
3. `windows-2022` shares the exact same cell structure as the verified `windows-2025` and builds the
   same full toolset; the freshly boot-verified Windows artifact in the current batch is `windows-2025`.
4. macOS is built from the maintained **cirruslabs** base image via Tart (the "consume, don't fork"
   analog for Apple hardware), not the runner-images install scripts — so it tracks that base, not the
   `toolset.json` manifest.
5. `ubuntu-2404-arm64` is **not** full `ubuntu-24.04-arm` parity. There's no arm64 KVM host here, so it
   builds via **Tart on an Apple Silicon Mac** (like the macOS cells), cloning the cirruslabs Ubuntu base
   and installing a **broad toolset that builds reliably on arm64** from apt + first-party arm64 upstreams
   (the runner-images install set is x86-centric). Baked: docker.io, the build toolchain (gcc/g++/make/
   cmake/ninja/pkg-config), git + git-lfs, curl/wget/unzip/zip/tar/jq/zstd, Python 3 (+pip/venv/dev),
   Node.js LTS, Go, .NET 8 SDK, GitHub CLI, and the **linux-arm64** Actions runner. Deliberately omitted as
   arm64 gaps (no clean arm64 install or heavy/flaky): Google Chrome + Edge + Selenium, the Android SDK,
   Azure/AWS/GCP CLIs, PowerShell, and the multi-version hosted toolcache — see
   `images/ubuntu-2404-arm64/provision.sh` for the full list a human can opt back in.

## Roadmap

- [x] `ubuntu-2404` cell (the fully-automatic example) — builds green (19 G qcow2), boot-verified
- [x] Real verification harness (`build.sh verify`) — boots the image + runs the toolchain (ubuntu + windows verified)
- [ ] Vendor `runner-images` as a submodule + a daily **bump → build → test → promote** pipeline (AI agent for triage only)
- [ ] Self-hosted build runners (Linux for win/ubuntu, Mac for macOS)
- [x] Full `windows-latest` toolset (VS 2022 + languages/SDKs/toolcache), manifest-parity verified
- [ ] Close the two excluded Windows tools — Android SDK ([#32](https://github.com/premex-ab/runner-images-factory/issues/32)) + 2 VS extensions ([#23](https://github.com/premex-ab/runner-images-factory/issues/23)) — both host-memory-pressure build failures
- [ ] Real Pester validation (replace the stubbed `Invoke-PesterTests`)
- [ ] Optional cloud finalize (AMI / GCE image / Azure VHD) — deferred until needed

## macOS includes Xcode by default

Every `macos-*` cell consumes a **full Xcode image**, pinned by OCI digest in
`config.sh`. Cirrus Labs `*-base` images contain CommandLineTools; they are not
sufficient for iOS builds. The previous `clang --version` / `swift --version`
checks could pass without Xcode or an iOS SDK.

| Image | Xcode | Pinned iOS simulator | Device |
|---|---|---|---|
| macos-ventura | 14.3.1 | 16.4 | iPhone 14 Pro |
| macos-sonoma | 16.1 | 18.1 | iPhone 16 Pro |
| macos-sequoia | 26.3 | 26.3 | iPhone 17 Pro |
| macos-tahoe | 26.5 | 26.3 | iPhone 17 Pro |

`RIF_TART_VM` optionally selects a versioned local VM name for both build and
verify, preserving a previous image for rollback.

`lib/provision-macos.sh` initializes Xcode, installs a missing pinned simulator
runtime, creates the named simulator and installs the Actions runner.
`lib/verify-macos.sh` verifies the selected Xcode version, compiles and links a
UIKit program for both iPhone and simulator, boots a throwaway simulator and
executes that program. The build fails if this gate fails; `./build.sh verify
macos-sequoia` repeats it after a fresh boot. Temporary verification devices are
removed, including on failure. Factory verification never needs Apple signing
credentials. Projects supply their own signing material at job time.

Build on an Apple Silicon Mac with enough disk for the downloaded image, its
local clone and job writes. Full Xcode images are much larger than base images
(roughly 45–70 GB compressed, depending on the release). Publish privately under
an immutable version tag and verify a real CI job before switching a shared pool.
Do not equate an upstream tag's existence with a successful local boot test.
Older OS images cannot compile projects that require a newer Xcode SDK.

### Archived Apple simulator runtimes

Apple may remove older runtimes from `xcodebuild -downloadPlatform`. For the
pinned iOS 26.3 simulator, the runtime's public version is 26.3.1 and its build is
23D8133. When the download is unavailable, supply the original Apple runtime DMG:

```sh
IOS_RUNTIME_DMG=/path/to/saved-ios-runtime.dmg ./build.sh macos-sequoia
```

The host stages it into the build VM; `simctl runtime add` imports it and the
staging copy is removed. Verification checks the configured runtime **build**,
not just its display version. Preserve the Apple DMG privately as a build input.
No machine-specific input paths or private download services belong in this repo.

### Sequoia PDF tooling

The Sequoia cell additionally bakes Ghostscript **10.08.0** and Poppler
**26.12.0**, matching the versions observed in Tryckkort CI run
[47748741888](https://github.com/premex-ab/tryckkort/actions/runs/47748741888).
The selected versions and Apple Silicon Sequoia bottles were confirmed on
2026-12-07 in the upstream [Ghostscript](https://formulae.brew.sh/formula/ghostscript)
and [Poppler](https://formulae.brew.sh/formula/poppler) metadata. Provisioning
uses Homebrew and refuses to silently substitute a newer formula. If the reviewed
versions are no longer available, review and update the pins before rebuilding.
The base OCI digest remains unchanged. Other macOS cells are unaffected.

Both provisioning and fresh-boot verification require these exact CLI versions,
the standard Homebrew RGB and CMYK ICC files (correct header and length), and an
actual PostScript-to-PDF, text-extraction and PNG-rendering probe. Verification
does not download or install anything. The existing Xcode and simulator gate is
also mandatory.

**Candidate acceptance (not yet built or promoted):** on a spare Apple Silicon
host with enough free space and no competing CI workloads, use a unique local VM
name, never the live runner name:

```sh
RIF_TART_VM=rif-macos-sequoia-pdf-10.08.0-26.12.0 ./build.sh macos-sequoia
RIF_TART_VM=rif-macos-sequoia-pdf-10.08.0-26.12.0 ./build.sh verify macos-sequoia
```

Keep the currently deployed image untouched. Export the verified candidate to the
existing private immutable image registry, record its digest, test a canary on
the existing Mac runner pool, and compare Tryckkort PDF setup, print export and
browser CI results before any pool rollout. Tryckkort already has a validated
preinstalled Ghostscript fast path; its current Poppler setup remains unchanged
until a canary proves a safe preinstalled fast path. Existing fallback behavior
and the old image must remain available during rollout. This change prepares
factory source only; a successful source CI result is not a successful image boot,
and no new image is automatically deployed.

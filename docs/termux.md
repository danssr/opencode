# OpenCode on Termux/Android

This fork (`danssr/opencode`) builds the real OpenCode CLI natively for
Termux on Android aarch64 (bionic libc): no proot, no glibc runner. The build is
the stock Bun-compiled CLI plus an android target, bionic native modules, a
bionic OpenTUI renderer and a launcher that sets the Termux environment.

Design: `docs/superpowers/specs/2026-12-13-android-termux-native-design.md`.
Everything that needs a device is marked **[device]** below: it has not been run
in this repository's CI or on a development host.

## Prerequisites

On the Termux device:

```bash
pkg install git bun zig rust binutils clang jq openssl coreutils xz-utils
```

- `bun` runs the build and tests; the repo pins `bun@1.4.4` (`packageManager`).
- `zig` builds the OpenTUI renderer, `rust`/`cargo` (plus `clang` or
  `ndk-multilib`) builds bun-pty, `binutils` provides `readelf` for the
  post-build checks.
- `jq` reads the pinned `@opentui/core` version from `package.json`.
- `openssl` provides the CA bundle at `$PREFIX/etc/tls/cert.pem`, which the
  launcher exports as `SSL_CERT_FILE`.
- `coreutils` provides `timeout`, which `script/termux/smoke.sh` uses to bound
  the TUI startup check (Termux's base install does not include it).
- `xz-utils` decompresses the CLI artifact downloaded by
  `script/termux/install-prebuilt.sh` (240MB binary shipped as a ~69MB `.xz`).
- `ndk-multilib` is only needed for cross builds of bun-pty from a non-aarch64
  host (see `script/termux/bun-pty.sh`).

Clone the fork and the upstream remote used for rebasing:

```bash
git clone https://github.com/danssr/opencode opencode-native
cd opencode-native
git remote add upstream https://github.com/anomalyco/opencode
git checkout termux-native
bun install
```

## Prebuilt install (no compilation on the device)

The release page <https://github.com/danssr/opencode/releases/tag/termux>
holds prebuilt bionic artifacts (OpenTUI renderer, bun-pty library, CLI binary).
After `bun install` once for `node_modules`:

```bash
bash script/termux/install-prebuilt.sh          # verifies sha256 and installs everything
bash script/termux/install-prebuilt.sh --refresh  # force a re-download
opencode
```

Skip the Build section below when using this.

## Build

The build target is `linux-arm64-android` (the compile target is Bun's
`bun-linux-aarch64-android`). The output is
`packages/cli/dist/cli-linux-arm64-android/bin/opencode`.

Native pieces first, on the device, after `bun install`:

```bash
# libopentui.so for bionic -> $PREFIX/lib/opentui/libopentui.so
script/termux/opentui.sh

# bun-pty's rust-pty library -> node_modules/bun-pty/rust-pty/target/release/librust_pty_arm64.so
script/termux/bun-pty.sh
```

Both scripts read `PREFIX` (set by Termux), clone the pinned OpenTUI /
bun-pty sources into `.cache/` and build for `aarch64-linux-android`.
`opentui.sh` honours `OPENTUI_SRC`, `OPENTUI_BIONIC_INCLUDE`, `OPENTUI_ANDROID_API`
(defaults to the device's SDK level) and `OPENTUI_BIONIC_LIB_DIR`; `bun-pty.sh`
honours `BUN_PTY_SRC`, `NDK` and `ANDROID_API`, and on a non-bionic host it only
builds unless you pass `--install`.

Then the CLI:

```bash
cd packages/cli
OPENCODE_TARGET=linux-arm64-android bun run script/build.ts --skip-web-ui
```

- `OPENCODE_TARGET` selects the android entry of `allTargets`
  (`packages/cli/script/target.ts`). `--single` alone would not work on the
  device: it keeps only targets whose `os`/`arch` equal `process.platform`/
  `process.arch` and whose `abi` is undefined, and Termux reports
  `process.platform === "android"` while the target is `linux` + `android`
  ABI, so android is never selected. Use `OPENCODE_TARGET`.
- `--skip-web-ui` is needed unless a Rune Web bundle exists at
  `packages/desktop/target/web` (or `OPENCODE_WEB_DIR` is set): the CLI build
  embeds it.
- `BUN_COMPILE_RELEASE=bun-v1.4.4` fetches the official
  `bun-linux-aarch64-android.zip` base binary instead of using the local Bun.
  It needs network access (and `GH_TOKEN`/`GITHUB_TOKEN` for the GitHub API on
  shared IPs).
- Without `OPENCODE_TARGET` the build compiles every target in `allTargets`;
  use the env var to build only android.

## Install

```bash
script/termux/install.sh
```

This copies the built binary to `$PREFIX/bin/opencode.bin`, the launcher to
`$PREFIX/bin/opencode-launcher` and writes a `$PREFIX/bin/opencode` wrapper that
execs the launcher with the binary and `"$@"`. It requires `PREFIX` and the
android build above.

The launcher (`script/termux/launcher.sh`) sets:

| Variable | Value |
| --- | --- |
| `TMPDIR` | `${TMPDIR:-$PREFIX/tmp}` (Termux has no `/tmp`) |
| `LD_PRELOAD` | unset (Termux preloads `libtermux-exec`) |
| `LD_LIBRARY_PATH` | `$PREFIX/lib` prepended |
| `OPENTUI_LIB_PATH` | `${OPENTUI_LIB_PATH:-$PREFIX/lib/opentui/libopentui.so}` |
| `SSL_CERT_FILE` | `$PREFIX/etc/tls/cert.pem` when it exists |

`script/termux/launcher.test.sh` checks the launcher on any host (`bash
script/termux/launcher.test.sh`).

## Verify

**[device]** From a git repository, with `opencode` on `PATH`:

```bash
script/termux/smoke.sh
```

It runs `opencode --version`, `opencode run --help`, then starts the TUI under
`timeout` (`SMOKE_TIMEOUT`, default 5s) and fails on a seccomp kill (`SIGSYS`,
exit 159, "Bad system call") or on a startup log that mentions a syscall trap.
It then reads the newest log (`SMOKE_LOG_DIR`, default
`$XDG_DATA_HOME/opencode/log`) and fails if the log says
`watcher backend not supported` or has no `watcher started`. Overrides:
`OPENCODE_BIN`, `SMOKE_TIMEOUT`, `SMOKE_LOG_DIR`.

The full manual checklist, beyond the smoke test:

- [ ] `opencode --version`
- [ ] TUI starts and renders
- [ ] prompt round-trip (a reply comes back)
- [ ] shell tool execution (PTY)
- [ ] file edit triggers a watcher event
- [ ] web fetch (DNS and TLS work)
- [ ] `opencode service status` is healthy, no `SIGSYS` in the log

## Upstream sync

The android work lives on `termux-native` and is rebased onto upstream at each
release. `dev` is the release branch: it tracks upstream plus the repository
automation (the workflows), so it merges upstream instead of fast-forwarding.
`termux-native` is rebased, never merged, and a weekly workflow
(`.github/workflows/termux-sync.yml`, on `dev`) tries the rebase for you and
opens a PR or issue when it cannot.

```bash
git fetch upstream
git checkout termux-native
git rebase upstream/dev

# after the branch is tested, update the release branch
git checkout dev && git merge upstream/dev   # upstream changes
git merge termux-native                      # the android patch set
```

Resolve conflicts in the files this fork touches (list below) by keeping the
android additions on top of the new upstream code. Then rebuild and rerun the
checks:

```bash
bun install
bun run check
script/termux/launcher.test.sh
# the device: opentui.sh, bun-pty.sh, the CLI build, install.sh, smoke.sh
```

Pushing a rebase rewrites history: `git push --force-with-lease origin
termux-native`.

## Patch inventory

The fork's changes against upstream `dev`, by area. Every file here is a
rebase conflict candidate.

Build target and native resolution (`packages/cli`):

- `script/target.ts`: the `androidTarget` entry and the exported
  `targetName`/`bunAssetName`/`compileTarget` helpers.
- `script/build.ts`: android in `allTargets`, the android native packages in
  the targeted install, android handling for `OPENTUI_LIBC`/`FFF_LIBC`/`OPENCODE_LIBC`.
- `script/build.test.ts`: target and asset-name expectations.
- `script/opencode-pty.ts`: `abi` accepts `"android"`.
- `script/ripgrep.ts`, `script/ripgrep.test.ts`: android maps to the static
  musl aarch64 ripgrep.
- `script/node-assets.ts`: the android-unsupported error for the Node distribution.
- `src/node/target.ts`, `src/node/target.test.ts`: android in the node target platforms.
- `package.json`: the `@ff-labs/fff-bin-android-arm64` devDependency.

Runtime (`packages/core`):

- `src/filesystem/watcher-binding.ts`, `src/filesystem/watcher.ts`,
  `test/filesystem/watcher.test.ts`: android loads
  `@parcel/watcher-android-arm64` and uses the inotify backend.
- `package.json`: `@parcel/watcher-android-arm64` as an optional dependency.

Dependencies and patches:

- `package.json` (root): the `@opentui/core@0.9.13` patched dependency.
- `bun.lock`: the android packages.
- `patches/@opentui%2Fcore@0.9.13.patch`: check `OPENTUI_LIB_PATH` before the
  native asset descriptor (the TUI has no OpenTUI platform package on android;
  the launcher exports the path to the bionic library).
- `patches/@ff-labs%2Ffff-bun@0.10.5.patch`: android loads
  `@ff-labs/fff-bin-android-arm64/libfff_c.so`.

Termux tooling:

- `script/termux/opentui.sh`, `bun-pty.sh`, `install.sh`, `launcher.sh`,
  `launcher.test.sh`, `smoke.sh`.

Docs:

- `docs/termux.md` (this file), `docs/superpowers/specs/` and
  `docs/superpowers/plans/` for the design and plan.

For changes worth upstreaming (accepting an android target, the watcher
mapping), open PRs upstream so this list shrinks over time.

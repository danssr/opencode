# OpenCode native for Termux/Android: design

Date: 2026-12-13
Status: host-verifiable work is done (Tasks 1-10); on-device verification is
pending. Remaining, on a Termux device, per `docs/termux.md`:

- [ ] build `libopentui.so` (`script/termux/opentui.sh`) and bun-pty (`script/termux/bun-pty.sh`)
- [ ] build the android CLI and install it (`script/termux/install.sh`)
- [ ] `script/termux/smoke.sh`: no seccomp trap, watcher started
- [ ] TUI startup, prompt round-trip, shell tool (PTY), file edit + watcher event, web fetch, `opencode service status`

No on-device result has been recorded yet.
Fork: `danssr/opencode-native` (fork of `anomalyco/opencode`, default branch `dev`)
Work branch: `android-native`

## Intent

Run the real OpenCode CLI natively on Termux (Android, aarch64), with no proot and
no glibc runner, from our own fork so we can rebase onto upstream releases.

The user wants a fork they own, kept in sync with upstream, not a one-off patch
to a downloaded binary.

## Why this shape

- Termux is bionic (Android libc), and the shipped OpenCode binaries are glibc
  or musl Linux builds. They do not run as-is.
- Bun >= 1.4 ships official Android targets
  (`bun-linux-aarch64-android`), and OpenCode's CLI build compiles with
  `bun build --compile`. That makes a true bionic build possible without
  cross-compiling Bun itself (the earlier approach of guysoft/opencode-termux).
- Community projects already prove the space: Astreele/opencode-android
  (pure bionic, single binary), Spectra010s/opencode-termux (JS bundle on
  Termux's `bun`), Thr45hx and rexroze (glibc loader shims). We build on the
  first shape, inside our fork.
- The Rust client (`packages/cli-rs`, `opencode-native`) is only a TUI client
  of the TypeScript server: it starts the server from `OPENCODE_TS_BIN`, an
  `opencode` binary beside itself, or `opencode` on `PATH`. It does ship as a
  prerelease (`release-cli-rs.yml`), but it does not remove the Bun runtime, so
  it is out of scope.

## Goals

- A `opencode` CLI binary built from this fork that runs on Termux aarch64.
- TUI, `opencode run`, PTY (shell execution and the interactive terminal), file
  watching, and web fetch work.
- A reproducible build: on the Termux device (native aarch64) and, where
  possible, cross-compiled from an x86_64 Linux host.
- Upstream sync stays cheap: our changes are a small, isolated patch set.

## Non-goals

- Android 32-bit or x86.
- The desktop app or web UI (`opencode pair`) on Android.
- Fixing the Rust client for Android.
- Publishing to Play Store or F-Droid.
- Supporting non-Termux Android shells in the first version.

## Anti-goals

- A fragile glibc shim that breaks on the next Bun/OpenTUI update.
- A fork that drifts so far it cannot be rebased.
- Claiming success without running it on the device.

## Constraints and facts found in the tree

- `packages/cli/script/build.ts` defines `allTargets` with linux/darwin/win32
  only. Compile targets go through `compileExecutable()` (`BUN_COMPILE_RELEASE`
  downloads `bun-<platform>-<arch>[-<abi>][-baseline].zip` from a Bun GitHub
  release) and `Bun.Build` `compile.target` / `executablePath`.
- Native bindings are selected per target in that same file:
  - `@opencode/pty` (`resolveOpencodePty`): gnu/musl arm64 binaries exist. The
    musl one is statically linked (verified: `npm pack` + `file` shows
    "statically linked" for `@opencode/pty-linux-arm64-musl@0.6.1`, while the
    gnu one is a PIE with `/lib/ld-linux-aarch64.so.1`), which suggests it can
    run on Android.
  - `@parcel/watcher-<os>-<arch>[-<abi>]`: `@parcel/watcher-android-arm64`
    exists on npm (2.6.0 latest; the repo pins 2.5.1).
  - `@number0/iroh`: `@number0/iroh-android-arm64` exists as an optional dep in
    `bun.lock`; only the build mapping lacks an android branch.
  - `@ff-labs/fff`: `@ff-labs/fff-bin-android-arm64@0.10.5` exists as an
    optional dep in `bun.lock`; `FFF_LIBC` is a separate selection knob, not
    evidence of missing packages.
  - OpenTUI: in the TS CLI, `@opentui/core` loads `libopentui.so` from an
    optional platform npm package (`@opentui/core-linux-arm64-musl` etc.),
    selected by the `process.env.OPENTUI_LIBC` define (`build.ts:250`). There
    is no android package, so we must build `libopentui.so` for bionic and
    provide it (e.g. as a local package or via a build step). In cli-rs it is a
    static archive `libopentui.a` instead, which is out of scope.
- `bun-pty` (the interactive terminal PTY, `packages/core/src/pty/pty.bun.ts:2`)
  is a separate native dependency from the embedded `@opencode/pty` daemon. The
  npm tarball ships prebuilt `librust_pty_arm64_musl.so`/`librust_pty_arm64.so`
  plus the Rust source in `rust-pty/`, so it can be rebuilt for bionic.
- `watcher.ts:25-28` (`getBackend()`) has no `android` branch, so even with the
  right watcher package, file watching logs "watcher backend not supported"
  (`watcher.ts:258-261`). This must be patched to map android to `inotify`.
- `ripgrep.ts` only knows `musl`, and `PLATFORM` has no android key, so an
  android target would embed the glibc rg, which will not run under bionic.
  Runtime falls back to a system `rg` (`ripgrep/binary.ts:90-100`), so it
  degrades silently unless we map android to the musl rg (which is static).
- `install` currently rejects android (`install:112-115`) and installs to
  `$HOME/.opencode/bin` (`install:70`), so reusing it needs edits; a fresh
  launcher script avoids that.
- Android's seccomp policy traps some syscalls Bun uses (`close_range`,
  `openat2`, `fchmodat2`, ...). Bun upstream has an ENOSYS fallback fix
  (oven-sh/bun#39775) referenced by guysoft/opencode-termux. We need a Bun build
  (or release) that includes it.
- Bun v1.4.4 (the repo's pinned `packageManager`, `package.json:8`) publishes
  Android base binaries on GitHub: `bun-linux-aarch64-android.zip` (confirmed
  via the GitHub API with the `gh` token). The runtime on Termux reports
  `process.platform === "android"` (oven-sh/bun#30666), while the build target
  is expressed as `linux` + android ABI. This identity question is decided
  below.
- Termux has no `/tmp`; `TMPDIR=$PREFIX/tmp`. Termux preloads a bionic
  `libtermux-exec` via `LD_PRELOAD`, harmful to glibc processes (not relevant
  for bionic, but relevant for child processes).
- `/etc/resolv.conf` does not exist on Android; DNS goes through libc
  properties. Bun's resolver must cope or be shimmed.
- Termux repositories provide `zig`, `rust`, `bun`, and `nodejs` for aarch64,
  so native builds on-device are plausible (zig for the OpenTUI renderer, bun
  for the build script).

## Approaches considered

1. **Bionic Bun CLI in the fork** (chosen). Add an android target to the build,
   supply bionic native modules, build OpenTUI for bionic, solve seccomp.
   Best long-term result: single binary, full speed, no shims.
2. **JS bundle on Termux's `bun`** (Spectra010s' shape). No Bun build needed,
   but version-coupled to Termux's bun and still needs bionic native modules.
   Easier to sync, less native.
3. **glibc loader shim** (Thr45hx/rexroze). Smallest patch, full native speed,
   but brittle around seccomp/DNS and depends on Termux glibc packages. Not a
   real fork-worthy solution.

We picked 1 because it matches "native, own fork, syncable" best, and its patch
is mostly confined to the build scripts plus a few binding mappings.

## Design

### Platform identity (decided)

The runtime is `process.platform === "android"` (Bun on Termux), but the
compile target is expressed as `linux` + an android ABI
(`bun-linux-aarch64-android`). We keep both notions explicit:

- `allTargets` gets `{ os: "linux", arch: "arm64", abi: "android" }`, so
  `targetName()` yields `opencode-linux-arm64-android` and `compileExecutable()`
  looks for `bun-linux-aarch64-android.zip`.
- Every runtime platform check that currently keys on `"linux"` must also
  accept `"android"` (watcher backend, bindings suffix, ripgrep, postinstall,
  `node/target.ts`, the `install` script).
- The per-target `package.json` written by the build (`build.ts:264-274`) and
  the archive filter (`pack.ts:25`) keep `os: ["linux"]` for v1, since that is
  the compile target identity; android-specific packaging is a later step.

My call, because the two identities are real and the builder cannot infer
which one wins: the build target stays `linux`-named (matching Bun's asset
names and the existing pipeline), and runtime checks are widened to android.

### Build target

Add to `allTargets` an android entry, e.g.
`{ os: "linux", arch: "arm64", abi: "android" }`, and extend
`targetName`/`compileExecutable`/`Bun.Build.CompileTarget` mapping so it resolves
to Bun's `bun-linux-aarch64-android` base binary. Keep the existing targets
untouched. Type unions (`abi?: "musl"` in `build.ts:45-47`, `opencode-pty.ts:15`,
`ripgrep.ts:8`) are widened to include `"android"`; `build.ts:229` already casts
the target string, so the published `@types/bun` union needs no change.

### Native module mapping

In `packages/cli/script/build.ts` and the related resolvers:

- `@parcel/watcher`: map android to `@parcel/watcher-android-arm64`, and patch
  `watcher.ts:25-28` so `getBackend()` returns `"inotify"` for android. Without
  both, watching silently degrades.
- `@opencode/pty`: try the existing arm64 musl binary first (static); if it
  fails on seccomp/ABI, rebuild the PTY daemon for bionic from its source.
- `bun-pty`: rebuild `librust_pty_arm64*.so` for bionic from the source shipped
  in the npm tarball (`rust-pty/`), replacing the prebuilt glibc/musl library.
  The terminal is core to the TUI, so this is in scope for v1.
- `@number0/iroh`: map android to `@number0/iroh-android-arm64` (exists).
- `@ff-labs/fff`: map android to `@ff-labs/fff-bin-android-arm64` and set the
  `FFF_LIBC` define appropriately (the package suffix decides the binary; the
  define must not be the literal `"android"` if the code expects gnu/musl).
- `ripgrep`: map android to the static musl aarch64 rg so the embedded binary
  runs under bionic; otherwise rely on the system `rg` fallback.
- OpenTUI renderer: build `libopentui.so` for `aarch64-linux-android` using
  Termux's zig (may need a `limits.h` shadow as Spectra010s reports), then
  provide it where `@opentui/core` looks for the platform package. `OPENTUI_LIBC`
  must be set to a value the loader understands, not `"android"` blindly.

### Getting native packages into `node_modules`

`build.ts:75-77` only force-installs `@opentui/core` and `@opencode/pty` with
`--os=* --cpu=* --libc=*`. The android variants of parcel-watcher, fff and iroh
are optional deps and would be filtered out on a linux host install. The plan
adds them to that targeted install (or to the packages' optional deps), so the
android artifacts are present when the build embeds them.

### Bun runtime

Use a Bun android base binary that includes the seccomp ENOSYS fallback. If the
current Bun release lacks it, we pin a Bun version/release that has it, or
apply the upstream Bun patch and build Bun for Android (last resort, heavy).
`BUN_COMPILE_RELEASE` in `build.ts` already supports fetching a specific Bun
release, which keeps this as configuration where possible.

### Runtime environment

A small launcher/install script (new, in `script/` or root) that sets
`TMPDIR=$PREFIX/tmp`, scrubs `LD_PRELOAD` for child processes, sets
`LD_LIBRARY_PATH` for bionic libs (`libc++_shared.so`), handles Termux CA
certificates (`$PREFIX/etc/tls`, since `--use-system-ca` is baked into
`execArgv`), and installs to `$PREFIX/bin/opencode`.

### Distribution scope

v1 is a launcher + local build only. We do not change `pack.ts`'s `os` list or
`postinstall.mjs`'s optional-dependency matching. Publishing an android npm
package is out of scope for v1.


### Sync strategy

- `upstream` remote -> `anomalyco/opencode`; `origin` -> `danssr/opencode-native`.
- `dev` stays pristine (fast-forward from upstream). Our work lives on
  `android-native` as a small series of commits (target entry, bindings,
  OpenTUI build, launcher), rebased onto upstream `dev` at each release.
- For upstreamable fixes (e.g. accepting an android target, watcher mapping),
  open PRs upstream so the patch set shrinks over time.

## Verification

1. Build on this x86_64 Linux host if possible (cross), else on the device.
2. On a Termux device: `opencode --version`, TUI startup, a prompt round-trip,
   shell tool execution (PTY), file edit + watcher events, web fetch (DNS).
3. `opencode service status` healthy, no `SIGSYS` crashes in
   `~/.local/share/opencode/log/opencode.log`.

## Risks

- Seccomp traps beyond what Bun's fallback covers (may need shims or Bun patches).
- OpenTUI renderer may not build cleanly for bionic.
- Bun android support is new; release-to-release churn.
- No device in this session, so on-device verification is the user's step.

## Open questions

- Which Bun release has the android base binary with the seccomp fix?
- Does the arm64 musl PTY daemon run under Android seccomp?
- Is cross-compiling from x86_64 Linux feasible for the renderer, or must it be
  built on-device with Termux zig?

# OpenCode native for Termux/Android Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the real OpenCode CLI natively for Termux/Android aarch64 (bionic), from our fork `danssr/opencode-native`, as a small patch set that rebases onto upstream.

**Architecture:** Add an android target to the existing Bun compile pipeline (`packages/cli/script/build.ts`) modelled as `os: "linux", abi: "android"`, widen runtime platform checks to accept `process.platform === "android"`, map each native dependency to its bionic/static variant, build `libopentui.so` for bionic, and ship a launcher that sets the Termux environment. The build target string is `bun-linux-aarch64-android` (Bun's own asset name; the compile pipeline already derives `bun-<arch>-<abi>` names).

**Tech Stack:** Bun 1.4.x (android compile target exists: `bun-linux-aarch64-android.zip` in bun-v1.4.4), TypeScript, Zig (OpenTUI renderer), Rust (`bun-pty`, PTY daemons), Termux (bionic libc).

**Spec:** `docs/superpowers/specs/2026-12-13-android-termux-native-design.md`

**Repo/branch:** `/home/deus/hyperion/opencode-native`, branch `android-native` (from `dev`). Baseline commit `48c04aa5ba` on `dev` at the time of writing.

## Global Constraints

- Only aarch64 Android; no 32-bit, no x86.
- Do not change existing targets' output: linux glibc/musl, darwin, win32 builds must be byte-identical in behavior.
- Keep `dev` pristine; all work on `android-native`, one logical change per commit, conventional commit messages (`type(scope): summary`), branch name `android-native` (max three words, hyphenated, per AGENTS.md).
- Runtime checks accept `process.platform === "android"`; the compile target stays `linux`-named (`opencode-linux-arm64-android`, `bun-linux-aarch64-android`).
- Never run tests from repo root; run from package directories (`packages/core`, `packages/cli`).
- No `.changeset` files; no generated client files edited by hand.
- No device is available in this session: steps that require a Termux device are marked `[device]` and are the user's to run.
- Every task must leave the repo green for the existing targets (`bun run check` where practical).

## Review Focus

Inputs and failure modes the spec implies but no task's tests exercise, most likely first:

1. **Seccomp trap at runtime (`SIGSYS`)** when Bun calls a syscall Android forbids (`close_range`, `openat2`, `fchmodat2`). Expected: the binary does not crash on startup. Pinned by Task 10's smoke test.
2. **`LD_PRELOAD` leaking into child processes** (Termux preloads `libtermux-exec`), breaking spawned shells/tools. Expected: shells and tools run. Pinned by Task 7's launcher test.
3. **Missing Android CA bundle** making HTTPS fail even though DNS works. Expected: model provider calls succeed. Pinned by Task 7's launcher test.
4. **Watcher silently degraded** (`watcher backend not supported` in the log) despite a successful build. Expected: edits trigger events. Pinned by Task 4's backend test.
5. **Embedded ripgrep failing to exec under bionic** (glibc rg embedded by mistake). Expected: search works with no system `rg`. Pinned by Task 5's platform-mapping test.

---

### Task 1: Android build target in the CLI compile pipeline

**Files:**
- Modify: `packages/cli/script/build.ts:44-61` (`allTargets` type + entries)
- Modify: `packages/cli/script/build.ts:367-378` (`targetName`)
- Test: `packages/cli/script/build.test.ts` (create)

**Interfaces:**
- Produces: `allTargets` entry `{ os: "linux", arch: "arm64", abi: "android" }`; `targetName` yields `opencode-linux-arm64-android`; `compileExecutable` resolves the Bun base asset `bun-linux-aarch64-android.zip`. Later tasks depend on `abi === "android"` being the marker for the android target.

- [ ] **Step 1: Write the failing test**

```ts
// packages/cli/script/build.test.ts
import { describe, expect, test } from "bun:test"
import { targetName, androidTarget } from "./build.ts"

describe("android target", () => {
  test("is named like the linux target with the android abi", () => {
    expect(targetName(androidTarget)).toBe("opencode-linux-arm64-android")
  })
  test("derives Bun's android base asset name", () => {
    expect(bunAssetName(androidTarget)).toBe("bun-linux-aarch64-android")
  })
})
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd packages/cli && bun test script/build.test.ts`
Expected: FAIL, `androidTarget`/`bunAssetName` not exported (import error).

- [ ] **Step 3: Implement the target**

In `packages/cli/script/build.ts`: widen the `abi` type to `"musl" | "android"`, add `export const androidTarget = { os: "linux", arch: "arm64", abi: "android" } as const` to `allTargets`, export `targetName`, and extract the asset-name expression currently inline in `compileExecutable` into `export function bunAssetName(item)` returning `["bun", platform, arch === "arm64" ? "aarch64" : arch, abi, avx2 === false ? "baseline" : undefined].filter(Boolean).join("-")`. Verified locally: `bun build --compile --target=bun-linux-aarch64-android` succeeds with Bun 1.4.5 and produces an aarch64 ELF with `/system/bin/linker64`, and bun-v1.4.4 publishes `bun-linux-aarch64-android.zip`.

- [ ] **Step 4: Run test to verify it passes**

Run: `cd packages/cli && bun test script/build.test.ts`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add packages/cli/script/build.ts packages/cli/script/build.test.ts
git commit -m "feat(cli): add android build target"
```

---

### Task 2: Android-aware type unions in build scripts

**Files:**
- Modify: `packages/cli/script/opencode-pty.ts:15` (`libc?: "glibc" | "musl"`)
- Modify: `packages/cli/script/ripgrep.ts:8` (`abi?: "musl"`)
- Test: covered by Task 1's `bun run check` and Tasks 4-5 tests.

**Interfaces:**
- Consumes: `abi: "android"` from Task 1.
- Produces: `resolveOpencodePty({ platform: "linux", arch: "arm64", libc: "android" })` and `resolveRipgrep({ os: "linux", arch: "arm64", abi: "android" })` are type-valid calls.

- [ ] **Step 1: Widen the unions**

In `opencode-pty.ts` change the `Target` type to `libc?: "glibc" | "musl" | "android"`; in `ripgrep.ts` change to `abi?: "musl" | "android"`. No behavioral change yet: both keep their existing linux branches and android falls through to the default until Tasks 5-6.

- [ ] **Step 2: Typecheck**

Run: `cd packages/cli && bun typecheck`
Expected: PASS (no new errors).

- [ ] **Step 3: Commit**

```bash
git add packages/cli/script/opencode-pty.ts packages/cli/script/ripgrep.ts
git commit -m "chore(cli): accept android abi in native resolvers"
```

---

### Task 3: Install android native packages for the build

**Files:**
- Modify: `packages/cli/script/build.ts:75-77` (targeted `bun install`)
- Modify: `packages/core/package.json:115-122` (parcel watcher optional deps)
- Modify: `packages/cli/package.json:66-70` (fff optional deps)

**Interfaces:**
- Consumes: `abi: "android"` target from Task 1.
- Produces: `node_modules/@parcel/watcher-android-arm64`, `node_modules/@ff-labs/fff-bin-android-arm64` and `node_modules/@number0/iroh-android-arm64` exist after install, so later build steps can embed them.

- [ ] **Step 1: Add the packages to the targeted install**

Change the install line so the android run installs the android variants too, e.g. append `@parcel/watcher-android-arm64@2.5.1 @ff-labs/fff-bin-android-arm64@0.10.5` when building the android target (keep the existing `--os="*" --cpu="*" --libc="*"` flags). Add `@parcel/watcher-android-arm64: 2.5.1` to `packages/core/package.json` optionalDependencies, and `@ff-labs/fff-bin-android-arm64: 0.10.5` to `packages/cli/package.json`.

- [ ] **Step 2: Verify**

Run: `cd packages/cli && bun install --os="*" --cpu="*" --libc="*" @parcel/watcher-android-arm64@2.5.1 @ff-labs/fff-bin-android-arm64@0.10.5`
Expected: both directories exist under `node_modules/` (or the workspace's hoisted root). Then `git diff bun.lock` shows only added entries.

- [ ] **Step 3: Commit**

```bash
git add packages/cli/script/build.ts packages/core/package.json packages/cli/package.json bun.lock
git commit -m "chore(cli): include android native packages in the build install"
```

---

### Task 4: Watcher mapping and inotify backend on Android

**Files:**
- Modify: `packages/cli/script/build.ts` (parcel-watcher plugin, `parcelWatcherPackage` expression)
- Modify: `packages/core/src/filesystem/watcher.ts:25-28` (`getBackend`)
- Modify: `packages/core/src/filesystem/watcher-binding.ts:12` (package suffix)
- Test: `packages/core/src/filesystem/watcher.test.ts` (create or extend)

**Interfaces:**
- Produces: `getBackend("android")` returns `"inotify"`; the embedded watcher module is `@parcel/watcher-android-arm64`.

- [ ] **Step 1: Write the failing test**

```ts
// packages/core/src/filesystem/watcher.test.ts
import { describe, expect, test } from "bun:test"
import { backendForPlatform } from "./watcher.ts"

describe("watcher backend", () => {
  test("android uses inotify", () => {
    expect(backendForPlatform("android")).toBe("inotify")
  })
  test("linux still uses inotify", () => {
    expect(backendForPlatform("linux")).toBe("inotify")
  })
})
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd packages/core && bun test src/filesystem/watcher.test.ts`
Expected: FAIL, `backendForPlatform` not exported.

- [ ] **Step 3: Implement**

Refactor `getBackend()` into `export function backendForPlatform(platform: string)` with the existing win32/darwin/linux branches plus `if (platform === "android") return "inotify"`, and `getBackend = () => backendForPlatform(process.platform)`. In `watcher-binding.ts`, treat `"android"` like linux for the suffix and use `-android-arm64` (there is no libc suffix on android packages): `process.platform === "linux" || process.platform === "android"` with the android package name branch. In `build.ts`, map the android target to `@parcel/watcher-android-arm64`.

- [ ] **Step 4: Run test to verify it passes**

Run: `cd packages/core && bun test src/filesystem/watcher.test.ts`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add packages/core/src/filesystem packages/cli/script/build.ts
git commit -m "fix(core): support file watching on android"
```

---

### Task 5: Ripgrep mapping for Android

**Files:**
- Modify: `packages/cli/script/ripgrep.ts:9-12`
- Test: `packages/cli/script/ripgrep.test.ts` (create)

**Interfaces:**
- Consumes: `abi: "android"` union from Task 2.
- Produces: for the android target, `resolveRipgrep` selects the static `aarch64-unknown-linux-musl` rg (`PLATFORM["arm64-linux-musl"]`).

- [ ] **Step 1: Write the failing test**

```ts
// packages/cli/script/ripgrep.test.ts
import { describe, expect, test } from "bun:test"
import { ripgrepPlatform } from "./ripgrep.ts"

describe("ripgrep platform", () => {
  test("android uses the static musl build", () => {
    expect(ripgrepPlatform({ os: "linux", arch: "arm64", abi: "android" })).toBe("arm64-linux-musl")
  })
  test("linux arm64 glibc keeps the gnu build", () => {
    expect(ripgrepPlatform({ os: "linux", arch: "arm64" })).toBe("arm64-linux")
  })
})
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd packages/cli && bun test script/ripgrep.test.ts`
Expected: FAIL, `ripgrepPlatform` not exported.

- [ ] **Step 3: Implement**

Extract the current key expression into `export function ripgrepPlatform(target)`: `const musl = target.os === "linux" && target.arch === "arm64" && (target.abi === "musl" || target.abi === "android")`, returning `` `${target.arch}-${target.os}${musl ? "-musl" : ""}` ``. The aarch64 musl rg is statically linked, so it runs under bionic.

- [ ] **Step 4: Run test to verify it passes**

Run: `cd packages/cli && bun test script/ripgrep.test.ts`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add packages/cli/script/ripgrep.ts packages/cli/script/ripgrep.test.ts
git commit -m "fix(cli): use the static ripgrep build for android"
```

---

### Task 6: fff and iroh mappings for Android

**Files:**
- Modify: `packages/cli/script/build.ts` (`fffPackage`/`FFF_LIBC` define at :247-250, iroh plugin at :186-189)
- Modify: `packages/core/src/filesystem/fff.bun.ts:7` (declare type)

**Interfaces:**
- Produces: android build embeds `@ff-labs/fff-bin-android-arm64/libfff_c.so` and `@number0/iroh-android-arm64`; `FFF_LIBC` is not set to `"android"`.

- [ ] **Step 1: Implement the mapping**

In `fff.bun.ts` the runtime selects the linux package by `process.arch` + `FFF_LIBC`. Since Termux reports `platform === "android"`, the `platform === "linux"` branch never runs, so the mapping must come from the patched package itself. Preferred patch: extend the package's `resolveEmbeddedLibPath` (via the existing `patches/@ff-labs%2Ffff-bun@0.10.5.patch`) with an `if (process.platform === "android") return importFile(import("@ff-labs/fff-bin-android-arm64/libfff_c.so", { with: { type: "file" } }))` branch. Keep the `FFF_LIBC` define as `"gnu"` for android (it is only read inside the linux branch). For iroh, add an android branch to the `irohPackage` expression: `@number0/iroh-android-arm64`.

- [ ] **Step 2: Verify the patch applies and typecheck**

Run: `cd packages/cli && bun typecheck`
Expected: PASS.

- [ ] **Step 3: Commit**

```bash
git add packages/cli/script/build.ts packages/core/src/filesystem/fff.bun.ts patches
git commit -m "fix(cli): map fff and iroh to android packages"
```

---

### Task 7: Termux launcher and environment

**Files:**
- Create: `script/termux/launcher.sh`
- Create: `script/termux/install.sh`
- Test: `script/termux/launcher.test.sh`

**Interfaces:**
- Produces: `install.sh` copies the built binary to `$PREFIX/bin/opencode` and the launcher; the launcher exports `TMPDIR=${TMPDIR:-$PREFIX/tmp}`, unsets `LD_PRELOAD`, exports `LD_LIBRARY_PATH="$PREFIX/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"`, and sets `SSL_CERT_FILE="$PREFIX/etc/tls/cert.pem"` if that file exists.

- [ ] **Step 1: Write the failing test**

```sh
# script/termux/launcher.test.sh
#!/usr/bin/env bash
set -euo pipefail
PREFIX=$(mktemp -d)
export PREFIX LD_PRELOAD=libtermux-exec.so TMPDIR=
mkdir -p "$PREFIX/tmp" "$PREFIX/etc/tls" "$PREFIX/bin"
touch "$PREFIX/etc/tls/cert.pem"
cat > "$PREFIX/bin/opencode.bin" <<'EOF'
#!/usr/bin/env bash
echo "LD_PRELOAD=${LD_PRELOAD:-unset}"
echo "TMPDIR=$TMPDIR"
echo "SSL_CERT_FILE=${SSL_CERT_FILE:-unset}"
echo "LD_LIBRARY_PATH=${LD_LIBRARY_PATH:-unset}"
EOF
chmod +x "$PREFIX/bin/opencode.bin"
bash "$(dirname "$0")/launcher.sh" "$PREFIX/bin/opencode.bin" > out.txt
grep -q 'LD_PRELOAD=unset' out.txt
grep -q "TMPDIR=$PREFIX/tmp" out.txt
grep -q "SSL_CERT_FILE=$PREFIX/etc/tls/cert.pem" out.txt
grep -q "LD_LIBRARY_PATH=$PREFIX/lib" out.txt
rm -rf "$PREFIX" out.txt
echo PASS
```

- [ ] **Step 2: Run test to verify it fails**

Run: `bash script/termux/launcher.test.sh`
Expected: FAIL, `launcher.sh` not found.

- [ ] **Step 3: Implement the launcher**

```sh
# script/termux/launcher.sh
#!/usr/bin/env bash
# Runs the OpenCode binary with the environment Termux needs.
set -euo pipefail
export TMPDIR="${TMPDIR:-$PREFIX/tmp}"
unset LD_PRELOAD
export LD_LIBRARY_PATH="$PREFIX/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
if [ -f "$PREFIX/etc/tls/cert.pem" ]; then export SSL_CERT_FILE="$PREFIX/etc/tls/cert.pem"; fi
exec "$@"
```

And `install.sh` that copies `packages/cli/dist/opencode-linux-arm64-android/bin/opencode` to `$PREFIX/bin/opencode.bin`, writes a wrapper `$PREFIX/bin/opencode` calling `launcher.sh "$PREFIX/bin/opencode.bin" "$@"`, and chmod +x both.

- [ ] **Step 4: Run test to verify it passes**

Run: `bash script/termux/launcher.test.sh`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add script/termux
git commit -m "feat: add termux launcher and install script"
```

---

### Task 8: OpenTUI bionic renderer

**Files:**
- Create: `script/termux/opentui.sh` (builds `libopentui.so` for bionic, places it where `@opentui/core` finds it)
- Modify: `packages/cli/script/build.ts:250` (`OPENTUI_LIBC` define)

**Interfaces:**
- Consumes: `ABI=android` target from Task 1.
- Produces: at runtime `OPENTUI_LIB_PATH` points at the bionic `libopentui.so`; `OPENTUI_LIBC` is `"musl"` (the loader's accepted values are only unset/glibc/musl, verified in `@opentui/core`'s `getCurrentNodeAssetTarget`).

- [ ] **Step 1: Implement the define**

In `build.ts`, set `"process.env.OPENTUI_LIBC": JSON.stringify("musl")` when `item.abi === "android"`, and `"process.env.OPENTUI_LIB_PATH": JSON.stringify("<installed path>")` so the loader takes our bionic library instead of a platform package (verified: `resolveNativeLibraryPath` checks `OPENTUI_LIB_PATH` first).

- [ ] **Step 2: Implement the renderer build script**

`script/termux/opentui.sh` fetches the OpenTUI source for the pinned version (from the `@opentui/core` dependency in `package.json`), builds `libopentui.so` with Termux zig for `aarch64-linux-android` (needs the `limits.h` shadow noted by Spectra010s), and installs it to `$PREFIX/lib/opentui/libopentui.so`. `[device]` build; the script is written here and run on the device.

- [ ] **Step 3: Verify**

Run (host): `cd packages/cli && bun typecheck`
Expected: PASS. `[device]` run `script/termux/opentui.sh` and `opencode` opens the TUI.

- [ ] **Step 4: Commit**

```bash
git add script/termux/opentui.sh packages/cli/script/build.ts
git commit -m "feat: build opentui for android"
```

---

### Task 9: bun-pty bionic rebuild

**Files:**
- Create: `script/termux/bun-pty.sh`
- Modify: `patches/bun-pty@0.4.11.patch` only if needed for android

**Interfaces:**
- Produces: `librust_pty_arm64.so` built for bionic, installed where `bun-pty`'s `src/terminal.ts` dlopens it.

- [ ] **Step 1: Implement the script**

`script/termux/bun-pty.sh` unpacks `bun-pty@0.4.11` (npm), builds `rust-pty` with `cargo build --release --target aarch64-linux-android` (rust from Termux; android target via NDK or Termux's rust android support), and copies the resulting `.so` into the bun-pty install directory under `node_modules`. `[device]` build.

- [ ] **Step 2: Verify**

Run (host): `cd packages/core && bun typecheck`
Expected: PASS. `[device]`: the TUI's terminal panel works and `opencode run` executes a shell tool.

- [ ] **Step 3: Commit**

```bash
git add script/termux/bun-pty.sh
git commit -m "feat: rebuild bun-pty for android"
```

---

### Task 10: Seccomp smoke test and android-aware node target

**Files:**
- Modify: `packages/cli/src/node/target.ts:1` (platforms list)
- Create: `script/termux/smoke.sh`
- Test: `packages/cli/src/node/target.test.ts` (create or extend)

**Interfaces:**
- Produces: `nodeTarget("android", "arm64")` does not throw and maps `@parcel/watcher-android-arm64`, `@ff-labs/fff-bin-android-arm64`; `smoke.sh` runs the installed binary's `--version`, `opencode run --help`, and a watcher check, failing on `SIGSYS`/exit 159.

- [ ] **Step 1: Write the failing test**

```ts
// packages/cli/src/node/target.test.ts
import { describe, expect, test } from "bun:test"
import { nodeTarget } from "./target.ts"

describe("node target android", () => {
  test("maps android native packages", () => {
    const t = nodeTarget("android", "arm64")
    expect(t.parcelWatcherPackage).toBe("@parcel/watcher-android-arm64")
    expect(t.fffPackage).toBe("@ff-labs/fff-bin-android-arm64")
  })
})
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd packages/cli && bun test src/node/target.test.ts`
Expected: FAIL, `Unsupported Node executable target: android-arm64`.

- [ ] **Step 3: Implement**

Add `"android"` to `platforms`, and android-specific branches for the package names (no `-glibc`/`-gnu` suffix on android). Write `script/termux/smoke.sh`: `opencode --version`, then `opencode run --help`, then start `opencode` with a 5s timeout and grep the log for `SIGSYS`/`Bad system call`/exit 159. `[device]` run.

- [ ] **Step 4: Run test to verify it passes**

Run: `cd packages/cli && bun test src/node/target.test.ts`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add packages/cli/src/node packages/cli/src/node/target.test.ts script/termux/smoke.sh
git commit -m "feat(cli): support android in the node target"
```

---

### Task 11: On-device end-to-end verification and sync notes

**Files:**
- Modify: `docs/superpowers/specs/2026-12-13-android-termux-native-design.md` (mark verification results)
- Create: `docs/termux.md` (how to build, install, and rebase)

**Interfaces:**
- Produces: documented, reproducible build + install steps and the upstream sync procedure.

- [ ] **Step 1: `[device]` Run the full verification**

On Termux: build all native pieces (`opentui.sh`, `bun-pty.sh`), run `cd packages/cli && bun run script/build.ts --single` (or with `OPENCODE_TARGET=linux-arm64-android`), run `script/termux/install.sh`, then `script/termux/smoke.sh`. Record: `opencode --version`, TUI startup, prompt round-trip, shell tool (PTY), file edit + watcher event, web fetch, `opencode service status`.

- [ ] **Step 2: Write `docs/termux.md`**

Include the exact commands, the environment variables, and the rebase procedure: `git fetch upstream && git rebase upstream/dev android-native`, resolving conflicts in the files touched by Tasks 1-10.

- [ ] **Step 3: Commit**

```bash
git add docs/termux.md docs/superpowers/specs
git commit -m "docs: termux build and sync guide"
```

---

## Self-Review

- **Spec coverage:** build target (T1), types (T2), node_modules (T3), watcher (T4), ripgrep (T5), fff/iroh (T6), launcher/env (T7), OpenTUI (T8), bun-pty (T9), seccomp/node target (T10), verification/docs (T11). All spec sections have a task.
- **Type consistency:** `abi: "android"` is the single marker; `ripgrepPlatform`, `backendForPlatform`, `bunAssetName`, `androidTarget` are the names used across tasks.
- **Review Focus:** each of the five lines is pinned by a named task (T10 seccomp, T7 preload, T7 CA, T4 watcher, T5 ripgrep).
- **Proportion:** steps name files, functions and expected outputs; bodies appear only where the spec or test does not determine them (launcher script, test scripts).

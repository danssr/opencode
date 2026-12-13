#!/usr/bin/env bash
# Builds libopentui.so for bionic (Android aarch64) and installs it to
# $PREFIX/lib/opentui/libopentui.so, where the CLI's OPENTUI_LIB_PATH points.
#
# Run this on the device: it needs Termux's zig, git and the checked-out repo.
# The OpenTUI source is pinned to the @opentui/core version in package.json.
set -euo pipefail

: "${PREFIX:?PREFIX is not set}"

script_dir=$(cd "$(dirname "$0")" && pwd)
repo_root=$(cd "$script_dir/../.." && pwd)

# The pinned @opentui/core version lives in the root workspace catalog.
version=$(jq -r '.workspaces.catalog["@opentui/core"] // empty' "$repo_root/package.json" 2>/dev/null || true)
if [ -z "$version" ]; then
  version=$(sed -n '/"catalog"[[:space:]]*:/,/^[[:space:]]*}/p' "$repo_root/package.json" |
    sed -n 's/.*"@opentui\/core": "\([^"]*\)".*/\1/p' | head -1)
fi
[ -n "$version" ] || { echo "error: @opentui/core is not pinned in package.json" >&2; exit 1; }

# This is @opentui/core's repository field, read from the installed package.
opentui_url=https://github.com/anomalyco/opentui
opentui_tag="v$version"
src_dir=${OPENTUI_SRC:-$repo_root/.cache/opentui-src}

command -v zig >/dev/null || { echo "error: zig is required (pkg install zig)" >&2; exit 1; }
command -v git >/dev/null || { echo "error: git is required" >&2; exit 1; }

if [ -d "$src_dir/.git" ] && [ "$(git -C "$src_dir" describe --tags --exact-match 2>/dev/null || true)" != "$opentui_tag" ]; then
  rm -rf "$src_dir"
fi
if [ ! -d "$src_dir/.git" ]; then
  echo ">>> Cloning OpenTUI $opentui_tag into $src_dir"
  mkdir -p "$(dirname "$src_dir")"
  git clone --depth 1 --branch "$opentui_tag" "$opentui_url" "$src_dir"
fi

native_dir="$src_dir/packages/native"
required_zig=$(sed -n 's/.*minimum_zig_version = "\([^"]*\)".*/\1/p' "$native_dir/build.zig.zon")
actual_zig=$(zig version)
if [ "$actual_zig" != "$required_zig" ]; then
  echo "error: OpenTUI $version needs zig $required_zig, found $actual_zig" >&2
  exit 1
fi

# Zig 0.17's translate-c searches the host include dirs, and bionic's limits.h
# ends with #include_next, which would then reach the host's limits.h. Point the
# build at a bionic include dir so the shadowed limits.h stops the chain.
bionic_include=${OPENTUI_BIONIC_INCLUDE:-}
if [ -z "$bionic_include" ] && [ -f "$PREFIX/include/limits.h" ]; then
  bionic_include=$PREFIX/include
fi
if [ -n "$bionic_include" ]; then
  [ -d "$bionic_include" ] || { echo "error: OPENTUI_BIONIC_INCLUDE is not a directory: $bionic_include" >&2; exit 1; }
  export OPENTUI_BIONIC_INCLUDE="$bionic_include"
else
  echo ">>> warning: no bionic limits.h under $PREFIX/include; building without the limits.h shadow" >&2
fi

# Hooks for the Android target on top of the pinned build.zig: bionic includes
# and the limits.h shadow for translate-c, no separate libpthread, and no static
# archive (its bundle-libcxx step cannot link bionic libc).
patch_file=$(mktemp)
trap 'rm -f "$patch_file"' EXIT
cat >"$patch_file" <<'PATCH'
diff --git a/packages/native/build.zig b/packages/native/build.zig
index 46632f5..1aaaeee 100644
--- a/packages/native/build.zig
+++ b/packages/native/build.zig
@@ -451,7 +451,10 @@ fn addNativeAudioDependencies(
         .macos => addMacOSSystemLibraries(b, module, macos_sdk_path.?),
         .linux => {
             module.linkSystemLibrary("dl", .{});
-            module.linkSystemLibrary("pthread", .{});
+            // Bionic keeps pthread in libc and ships no separate libpthread.
+            if (b.graph.environ_map.get("OPENTUI_BIONIC_INCLUDE") == null) {
+                module.linkSystemLibrary("pthread", .{});
+            }
             module.linkSystemLibrary("m", .{});
         },
         else => {},
@@ -489,6 +492,17 @@ fn ghosttyVtAvailable(target: std.Build.ResolvedTarget) bool {
     };
 }
 
+/// Android/bionic builds point OPENTUI_BIONIC_INCLUDE at a bionic include directory.
+/// Zig 0.17's translate-c also searches the host include directories, and bionic's
+/// <limits.h> ends with `#include_next <limits.h>`, which would otherwise reach the
+/// host's limits.h. The empty shadow sits right after the bionic directory so the
+/// chain stops at the sysroot boundary instead of escaping to the host.
+fn addBionicTranslateIncludes(b: *std.Build, step: *std.Build.Step.TranslateC) void {
+    const include_dir = b.graph.environ_map.get("OPENTUI_BIONIC_INCLUDE");
+    if (include_dir) |path| step.addSystemIncludePath(.{ .cwd_relative = path });
+    if (include_dir != null) step.addSystemIncludePath(b.path("src/bionic-include-next"));
+}
+
 fn addTranslatedCImports(
     b: *std.Build,
     module: *std.Build.Module,
@@ -501,6 +515,7 @@ fn addTranslatedCImports(
         .optimize = optimize,
     });
     miniaudio_translate.addIncludePath(b.path("src"));
+    addBionicTranslateIncludes(b, miniaudio_translate);
     module.addImport("miniaudio", miniaudio_translate.createModule());
 
     const yoga_dep = b.dependency("yoga", .{});
@@ -510,6 +525,7 @@ fn addTranslatedCImports(
         .optimize = optimize,
     });
     yoga_translate.addIncludePath(yoga_dep.path(""));
+    addBionicTranslateIncludes(b, yoga_translate);
     module.addImport("yoga", yoga_translate.createModule());
     addContextABIHeader(b, module, optimize, target);
 }
@@ -525,6 +541,7 @@ fn addContextABIHeader(
         .target = target,
         .optimize = optimize,
     });
+    addBionicTranslateIncludes(b, header);
     module.addImport("context_abi_c", header.createModule());
 }
 
@@ -943,7 +960,11 @@ fn buildTarget(
     const build_step = b.step(build_step_name, try std.fmt.allocPrint(b.allocator, "Build for {s}", .{description}));
     for (createLibraries(b, target, optimize, build_options, macos_sdk_path)) |lib| {
         const windows = target.result.os.tag == .windows;
-        if (lib.isStaticLibrary() and (windows or target.result.os.tag == .linux)) {
+        // No static archive on Android: bundle-libcxx spawns a nested zig build-lib
+        // that does not receive this target's libc, and Zig carries no bionic libc.
+        if (lib.isStaticLibrary() and target.result.abi != .android and
+            (windows or target.result.os.tag == .linux))
+        {
             // Linux has no system libc++ to count on, so the archive carries Zig's. MSVC has none of MinGW's
             // runtime, so the Windows archive carries what of it MSVC lacks. The shared library installs the header.
             const run = b.addRunArtifact(bundleTool(b, windows));
diff --git a/packages/native/src/bionic-include-next/limits.h b/packages/native/src/bionic-include-next/limits.h
new file mode 100644
index 0000000..f519205
--- /dev/null
+++ b/packages/native/src/bionic-include-next/limits.h
@@ -0,0 +1,2 @@
+/* Terminates bionic's `#include_next <limits.h>` inside the sysroot.
+   The host glibc limits.h is not a valid target for the Android build. */
PATCH

if git -C "$src_dir" apply --check --reverse "$patch_file" 2>/dev/null; then
  echo ">>> Android build hooks already applied"
else
  git -C "$src_dir" apply --check "$patch_file"
  git -C "$src_dir" apply "$patch_file"
fi

echo ">>> Preparing OpenTUI Zig dependencies"
(cd "$native_dir" && sh scripts/prepare-zig-deps.sh)

echo ">>> Building libopentui.so for aarch64-linux-android"
(cd "$native_dir" && zig build -Doptimize=ReleaseFast -Dlibrary-target=aarch64-linux-android -Dvideo=false)

built="$native_dir/lib/aarch64-linux-android/libopentui.so"
[ -f "$built" ] || { echo "error: $built was not produced" >&2; exit 1; }

installed="$PREFIX/lib/opentui/libopentui.so"
install -Dm755 "$built" "$installed"
echo ">>> Installed $installed"

if command -v readelf >/dev/null && readelf -d "$installed" | grep -q 'NEEDED.*libc\.so'; then
  echo ">>> OK: libopentui.so declares NEEDED libc.so"
else
  echo ">>> warning: libopentui.so has no NEEDED libc.so; Android dlopen may fail (patchelf --add-needed libc.so)" >&2
fi
echo ">>> Run opencode to open the TUI."

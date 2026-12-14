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
libc_conf=
if [ -n "$bionic_include" ]; then
  [ -d "$bionic_include" ] || { echo "error: OPENTUI_BIONIC_INCLUDE is not a directory: $bionic_include" >&2; exit 1; }
  export OPENTUI_BIONIC_INCLUDE="$bionic_include"
  # Bionic's headers require an API level, and its kernel headers (asm/) live
  # one level down in the sysroot. Zig sets neither from the target triple.
  android_api=${OPENTUI_ANDROID_API:-$(/system/bin/getprop ro.build.version.sdk 2>/dev/null || true)}
  export OPENTUI_ANDROID_API="${android_api:-24}"
  if [ -d "$bionic_include/aarch64-linux-android" ]; then
    export OPENTUI_BIONIC_ARCH_INCLUDE="$bionic_include/aarch64-linux-android"
  fi
  # Bionic's libc/libdl/libm have no default search path. Prefer the NDK stub
  # libs when the user has them; otherwise use the device's own runtime libs.
  lib_dir=${OPENTUI_BIONIC_LIB_DIR:-}
  for dir in "$PREFIX"/opt/ndk-multilib/sysroot/usr/lib/aarch64-linux-android/"$OPENTUI_ANDROID_API" /system/lib64 /system/lib; do
    if [ -z "$lib_dir" ] && [ -e "$dir/libc.so" ]; then
      lib_dir=$dir
    fi
  done
  [ -n "$lib_dir" ] && export OPENTUI_BIONIC_LIB_DIR="$lib_dir"
  # --libc gives Zig a bionic libc for C sources and the linker: headers from
  # the Termux sysroot, crt stubs and libraries from $PREFIX/lib.
  libc_conf=$(mktemp)
  {
    echo "include_dir=$bionic_include/aarch64-linux-android"
    echo "sys_include_dir=$bionic_include"
    echo "crt_dir=$PREFIX/lib"
    echo "msvc_lib_dir="
    echo "kernel32_lib_dir="
    echo "gcc_dir=$PREFIX/lib"
    echo "darwin_sdk_dir="
  } >"$libc_conf"
else
  echo ">>> warning: no bionic limits.h under $PREFIX/include; building without the limits.h shadow" >&2
fi

# Hooks for the Android target on top of the pinned build.zig: bionic includes
# and the limits.h shadow for translate-c, no separate libpthread, and no static
# archive (its bundle-libcxx step cannot link bionic libc).
patch_file=$(mktemp)
trap 'rm -f "$patch_file"; [ -n "${libc_conf:-}" ] && rm -f "$libc_conf"' EXIT
cat >"$patch_file" <<'PATCH'
diff --git a/packages/native/build.zig b/packages/native/build.zig
index 46632f5..f38849d 100644
--- a/packages/native/build.zig
+++ b/packages/native/build.zig
@@ -451,7 +451,12 @@ fn addNativeAudioDependencies(
         .macos => addMacOSSystemLibraries(b, module, macos_sdk_path.?),
         .linux => {
             module.linkSystemLibrary("dl", .{});
-            module.linkSystemLibrary("pthread", .{});
+            // Bionic keeps pthread in libc and ships no separate libpthread.
+            if (b.graph.environ_map.get("OPENTUI_BIONIC_LIB_DIR")) |path| {
+                module.addLibraryPath(.{ .cwd_relative = path });
+            } else {
+                module.linkSystemLibrary("pthread", .{});
+            }
             module.linkSystemLibrary("m", .{});
         },
         else => {},
@@ -489,6 +494,30 @@ fn ghosttyVtAvailable(target: std.Build.ResolvedTarget) bool {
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
+    if (include_dir != null) {
+        // Arch-specific kernel headers (asm/) live one level down in the Termux sysroot.
+        const arch_include = b.graph.environ_map.get("OPENTUI_BIONIC_ARCH_INCLUDE");
+        if (arch_include) |path| step.addSystemIncludePath(.{ .cwd_relative = path });
+        // Bionic's headers require an API level; Zig does not set these from the triple.
+        const api = b.graph.environ_map.get("OPENTUI_ANDROID_API") orelse "24";
+        step.defineCMacro("__ANDROID_API__", api);
+        step.defineCMacro("__ANDROID_MIN_SDK_VERSION__", api);
+        // Nullability is type metadata only; translate-c rejects the annotated array parameters.
+        step.defineCMacro("_Nullable", "");
+        step.defineCMacro("_Nonnull", "");
+        step.defineCMacro("_Null_unspecified", "");
+        step.addSystemIncludePath(b.path("src/bionic-include-next"));
+    }
+}
+
 fn addTranslatedCImports(
     b: *std.Build,
     module: *std.Build.Module,
@@ -501,6 +530,7 @@ fn addTranslatedCImports(
         .optimize = optimize,
     });
     miniaudio_translate.addIncludePath(b.path("src"));
+    addBionicTranslateIncludes(b, miniaudio_translate);
     module.addImport("miniaudio", miniaudio_translate.createModule());
 
     const yoga_dep = b.dependency("yoga", .{});
@@ -510,6 +540,7 @@ fn addTranslatedCImports(
         .optimize = optimize,
     });
     yoga_translate.addIncludePath(yoga_dep.path(""));
+    addBionicTranslateIncludes(b, yoga_translate);
     module.addImport("yoga", yoga_translate.createModule());
     addContextABIHeader(b, module, optimize, target);
 }
@@ -525,6 +556,7 @@ fn addContextABIHeader(
         .target = target,
         .optimize = optimize,
     });
+    addBionicTranslateIncludes(b, header);
     module.addImport("context_abi_c", header.createModule());
 }
 
@@ -943,7 +975,11 @@ fn buildTarget(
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
zig_args="-Doptimize=ReleaseFast -Dlibrary-target=aarch64-linux-android -Dvideo=false"
[ -n "$libc_conf" ] && zig_args="$zig_args --libc $libc_conf"
# shellcheck disable=SC2086 # the flag list is intentionally word-split
(cd "$native_dir" && zig build $zig_args)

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

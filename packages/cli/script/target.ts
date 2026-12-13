export const binary = "opencode"

export const androidTarget = { os: "linux", arch: "arm64", abi: "android" } as const

export const allTargets: {
  os: string
  arch: "arm64" | "x64"
  abi?: "musl" | "android"
  avx2?: false
}[] = [
  { os: "linux", arch: "arm64" },
  { os: "linux", arch: "x64" },
  { os: "linux", arch: "x64", avx2: false },
  { os: "linux", arch: "arm64", abi: "musl" },
  { os: "linux", arch: "x64", abi: "musl" },
  { os: "linux", arch: "x64", abi: "musl", avx2: false },
  androidTarget,
  { os: "darwin", arch: "arm64" },
  { os: "darwin", arch: "x64" },
  { os: "darwin", arch: "x64", avx2: false },
  { os: "win32", arch: "arm64" },
  { os: "win32", arch: "x64" },
  { os: "win32", arch: "x64", avx2: false },
]

export function targetName(item: (typeof allTargets)[number]) {
  return [
    binary,
    item.os === "win32" ? "windows" : item.os,
    item.arch,
    item.avx2 === false ? "baseline" : undefined,
    item.abi,
  ]
    .filter(Boolean)
    .join("-")
}

export function bunAssetName(item: (typeof allTargets)[number]) {
  const platform = item.os === "win32" ? "windows" : item.os
  return [
    "bun",
    platform,
    item.arch === "arm64" ? "aarch64" : item.arch,
    item.abi,
    item.avx2 === false ? "baseline" : undefined,
  ]
    .filter(Boolean)
    .join("-")
}

// Bun spells arm64 as aarch64 in compile targets, so the compile target is the Bun asset name.
export function compileTarget(item: (typeof allTargets)[number]) {
  return bunAssetName(item)
}

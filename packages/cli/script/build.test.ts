import { describe, expect, test } from "bun:test"
import { androidTarget, bunAssetName, compileTarget, targetName } from "./target.ts"

describe("android target", () => {
  test("is named like the linux target with the android abi", () => {
    expect(targetName(androidTarget)).toBe("opencode-linux-arm64-android")
  })
  test("derives Bun's android base asset name", () => {
    expect(bunAssetName(androidTarget)).toBe("bun-linux-aarch64-android")
  })
  test("compiles with the canonical aarch64 android target", () => {
    expect(compileTarget(androidTarget)).toBe(bunAssetName(androidTarget))
    expect(compileTarget(androidTarget)).toBe("bun-linux-aarch64-android")
  })
})

describe("existing targets", () => {
  test("keep their names", () => {
    expect(targetName({ os: "linux", arch: "arm64", abi: "musl" })).toBe("opencode-linux-arm64-musl")
    expect(targetName({ os: "win32", arch: "x64", avx2: false })).toBe("opencode-windows-x64-baseline")
    expect(bunAssetName({ os: "linux", arch: "arm64", abi: "musl" })).toBe("bun-linux-aarch64-musl")
    expect(bunAssetName({ os: "win32", arch: "x64", avx2: false })).toBe("bun-windows-x64-baseline")
  })
})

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

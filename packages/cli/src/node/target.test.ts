import { describe, expect, test } from "bun:test"
import { nodeTarget } from "./target.ts"

describe("node target android", () => {
  test("maps android native packages", () => {
    const t = nodeTarget("android", "arm64")
    // The Node distribution is unsupported on android (node-assets.ts rejects
    // it); pin the whole mapping so it is documented rather than advertised.
    expect(t.nodePtyPackage).toBe("@lydell/node-pty-android-arm64")
    expect(t.parcelWatcherPackage).toBe("@parcel/watcher-android-arm64")
    expect(t.fffPackage).toBe("@ff-labs/fff-bin-android-arm64")
    expect(t.fffFfiPackage).toBe("@yuuang/ffi-rs-android-arm64")
  })
})

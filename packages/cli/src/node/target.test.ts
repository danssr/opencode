import { describe, expect, test } from "bun:test"
import { nodeTarget } from "./target.ts"

describe("node target android", () => {
  test("maps android native packages", () => {
    const t = nodeTarget("android", "arm64")
    expect(t.parcelWatcherPackage).toBe("@parcel/watcher-android-arm64")
    expect(t.fffPackage).toBe("@ff-labs/fff-bin-android-arm64")
  })
})

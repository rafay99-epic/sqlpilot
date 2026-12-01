import XCTest
@testable import SQLPilot

final class UpdaterTests: XCTestCase {
  private func latest(tag: String, asset: String = "SQLPilot.dmg") -> Data {
    Data("""
    {"tag_name": "\(tag)", "assets": [{"name": "\(asset)", "browser_download_url": "https://github.com/rafay99-epic/sqlpilot/releases/download/\(tag)/\(asset)"}]}
    """.utf8)
  }

  func testPicksTheDMGOfANewerRelease() throws {
    let release = try Updater.release(from: latest(tag: "v0.10"), newerThan: "0.9")
    XCTAssertEqual(release?.version, "0.10")
    XCTAssertEqual(release?.dmg.lastPathComponent, "SQLPilot.dmg")
  }

  func testNothingWhenCurrentOrWithoutTheDMG() throws {
    XCTAssertNil(try Updater.release(from: latest(tag: "v0.9"), newerThan: "0.9"))
    XCTAssertNil(try Updater.release(from: latest(tag: "v0.8"), newerThan: "0.9"))
    XCTAssertNil(try Updater.release(from: latest(tag: "v1.0", asset: "notes.txt"), newerThan: "0.9"))
  }
}

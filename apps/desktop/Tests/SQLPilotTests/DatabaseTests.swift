import XCTest
@testable import SQLPilot

final class DatabaseTests: XCTestCase {
  private func database(_ line: String) -> Database? { ScriptLine(line).flatMap(Database.init) }

  func testParsesTheListAndKeepsPipesInNames() {
    let db = database("database|24|1700000000|ONLINE|We|ird")
    XCTAssertEqual(db?.name, "We|ird")
    XCTAssertEqual(db?.megabytes, 24)
    XCTAssertEqual(db?.lastBackup, Date(timeIntervalSince1970: 1_700_000_000))
    XCTAssertEqual(database("database|8||ONLINE|New")?.summary(), "8 MB, never backed up")
    XCTAssertEqual(database("database|8||RESTORING|Cut")?.isOnline, false)
    XCTAssertNil(database("detail|Msg 451"))
  }

  func testDatabaseNameDropsTheBrowsersCopyNumber() {
    XCTAssertEqual(DatabaseFile(URL(filePath: "/x/SchoolDb (1).BAK"))?.databaseName, "SchoolDb")
    XCTAssertEqual(DatabaseFile(URL(filePath: "/x/(1).bak"))?.databaseName, "(1)")
    XCTAssertNil(DatabaseFile(URL(filePath: "/x/notes.pdf")))
  }

  func testFreeNameIgnoresCaseLikeSQLServer() {
    XCTAssertEqual(DatabaseFile.freeName("Shop", taken: ["School"]), "Shop")
    XCTAssertEqual(DatabaseFile.freeName("Shop", taken: ["shop", "SHOP_2"]), "Shop_3")
  }

  func testKnowsWhetherAScriptNamesItsDatabase() throws {
    func names(_ text: String, _ encoding: String.Encoding = .utf8) throws -> Bool? {
      let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).sql")
      defer { try? FileManager.default.removeItem(at: url) }
      try text.write(to: url, atomically: true, encoding: encoding)
      return DatabaseFile(url)?.namesDatabase
    }
    XCTAssertEqual(try names("-- week 3\r\nuse [SchoolDb]\r\nGO"), true)
    XCTAssertEqual(try names("CREATE  DATABASE Shop;", .utf16), true)
    XCTAssertEqual(try names("CREATE TABLE T (used int); -- use it"), false)
  }

  @MainActor
  func testConnectionStringQuotesOnlyNamesThatNeedIt() {
    XCTAssertEqual(ServerModel.connectionValue("SchoolDb"), "SchoolDb")
    XCTAssertEqual(ServerModel.connectionValue("a;b\"c"), "\"a;b\"\"c\"")
  }
}

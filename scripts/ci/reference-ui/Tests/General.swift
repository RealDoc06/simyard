import XCTest

final class General: XCTestCase {
    func testOpenGeneral() throws {
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.activate()
        let rows = settings.descendants(matching: .any)
        let general = rows.matching(NSPredicate(format: "label == %@", "General")).firstMatch
        XCTAssertTrue(general.waitForExistence(timeout: 45))
        general.tap()
        let about = rows.matching(NSPredicate(format: "label == %@", "About")).firstMatch
        XCTAssertTrue(about.waitForExistence(timeout: 45))

        // Hold the view until the host's simctl screenshot has finished.
        let ready = FileManager.default.temporaryDirectory.appendingPathComponent("simyard-general-ready")
        try Data().write(to: ready)
        for _ in 0..<90 {
            if !FileManager.default.fileExists(atPath: ready.path) { return }
            Thread.sleep(forTimeInterval: 1)
        }
        XCTFail("Host did not acknowledge the General screenshot")
    }
}

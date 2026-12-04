import XCTest

final class General: XCTestCase {
    // Hold each screen until the host's simctl command has finished.
    private func ready(_ screen: String) throws {
        let marker = FileManager.default.temporaryDirectory.appendingPathComponent("simyard-ready-" + screen)
        try Data().write(to: marker)
        for _ in 0..<120 {
            if !FileManager.default.fileExists(atPath: marker.path) { return }
            Thread.sleep(forTimeInterval: 1)
        }
        XCTFail("Host did not acknowledge the " + screen + " screen")
    }

    func testOpenGeneral() throws {
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.activate()
        let rows = settings.descendants(matching: .any)
        let general = rows.matching(NSPredicate(format: "label == %@", "General")).firstMatch
        XCTAssertTrue(general.waitForExistence(timeout: 45))
        XCUIDevice.shared.press(.home)
        try ready("home")

        XCTAssertTrue(general.waitForExistence(timeout: 45))
        try ready("settings")
        general.tap()
        let about = rows.matching(NSPredicate(format: "label == %@", "About")).firstMatch
        XCTAssertTrue(about.waitForExistence(timeout: 45))
        try ready("general")
    }
}

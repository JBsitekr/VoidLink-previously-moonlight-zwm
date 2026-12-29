import XCTest
final class UITests: XCTestCase {
    func run(_ name: String, _ body: (XCUIApplication) -> Void) {
        let app = XCUIApplication(); app.launchArguments = ["-uitest"]; app.launch()
        guard app.keys["ㄱ"].waitForExistence(timeout: 40) else {
            print("SIMUI \(name): no Korean keyboard, keys=\(app.keys.allElementsBoundByIndex.prefix(8).map(\.label))"); XCTFail(); return }
        body(app); sleep(2)
        print("SIMUI \(name): \(app.staticTexts["out"].label)")
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); a.lifetime = .keepAlways; a.name = name; add(a)
        app.terminate()
    }
    func testAll() {
        run("ㄱㅏ, pause, TAB, ㄱ") { a in a.keys["ㄱ"].tap(); a.keys["ㅏ"].tap(); sleep(2); a.buttons["SENDTAB"].tap(); a.keys["ㄱ"].tap() }
        run("ㄱㅏ, TAB, ㄱㅏ") { a in a.keys["ㄱ"].tap(); a.keys["ㅏ"].tap(); a.buttons["SENDTAB"].tap(); a.keys["ㄱ"].tap(); a.keys["ㅏ"].tap() }
        run("ㄱㅏㄱㅏ only") { a in for k in ["ㄱ","ㅏ","ㄱ","ㅏ"] { a.keys[k].tap() } }
    }
}

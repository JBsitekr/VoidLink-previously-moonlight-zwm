import XCTest
final class UITests: XCTestCase {
    func run(_ name: String, _ body: (XCUIApplication) -> Void) {
        let app = XCUIApplication(); app.launchArguments = ["-uitest"]; app.launch()
        if !app.keys["ㄱ"].waitForExistence(timeout: 20) { for n in ["Next keyboard", "다음 키보드"] where app.buttons[n].exists { app.buttons[n].tap(); break } }
        guard app.keys["ㄱ"].waitForExistence(timeout: 40) else {
            print("SIMUI \(name): no Korean keyboard, keys=\(app.keys.allElementsBoundByIndex.prefix(14).map(\.label)) buttons=\(app.buttons.allElementsBoundByIndex.map(\.label)) \(app.staticTexts["out"].label)"); XCTFail(); return }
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

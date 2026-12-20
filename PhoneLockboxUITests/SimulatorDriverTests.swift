import XCTest

/// A scriptable simulator walkthrough driver for design QA.
///
/// It is skipped unless `LOCKBOX_DRIVER_DIR` is provided (pass it to
/// xcodebuild as `TEST_RUNNER_LOCKBOX_DRIVER_DIR=<dir>`). The directory must
/// contain `steps.txt`, one command per line:
///
///   launch[:<design fixture>] | terminate | wait:<seconds> | shot:<name> | dump:<name>
///   tap:<label> | tab:<label> | back | up | down | alert:<button label>
///
/// Screenshots and accessibility dumps are written back into the directory.
/// The driver never asserts product behavior; it only observes UI.
final class SimulatorDriverTests: XCTestCase {
    func testRunScriptedWalkthrough() throws {
        guard let dir = ProcessInfo.processInfo.environment["LOCKBOX_DRIVER_DIR"] else {
            throw XCTSkip("LOCKBOX_DRIVER_DIR not set")
        }
        let base = URL(fileURLWithPath: dir)
        let script = try String(contentsOf: base.appendingPathComponent("steps.txt"), encoding: .utf8)
        let app = XCUIApplication()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        var log: [String] = []

        for raw in script.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            let parts = line.split(separator: ":", maxSplits: 1).map(String.init)
            let command = parts[0]
            let argument = parts.count > 1 ? parts[1] : ""
            var ok = true
            switch command {
            case "launch":
                app.launchArguments = argument.isEmpty ? [] : ["-LockboxDesignFixture", argument]
                app.launch()
            case "terminate": app.terminate()
            case "wait": Thread.sleep(forTimeInterval: Double(argument) ?? 1)
            case "shot":
                let png = app.screenshot().pngRepresentation
                try png.write(to: base.appendingPathComponent("\(argument).png"))
            case "dump":
                try app.debugDescription.write(to: base.appendingPathComponent("\(argument).txt"), atomically: true, encoding: .utf8)
            case "tab":
                let button = app.tabBars.buttons[argument]
                ok = button.waitForExistence(timeout: 3)
                if ok { button.tap() }
            case "tap":
                let element = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", argument)).firstMatch
                ok = element.waitForExistence(timeout: 3)
                if ok {
                    var tries = 0
                    while !element.isHittable && tries < 6 { app.swipeUp(); tries += 1 }
                    element.tap()
                }
            case "back":
                let button = app.navigationBars.buttons.element(boundBy: 0)
                ok = button.waitForExistence(timeout: 3)
                if ok { button.tap() }
            case "up": app.swipeUp()
            case "down": app.swipeDown()
            case "alert":
                let button = springboard.buttons[argument]
                ok = button.waitForExistence(timeout: 5)
                if ok { button.tap() }
            default: ok = false
            }
            Thread.sleep(forTimeInterval: 0.6)
            log.append("\(ok ? "ok  " : "FAIL") \(line)")
        }
        try log.joined(separator: "\n").write(to: base.appendingPathComponent("log.txt"), atomically: true, encoding: .utf8)
    }
}

import XCTest
final class LaunchTests: XCTestCase { func testLaunch() { let a = XCUIApplication(); a.launch(); XCTAssertTrue(a.wait(for: .runningForeground, timeout: 20)) } }

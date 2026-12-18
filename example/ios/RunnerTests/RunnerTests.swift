import Flutter
import UIKit
import XCTest

@testable import yandex_login_sdk

// Unit tests for the method-call dispatch of the Swift plugin layer. The
// happy path of signIn needs a real Yandex OAuth client and user interaction,
// so it is covered manually via the example app; these tests pin down the
// branches that are reachable without it.
//
// Run with `xcodebuild test -workspace Runner.xcworkspace -scheme Runner
// -destination 'platform=iOS Simulator,name=<device>'` from `example/ios/`
// after a `flutter build ios --simulator --debug`.

class RunnerTests: XCTestCase {

  func testLegacyCacheClearsUnknownOwnerAndClientSwitchesOnly() throws {
    let suite = UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    var clears = 0
    func prepare(_ client: String) throws {
      try LegacyLoginCache.prepare(
        for: client, sdkVersion: "3.1.1", defaults: UserDefaults(suiteName: suite)!
      ) { clears += 1 }
    }

    try prepare("a")
    XCTAssertEqual(clears, 1)
    try prepare("a")
    XCTAssertEqual(clears, 1)
    try prepare("b")
    try prepare("b")
    try prepare("a")
    XCTAssertEqual(clears, 3)
  }

  func testLegacyCacheRetriesAfterFailedLogout() throws {
    let suite = UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    // LoginSDK 3.2.0 reports version 3.0.2.
    XCTAssertThrowsError(try LegacyLoginCache.prepare(
      for: "a", sdkVersion: "3.0.2", defaults: defaults
    ) { throw URLError(.unknown) })
    var retried = false
    try LegacyLoginCache.prepare(for: "a", sdkVersion: "3.0.2", defaults: defaults) {
      retried = true
    }
    XCTAssertTrue(retried)
  }

  func testPerClientSDKKeepsItsOwnCache() throws {
    for version in ["3.3.0", "3.10.0"] {
      for client in ["a", "b"] {
        try LegacyLoginCache.prepare(for: client, sdkVersion: version) {
          XCTFail("SDK \(version) already isolates client caches")
        }
      }
    }
  }

  private func call(
    _ plugin: YandexLoginSdkPlugin,
    _ method: String,
    _ arguments: Any? = nil
  ) -> Any? {
    let done = expectation(description: "result block must be called")
    var received: Any?
    plugin.handle(FlutterMethodCall(methodName: method, arguments: arguments)) { result in
      received = result
      done.fulfill()
    }
    waitForExpectations(timeout: 1)
    return received
  }

  private func errorCode(_ result: Any?) -> String? {
    (result as? FlutterError)?.code
  }

  func testUnknownMethodReportsNotImplemented() {
    let result = call(YandexLoginSdkPlugin(), "getPlatformVersion")

    XCTAssertTrue(result as AnyObject === FlutterMethodNotImplemented)
  }

  func testSignOutResolvesWithNil() {
    let result = call(YandexLoginSdkPlugin(), "signOut")

    XCTAssertNil(result)
  }

  func testSignInWithoutArgumentsIsBadArgs() {
    XCTAssertEqual(errorCode(call(YandexLoginSdkPlugin(), "signIn")), "BAD_ARGS")
  }

  func testSignInWithoutClientIdIsBadArgs() {
    let result = call(YandexLoginSdkPlugin(), "signIn", ["strategy": "auto"])

    XCTAssertEqual(errorCode(result), "BAD_ARGS")
  }

  func testSignInWithEmptyClientIdIsBadArgs() {
    let result = call(YandexLoginSdkPlugin(), "signIn", ["clientId": ""])

    XCTAssertEqual(errorCode(result), "BAD_ARGS")
  }

  // Goes through the real YandexLoginSDK: activation fails because the host
  // Info.plist has no `yx<clientId>` URL scheme for this id.
  func testSignInWithUnregisteredClientIdFailsAndDoesNotStayBusy() {
    let plugin = YandexLoginSdkPlugin()
    let args = ["clientId": "unregistered_test_client"]

    XCTAssertEqual(errorCode(call(plugin, "signIn", args)), "SDK_ERROR")
    XCTAssertEqual(errorCode(call(plugin, "signIn", args)), "SDK_ERROR")
  }
}

import XCTest
import RecipeCore
@testable import RecipeManagerMobile

@MainActor private final class FakeIdentityTransport: MobileIdentityTransport {
    var hasOpenSession = false
    var calls: [String] = []
    var openCallback: ((Error?) -> Void)?
    var readCallback: ((Data, Data, Error?) -> Void)?
    var closeCallback: ((Error?) -> Void)?
    func open(_ completion: @escaping (Error?) -> Void) { calls.append("open"); openCallback = completion }
    func getDeviceInfo(_ completion: @escaping (Data, Data, Error?) -> Void) { calls.append("GetDeviceInfo"); readCallback = completion }
    func close(_ completion: @escaping (Error?) -> Void) { calls.append("close"); closeCallback = completion }
}

final class MobileCameraIdentityTests: XCTestCase {
    @MainActor func testAlreadyOpenSessionRefused() {
        let transport = FakeIdentityTransport(); transport.hasOpenSession = true
        var failed = false
        let operation = MobileCameraIdentity(transport: transport) { result in if case .failure = result { failed = true } }
        operation.start()
        XCTAssertTrue(failed); XCTAssertTrue(transport.calls.isEmpty)
    }

    @MainActor func testCancelWhileOpeningClosesWithoutRead() async {
        let transport = FakeIdentityTransport()
        let completion = expectation(description: "cancelled and closed")
        let operation = MobileCameraIdentity(transport: transport) { result in
            if case .success = result { XCTFail("Cancelled request succeeded") }
            completion.fulfill()
        }
        operation.start(); operation.cancel()
        XCTAssertEqual(transport.calls, ["open"])
        transport.openCallback?(nil)
        for _ in 0..<25 { if transport.closeCallback != nil { break }; try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(transport.calls, ["open", "close"])
        transport.closeCallback?(nil)
        await fulfillment(of: [completion], timeout: 2)
    }

    @MainActor func testInvalidIdentityClosesAndFails() async {
        let transport = FakeIdentityTransport()
        let completion = expectation(description: "malformed response and closed")
        let operation = MobileCameraIdentity(transport: transport) { result in
            if case .success = result { XCTFail("Malformed PTP response succeeded") }
            completion.fulfill()
        }
        operation.start(); transport.openCallback?(nil)
        for _ in 0..<25 { if transport.readCallback != nil { break }; try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(transport.calls, ["open", "GetDeviceInfo"])
        transport.readCallback?(Data(), Data(), nil)
        for _ in 0..<25 { if transport.closeCallback != nil { break }; try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(transport.calls, ["open", "GetDeviceInfo", "close"])
        transport.closeCallback?(nil)
        await fulfillment(of: [completion], timeout: 2)
    }
    @MainActor func testDismissAndReopenKeepsPendingOperationExclusive() async {
        // Same app-owned coordinator is injected into each sheet instance.
        let coordinator = MobileUSBDiscovery()
        let first = FakeIdentityTransport()
        let second = FakeIdentityTransport()
        coordinator.beginIdentity(transport: first)
        XCTAssertEqual(first.calls, ["open"])
        coordinator.stop() // Dismiss while opening; closure must still be handled.
        XCTAssertTrue(coordinator.scanning)
        coordinator.beginIdentity(transport: second) // Reopened sheet cannot start.
        XCTAssertTrue(second.calls.isEmpty)
        first.openCallback?(nil) // Eventual success must close, not read.
        for _ in 0..<25 { if first.closeCallback != nil { break }; try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(first.calls, ["open", "close"])
        coordinator.beginIdentity(transport: second)
        XCTAssertTrue(second.calls.isEmpty)
        first.closeCallback?(nil)
        for _ in 0..<25 { if !coordinator.scanning { break }; try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(coordinator.scanning)
        XCTAssertTrue(coordinator.status.contains("cancelled"))
    }
}

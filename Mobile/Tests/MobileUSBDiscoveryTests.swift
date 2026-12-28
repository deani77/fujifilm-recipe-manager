import XCTest
@preconcurrency import ImageCaptureCore
@testable import RecipeManagerMobile

final class MobileUSBDiscoveryTests: XCTestCase {
    func testStrictCameraFilter() {
        let usb = ICDeviceTransport.transportTypeUSB.rawValue
        XCTAssertTrue(MobileUSBDeviceSummary.accepts(isCamera: true, vendor: 0x04CB, transport: usb))
        XCTAssertFalse(MobileUSBDeviceSummary.accepts(isCamera: false, vendor: 0x04CB, transport: usb))
        XCTAssertFalse(MobileUSBDeviceSummary.accepts(isCamera: true, vendor: 0x05AC, transport: usb))
        XCTAssertFalse(MobileUSBDeviceSummary.accepts(isCamera: true, vendor: 0x04CB, transport: "Network"))
        XCTAssertFalse(MobileUSBDeviceSummary.accepts(isCamera: true, vendor: 0x04CB, transport: nil))
    }
    @MainActor func testInitialAndStoppedStatesDoNotStartDiscovery() {
        let probe = MobileUSBDiscovery()
        XCTAssertFalse(probe.scanning)
        XCTAssertTrue(probe.devices.isEmpty)
        probe.stop()
        XCTAssertFalse(probe.scanning)
        XCTAssertTrue(probe.devices.isEmpty)
        XCTAssertTrue(probe.status.contains("No camera commands"))
    }
}

@MainActor
private final class FakeUSBBrowserDriver: MobileUSBBrowserDriver {
    let native: ICDeviceBrowser? = nil
    var devices: [ICDevice] { [] }
    var isBrowsing = false
    var authorizations = 0, starts = 0, stops = 0
    var pendingAuthorization: ((Bool) -> Void)?
    var autoAuthorize = true
    func authorize(_ completion: @escaping (Bool) -> Void) {
        authorizations += 1
        if autoAuthorize { completion(true) } else { pendingAuthorization = completion }
    }
    func start() { starts += 1; isBrowsing = true }
    func stop() { stops += 1; isBrowsing = false }
}

extension MobileUSBDiscoveryTests {
    @MainActor private func settle(_ probe: MobileUSBDiscovery) async {
        for _ in 0..<100 where probe.scanning { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertFalse(probe.scanning)
    }

    @MainActor func testScanIdentityAndBackupReuseOneBrowserWithoutCamera() async {
        var created: [FakeUSBBrowserDriver] = []
        let probe = MobileUSBDiscovery(makeBrowser: { _ in
            let driver = FakeUSBBrowserDriver(); created.append(driver); return driver
        }, discoveryDelay: .milliseconds(10), reuseDelay: .milliseconds(5))
        probe.start()
        await settle(probe)
        XCTAssertEqual(created.count, 1)
        XCTAssertEqual(created.first?.starts, 1)
        XCTAssertEqual(created.first?.stops, 0)
        probe.startIdentity()
        await settle(probe)
        XCTAssertTrue(probe.status.contains("Nothing sent"))
        XCTAssertEqual(created.count, 1)
        XCTAssertEqual(created.first?.authorizations, 1)
        probe.startBackup()
        await settle(probe)
        XCTAssertTrue(probe.status.contains("Nothing sent"))
        XCTAssertNil(probe.backupDocument)
        XCTAssertEqual(created.count, 1)
        XCTAssertEqual(created.first?.stops, 0)
        probe.stop()
        XCTAssertEqual(created.first?.stops, 1)
        probe.start()
        await settle(probe)
        XCTAssertEqual(created.count, 2)
        XCTAssertEqual(created.last?.starts, 1)
        probe.stop()
    }

    @MainActor func testDismissWhileAuthorizingRejectsLateCallback() async {
        let first = FakeUSBBrowserDriver(); first.autoAuthorize = false
        let second = FakeUSBBrowserDriver()
        var next = 0
        let probe = MobileUSBDiscovery(makeBrowser: { _ in
            next += 1; return next == 1 ? first : second
        }, discoveryDelay: .milliseconds(10))
        probe.start()
        XCTAssertTrue(probe.scanning)
        probe.stop()
        XCTAssertEqual(first.stops, 1)
        probe.start()
        first.pendingAuthorization?(true)
        await settle(probe)
        XCTAssertEqual(first.starts, 0)
        XCTAssertEqual(second.starts, 1)
        XCTAssertEqual(second.stops, 0)
        probe.stop()
    }

    @MainActor func testCloseWhileScanPendingRejectsOldTimer() async {
        let driver = FakeUSBBrowserDriver()
        let probe = MobileUSBDiscovery(makeBrowser: { _ in driver }, discoveryDelay: .milliseconds(30))
        probe.start()
        probe.stop()
        try? await Task.sleep(for: .milliseconds(60))
        XCTAssertFalse(probe.scanning)
        XCTAssertEqual(driver.stops, 1)
        XCTAssertTrue(probe.status.contains("Scan stopped"))
        XCTAssertNil(probe.identity)
    }
}

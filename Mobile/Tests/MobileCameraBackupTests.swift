import XCTest
import RecipeCore
@testable import RecipeManagerMobile

@MainActor private final class FakeBackupTransport: MobileBackupTransport {
    var hasOpenSession = false
    var selector: UInt16 = 3
    var selected = [UInt16]()
    var commands = [BankImportCommand]()
    var firmware = "1.30"
    var opened = 0, closed = 0
    var hook: ((BankImportCommand) -> Void)?
    var holdCommand: BankImportCommand?
    var heldReply: ((Data, Data, Error?) -> Void)?
    var heldResponse: Data?
    private func u16(_ n: UInt16) -> [UInt8] { [UInt8(n & 255), UInt8(n >> 8)] }
    private func u32(_ n: UInt32) -> [UInt8] { u16(UInt16(n & 65535)) + u16(UInt16(n >> 16)) }
    private func string(_ s: String) -> [UInt8] { [UInt8(s.utf16.count+1)] + s.utf16.flatMap(u16) + [0,0] }
    func open(_ completion: @escaping (Error?) -> Void) { opened += 1; completion(nil) }
    func close(_ completion: @escaping (Error?) -> Void) { closed += 1; completion(nil) }
    func send(_ command: BankImportCommand, transaction: UInt32, completion: @escaping (Data, Data, Error?) -> Void) throws {
        commands.append(command)
        let encoded = try command.encoded(transaction: transaction)
        let response = Data(u32(12) + u16(3) + u16(0x2001) + u32(transaction))
        if holdCommand == command { heldReply = completion; heldResponse = response; hook?(command); return }
        let payload: Data
        switch command {
        case .identity:
            XCTAssertNil(encoded.outData)
            payload = Data(u16(100) + u32(14) + u16(100) + string("Synthetic vendor") + u16(0) + Array(repeating: UInt8(0), count: 20) + string("FUJIFILM") + string("X-M5") + string(firmware) + string("SYNTHETIC-SERIAL"))
        case .select(let slot):
            XCTAssertEqual(encoded.command[12...13], Data([0x8C,0xD1]))
            XCTAssertEqual(encoded.outData, Data(u16(slot)))
            selector = slot; selected.append(slot); payload = Data()
        case .read(.selector): XCTAssertNil(encoded.outData); payload = Data(u16(selector))
        case .read(.name): XCTAssertNil(encoded.outData); payload = Data(string("Slot \(selector)"))
        case .read: XCTAssertNil(encoded.outData); payload = Data(u16(1))
        }
        hook?(command); completion(payload,response,nil)
    }
}

final class MobileCameraBackupTests: XCTestCase {
    @MainActor func testFourSlotsReturnOnlyAfterRestoreAndClose() async {
        let transport = FakeBackupTransport()
        let done = expectation(description: "complete backup")
        let backup = MobileCameraBackup(transport: transport) { result in
            do {
                let document = try result.get()
                XCTAssertEqual(document.recipes.map(\.name), ["Slot 1","Slot 2","Slot 3","Slot 4"])
                XCTAssertEqual(transport.selected, [1,2,3,4,3]); XCTAssertEqual(transport.closed,1)
            } catch { XCTFail(error.localizedDescription) }
            done.fulfill()
        }
        backup.start()
        await fulfillment(of: [done], timeout: 8)
        XCTAssertEqual(transport.opened,1)
    }

    @MainActor func testCancelMidReadRestoresAndRefusesPartialResult() async {
        let transport = FakeBackupTransport(); var operation: MobileCameraBackup?
        let done = expectation(description: "cancelled with restoration")
        operation = MobileCameraBackup(transport: transport) { result in
            if case .success = result { XCTFail("Partial backup emitted") }
            XCTAssertEqual(transport.selected,[1,3]); XCTAssertEqual(transport.selector,3); XCTAssertEqual(transport.closed,1)
            done.fulfill()
        }
        transport.hook = { if $0 == .read(.name) { operation?.cancel() } }
        operation?.start()
        await fulfillment(of: [done], timeout: 8)
        transport.hook = nil
    }

    @MainActor func testDisconnectWithPendingPropertyDoesNotSendRestoreOrPartialBackup() async {
        let transport = FakeBackupTransport(); var operation: MobileCameraBackup?
        transport.holdCommand = .read(.name)
        let done = expectation(description: "disconnect invalidated transport")
        operation = MobileCameraBackup(transport: transport) { result in
            if case .failure(let error) = result { XCTAssertTrue(error.localizedDescription.contains("UNCONFIRMED")) }
            else { XCTFail("No backup should be emitted") }
            XCTAssertEqual(transport.selected,[1]); XCTAssertEqual(transport.closed,1)
            done.fulfill()
        }
        transport.hook = { if $0 == .read(.name) { operation?.disconnected() } }
        operation?.start()
        await fulfillment(of: [done], timeout: 8)
        // A late callback must not resume another request or send another command.
        let count = transport.commands.count
        if let response = transport.heldResponse { transport.heldReply?(Data([0]), response, nil) }
        try? await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(transport.commands.count,count)
        transport.hook = nil; transport.heldReply = nil
    }

    @MainActor func testUnknownFirmwareNeverChangesSelector() async {
        let transport = FakeBackupTransport(); transport.firmware = "9.99"
        let done = expectation(description: "unknown firmware rejected")
        let operation = MobileCameraBackup(transport: transport) { result in
            if case .success = result { XCTFail("Unexpected backup") }
            XCTAssertEqual(transport.commands,[.identity]); XCTAssertTrue(transport.selected.isEmpty); XCTAssertEqual(transport.closed,1)
            done.fulfill()
        }
        operation.start()
        await fulfillment(of: [done], timeout: 5)
    }
    @MainActor func testSaveRequiresExplicitActionAndNeverChangesLibrary() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = MobileLibrary(url: root.appendingPathComponent("library.json"))
        let original = library.document
        let coordinator = MobileUSBDiscovery()
        let transport = FakeBackupTransport()
        coordinator.beginBackup(transport: transport)
        for _ in 0..<300 { if !coordinator.scanning { break }; try? await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(coordinator.backupDocument?.recipes.count, 4)
        XCTAssertTrue(coordinator.hasUnsavedBackup)
        XCTAssertTrue(try library.backups.entries().isEmpty)
        coordinator.saveBackup(to: library.backups)
        XCTAssertTrue(coordinator.backupSaved)
        let entries = try library.backups.entries()
        XCTAssertEqual(entries.count,1)
        XCTAssertEqual(entries.first?.kind,.download)
        XCTAssertEqual(try RecipeBackupStore.read(XCTUnwrap(entries.first?.url)).recipes.map(\.name), ["Slot 1","Slot 2","Slot 3","Slot 4"])
        XCTAssertEqual(library.document, original)
        coordinator.saveBackup(to: library.backups)
        XCTAssertEqual(try library.backups.entries().count,1)
    }
}

#if os(Windows)
import Foundation
import WinStorage

public enum WindowsStorage {
    static func path(_ url: URL) -> [UInt16] {
        var p = url.path.replacingOccurrences(of: "/", with: "\\")
        if p.hasPrefix("\\"), p.dropFirst().dropFirst().first == ":" { p.removeFirst() }
        return Array(p.utf16) + [0]
    }
    static func withLock<T>(_ url: URL, _ operation: () throws -> T) throws -> T {
        var handle: UnsafeMutableRawPointer?
        let code = path(url).withUnsafeBufferPointer { fr_lock($0.baseAddress, &handle) }
        if code == 32 || code == 33 { throw LibraryError.conflict }
        guard code == 0, let handle else { throw LibraryError.invalid("Windows library lock failed (\(code))") }
        defer { fr_unlock(handle) }
        return try operation()
    }
    static func savePrivate(_ data: Data, to url: URL) throws {
        let code = path(url).withUnsafeBufferPointer { p in
            data.withUnsafeBytes { b in
                fr_backup(p.baseAddress, b.bindMemory(to: UInt8.self).baseAddress, b.count)
            }
        }
        guard code == 0 else { throw LibraryError.invalid("Windows backup failed (\(code))") }
    }
    static func checkRegularOrMissing(_ url: URL) throws {
        let code = path(url).withUnsafeBufferPointer { fr_check_regular($0.baseAddress) }
        guard code == 0 else { throw LibraryError.invalid("Unsafe Windows file (\(code))") }
    }
    public static func isPrivateDirectory(_ url: URL) -> Bool {
        path(url).withUnsafeBufferPointer { fr_verify_private_directory($0.baseAddress) == 0 }
    }
    static func isPrivate(_ url: URL) -> Bool {
        path(url).withUnsafeBufferPointer { fr_verify_private($0.baseAddress) == 0 }
    }
}
#endif

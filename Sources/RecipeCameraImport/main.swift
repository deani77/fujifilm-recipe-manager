import Foundation
import Darwin
import RecipeCameraTransport
import RecipeCore

umask(0o077) // Camera exports and their new directories are private to this user.
let arguments = CommandLine.arguments
if arguments.count != 4 || arguments[1] != "--backup-confirmed" || arguments[2] != "--output" {
    print("Usage: RecipeCameraImport --backup-confirmed --output /absolute/path/Recipes.json")
    print("Requires an untouched official backup and X-M5 firmware 1.30 in USB RAW CONV./BACKUP RESTORE mode.")
    exit(2)
}
guard arguments[3].hasPrefix("/"), !FileManager.default.fileExists(atPath: arguments[3]) else {
    print("Choose a new absolute output path. Existing files will not be overwritten."); exit(2)
}
DispatchQueue.main.async {
    let output = URL(fileURLWithPath: arguments[3])
    let driver = CameraDownload { result in
        do {
            let document = try result.get()
            try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
            try document.encoded().write(to: output, options: .withoutOverwriting)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: output.path)
            print("Saved \(document.recipes.count) recipes: \(output.path)")
            exit(0)
        } catch {
            print(error.localizedDescription)
            exit(1)
        }
    }
    driver.start()
}
RunLoop.main.run()

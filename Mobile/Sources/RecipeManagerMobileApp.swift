import SwiftUI

@main
struct RecipeManagerMobileApp: App {
    @StateObject private var library = MobileLibrary()
    @StateObject private var usbProbe = MobileUSBDiscovery()

    var body: some Scene {
        WindowGroup {
            MobileLibraryView(library: library, usbProbe: usbProbe)
                .tint(MobileTheme.control)
        }
    }
}

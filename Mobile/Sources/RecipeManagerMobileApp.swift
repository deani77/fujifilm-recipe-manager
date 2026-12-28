import SwiftUI

@main
struct RecipeManagerMobileApp: App {
    @StateObject private var library = MobileLibrary()

    var body: some Scene {
        WindowGroup {
            MobileLibraryView(library: library)
                .tint(Color(red: 0.02, green: 0.37, blue: 0.35))
        }
    }
}

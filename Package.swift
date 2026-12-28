// swift-tools-version: 5.9
import PackageDescription

var products: [Product] = [
    .library(name: "RecipeCore", targets: ["RecipeCore"])
]
var coreDependencies: [Target.Dependency] = []
#if os(Windows)
coreDependencies.append("WinStorage")
#endif
var targets: [Target] = [
    .target(name: "RecipeCore", dependencies: coreDependencies),
    .testTarget(name: "RecipeCoreTests", dependencies: ["RecipeCore"], resources: [.copy("Fixtures")])
]

#if os(Windows)
targets.append(.target(name: "WinStorage", linkerSettings: [.linkedLibrary("Advapi32")]))
products.append(.executable(name: "RecipeWindowsBridge", targets: ["RecipeWindowsBridge"]))
targets.append(.executableTarget(name: "RecipeWindowsBridge", dependencies: ["RecipeCore"]))
#endif

#if os(macOS)
products += [
    .executable(name: "RecipeManager", targets: ["RecipeManagerApp"]),
    .executable(name: "RecipeCameraImport", targets: ["RecipeCameraImport"])
]
targets += [
    .target(name: "RecipeCameraTransport", dependencies: ["RecipeCore"]),
    .executableTarget(name: "RecipeManagerApp", dependencies: ["RecipeCore", "RecipeCameraTransport"]),
    .executableTarget(name: "RecipeCameraImport", dependencies: ["RecipeCore", "RecipeCameraTransport"])
]
#endif

let package = Package(
    name: "FujifilmRecipeManager",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: products,
    targets: targets
)

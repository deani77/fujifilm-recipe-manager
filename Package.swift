// swift-tools-version: 5.9
import PackageDescription

var products: [Product] = [
    .library(name: "RecipeCore", targets: ["RecipeCore"])
]
var targets: [Target] = [
    .target(name: "RecipeCore"),
    .testTarget(name: "RecipeCoreTests", dependencies: ["RecipeCore"], resources: [.copy("Fixtures")])
]

#if os(macOS)
products += [
    .executable(name: "RecipeManager", targets: ["RecipeManagerApp"]),
    .executable(name: "RecipeCameraImport", targets: ["RecipeCameraImport"])
]
targets += [
    .executableTarget(name: "RecipeManagerApp", dependencies: ["RecipeCore"]),
    .executableTarget(name: "RecipeCameraImport", dependencies: ["RecipeCore"])
]
#endif

let package = Package(
    name: "FujifilmRecipeManager",
    platforms: [.macOS(.v14)],
    products: products,
    targets: targets
)

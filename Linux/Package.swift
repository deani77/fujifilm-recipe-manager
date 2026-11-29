// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "RecipeManagerLinux",
    dependencies: [.package(name: "FujifilmRecipeManager", path: "..")],
    targets: [
        .systemLibrary(name: "CGTK", pkgConfig: "gtk4", providers: [.apt(["libgtk-4-dev"])]),
        .executableTarget(name: "RecipeManagerLinux", dependencies: [
            "CGTK",
            .product(name: "RecipeCore", package: "FujifilmRecipeManager")
        ])
    ]
)

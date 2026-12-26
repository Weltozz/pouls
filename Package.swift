// swift-tools-version: 6.0
import PackageDescription

// Aucune dépendance : seulement les frameworks du système.
let package = Package(
    name: "Pouls",
    platforms: [.macOS(.v14)],
    targets: [
        // Logique pure et lecture du système (Mach, IOKit). Ne dépend pas d'AppKit.
        .target(name: "PoulsCore"),
        // Vues, menus et contrôleur (AppKit).
        .target(name: "PoulsUI", dependencies: ["PoulsCore"]),
        // Point d'entrée : lit les options de lancement et démarre l'application.
        .executableTarget(name: "Pouls", dependencies: ["PoulsUI"]),
        .testTarget(name: "PoulsCoreTests", dependencies: ["PoulsCore"]),
        .testTarget(name: "PoulsUITests", dependencies: ["PoulsUI", "PoulsCore"]),
    ]
)

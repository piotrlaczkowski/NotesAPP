// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "NotesApp",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [.library(name: "NotesApp", targets: ["NotesApp"])],
    targets: [
        .target(name: "NotesApp", path: "NotesApp",
                exclude: ["App", "Views", "Assets.xcassets", "Info.plist", "Mac-Info.plist", "Models/Release.swift",
                          "Services/ContentExtractor", "Services/LLMEngine", "Services/ReleaseService", "Services/SearchService",
                          "Services/StorageService/CategoryManager.swift", "Services/StorageService/CoreDataManager.swift",
                          "Services/StorageService/NotesDataModel.xcdatamodeld", "Utilities/NetworkMonitor.swift",
                          "Utilities/Extensions", "Utilities/HapticFeedback.swift", "Utilities/LogSuppression.swift"],
                sources: ["Models/Note.swift", "Services/Knowledge", "Services/GitHubService", "Services/SourceAnalysis",
                          "Services/StorageService/NoteRepository.swift", "Utilities/KeychainHelper.swift"]),
        .testTarget(name: "LibraryTests", dependencies: ["NotesApp"], path: "LibraryTests")
    ]
)

import Foundation

// Pending work lives in the same atomic record as the source it describes.
actor CommitQueue {
    static let shared = CommitQueue()
    var count: Int { get async { await NoteRepository.shared.pendingCount() } }
}

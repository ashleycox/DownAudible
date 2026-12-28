import Foundation

struct AutomationPreferences: Codable, Sendable {
    var purchases = false
    var plus = false
    var convert = false
    var start = 0
    var end = 0
    var reserve = 2
    var age = 30
    var partials = true
    private var includeStaged: Bool?
    private var includeOriginalTags: Bool?
    var staged: Bool {
        get { includeStaged == true }
        set { includeStaged = newValue }
    }
    var originalTags: Bool {
        get { includeOriginalTags == true }
        set { includeOriginalTags = newValue }
    }
    var duplicates = false
    var spoken = 0

    var enabled: Bool { purchases || convert }

    func permits(_ work: TransferWork, in batch: TransferBatch) -> Bool {
        guard batch.automated == true, case .library(let book, _) = work else { return true }
        if batch.requirements?[book.id]?.newTitle == false { return convert }
        return purchases && (plus || book.isAudiblePlus != true)
    }

    func pauseReason(at root: URL, hour: Int = Calendar.current.component(.hour, from: .now)) -> String? {
        if !enabled { return tr("Automatic jobs paused in Settings.") }
        if start != end, !(start < end ? (start..<end).contains(hour) : hour >= start || hour < end) {
            return tr("Waiting for scheduled hours.")
        }
        let volume = FileManager.default.fileExists(atPath: root.path) ? root : root.deletingLastPathComponent()
        guard let free = try? volume.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity else {
            return tr("Waiting for library drive.")
        }
        return free < reserve * 1_000_000_000 ? tr("Waiting for {0} GB of free space.", reserve) : nil
    }
}

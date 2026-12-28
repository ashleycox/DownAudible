import Foundation

struct LibraryTitlePreferences: Codable {
    enum Rule: String, Codable {
        case hidden, ignored

        var undoLabel: String { self == .hidden ? tr("Unhide") : tr("Include") }

        func enableLabel(for count: Int, multipleSelection: Bool = false) -> String {
            if count == 1 && !multipleSelection { return self == .hidden ? tr("Hide Book") : tr("Ignore Downloads") }
            if count == 1 { return self == .hidden ? tr("Hide 1 Book") : tr("Ignore 1 Book") }
            return self == .hidden ? tr("Hide {0} Books", count.formatted()) : tr("Ignore {0} Books", count.formatted())
        }

        func undoLabel(for count: Int) -> String {
            if count == 1 { return undoLabel }
            return self == .hidden ? tr("Unhide {0} Books", count.formatted()) : tr("Include {0} Books", count.formatted())
        }
    }

    struct Title: Codable, Identifiable, Hashable {
        let id: AudibleBook.ID
        let name: String
        let authors: [String]

        init(_ book: AudibleBook) {
            id = book.id
            name = book.title
            authors = book.authors
        }
    }

    private struct Account: Codable {
        var hidden: [AudibleBook.ID: Title] = [:]
        var ignored: [AudibleBook.ID: Title] = [:]
        var pending: [AudibleBook.ID: Title] = [:]

        subscript(rule: Rule) -> [AudibleBook.ID: Title] {
            get { rule == .hidden ? hidden : ignored }
            set {
                switch rule {
                case .hidden: hidden = newValue
                case .ignored: ignored = newValue
                }
            }
        }
    }

    private var accounts: [UUID: Account] = [:]
    private var suppressedConfirmations: Set<Rule> = []

    var hasSuppressedConfirmations: Bool { !suppressedConfirmations.isEmpty }

    func requiresConfirmation(for rule: Rule) -> Bool {
        !suppressedConfirmations.contains(rule)
    }

    mutating func suppressConfirmation(for rule: Rule) {
        suppressedConfirmations.insert(rule)
    }

    mutating func resetConfirmations() {
        suppressedConfirmations.removeAll()
    }

    func contains(_ id: AudibleBook.ID, rule: Rule, account: UUID) -> Bool {
        accounts[account]?[rule][id] != nil
    }

    mutating func set(_ rule: Rule, for titles: [Title], account: UUID, enabled: Bool) {
        var entries = accounts[account] ?? Account()
        for title in titles {
            entries[rule][title.id] = enabled ? title : nil
        }
        accounts[account] = entries
    }

    func pendingTitles(for account: UUID) -> [Title] {
        guard let entries = accounts[account] else { return [] }
        return Self.sorted(entries.pending.values)
    }

    func pendingIDs(for account: UUID) -> Dictionary<AudibleBook.ID, Title>.Keys {
        (accounts[account]?.pending ?? [:]).keys
    }

    mutating func markNew(_ books: [AudibleBook], account: UUID) {
        guard !books.isEmpty else { return }
        for book in books {
            accounts[account, default: Account()].pending[book.id] = Title(book)
        }
    }

    mutating func clearPending(_ ids: Set<AudibleBook.ID>, account: UUID) {
        for id in ids {
            accounts[account]?.pending[id] = nil
        }
    }

    mutating func removeAccount(_ account: UUID) {
        accounts[account] = nil
    }

    private static func sorted(_ titles: some Sequence<Title>) -> [Title] {
        titles.sorted {
            let comparison = $0.name.localizedStandardCompare($1.name)
            return comparison == .orderedSame ? $0.id < $1.id : comparison == .orderedAscending
        }
    }
}

struct PendingLibraryDownload: Identifiable {
    enum Status: String {
        case ready = "Ready to download"
        case ignored = "Downloads ignored"
        case saved = "Already saved or matched"
        case unavailable = "Unavailable from Audible"
        case outsideLibrary = "Outside the loaded library"
    }

    let title: LibraryTitlePreferences.Title
    let status: Status
    var id: AudibleBook.ID { title.id }
    var name: String { title.name }
    var authors: String { title.authors.formatted(.list(type: .and)) }
    var statusLabel: String { tr(status.rawValue) }
}

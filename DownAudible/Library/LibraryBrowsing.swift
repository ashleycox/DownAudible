import Foundation

struct LibrarySort: Codable, Hashable, Sendable {
    var field: LibrarySortField
    var direction: LibrarySortDirection

    private enum CodingKeys: CodingKey { case field, direction }

    init(field: LibrarySortField = .title, direction: LibrarySortDirection = .ascending) {
        self.field = field
        self.direction = direction
    }

    init(from decoder: Decoder) throws {
        let values = try? decoder.container(keyedBy: CodingKeys.self)
        self.init(
            field: (try? values?.decode(LibrarySortField.self, forKey: .field)) ?? .title,
            direction: (try? values?.decode(LibrarySortDirection.self, forKey: .direction)) ?? .ascending
        )
    }
}

enum LibrarySortField: String, Codable, Sendable, CaseIterable, Identifiable {
    case title, author, narrator, series, purchaseDate, releaseYear, duration, downloadStatus

    var id: Self { self }

    var displayName: String {
        switch self {
        case .title: tr("Title")
        case .author: tr("Author")
        case .narrator: tr("Narrator")
        case .series: tr("Series")
        case .purchaseDate: tr("Purchase Date")
        case .releaseYear: tr("Release Year")
        case .duration: tr("Length")
        case .downloadStatus: tr("Download Status")
        }
    }

    func orderName(_ direction: LibrarySortDirection) -> String {
        let ascending = direction == .ascending
        switch self {
        case .purchaseDate, .releaseYear: return ascending ? tr("Oldest First") : tr("Newest First")
        case .duration: return ascending ? tr("Shortest First") : tr("Longest First")
        default: return ascending ? "A–Z" : "Z–A"
        }
    }

    var column: (KeyPath<LibraryRow, String> & Sendable)? {
        switch self {
        case .title: \LibraryRow.title
        case .author: \LibraryRow.authors
        case .narrator: \LibraryRow.narrators
        case .downloadStatus: \LibraryRow.statusLabel
        default: nil
        }
    }

    func sorted(_ rows: [LibraryRow], direction: LibrarySortDirection) -> [LibraryRow] {
        switch self {
        case .title:
            ordered(rows, direction: direction, key: { $0.title }, compare: textOrder)
        case .author:
            ordered(rows, direction: direction, key: { $0.book.authors.first }, compare: textOrder)
        case .narrator:
            ordered(rows, direction: direction, key: { $0.book.narrators.first }, compare: textOrder)
        case .series:
            ordered(rows, direction: direction, key: { $0.book.series }, compare: textOrder)
        case .purchaseDate:
            ordered(rows, direction: direction, key: { Self.purchaseDate($0.book.purchaseDate) }, compare: naturalOrder)
        case .releaseYear:
            ordered(rows, direction: direction, key: { Self.releaseYear($0.book.releaseDate) }, compare: naturalOrder)
        case .duration:
            ordered(rows, direction: direction, key: { $0.book.durationSeconds }, compare: naturalOrder)
        case .downloadStatus:
            ordered(rows, direction: direction, key: { $0.statusLabel }, compare: textOrder)
        }
    }

    private func ordered<Key>(
        _ rows: [LibraryRow], direction: LibrarySortDirection,
        key: (LibraryRow) -> Key?, compare: (Key, Key) -> ComparisonResult
    ) -> [LibraryRow] {
        let first: ComparisonResult = direction == .ascending ? .orderedAscending : .orderedDescending
        return rows.map { (row: $0, key: key($0)) }.sorted { left, right in
            switch (left.key, right.key) {
            case let (left?, right?):
                let order = compare(left, right)
                if order != .orderedSame { return order == first }
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): break
            }
            let byTitle = textOrder(left.row.title, right.row.title)
            if byTitle != .orderedSame { return byTitle == .orderedAscending }
            return left.row.id < right.row.id
        }.map(\.row)
    }

    private func textOrder(_ left: String, _ right: String) -> ComparisonResult {
        left.localizedStandardCompare(right)
    }

    private func naturalOrder<Value: Comparable>(_ left: Value, _ right: Value) -> ComparisonResult {
        if left < right { return .orderedAscending }
        return left == right ? .orderedSame : .orderedDescending
    }

    private static func purchaseDate(_ value: String?) -> Date? {
        guard let value else { return nil }
        if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value) { return date }
        if let date = try? Date.ISO8601FormatStyle().parse(value) { return date }
        guard value.count == 10 else { return nil }
        return try? Date.ISO8601FormatStyle().year().month().day().dateSeparator(.dash).parse(value)
    }

    fileprivate static func releaseYear(_ value: String?) -> Int? {
        guard let value else { return nil }
        let yearText = value.prefix(4)
        guard yearText.count == 4, yearText.utf8.allSatisfy({ (48...57).contains($0) }),
              value.dropFirst(4).first.map({ $0 == "-" }) ?? true,
              let year = Int(yearText), year > 0 else { return nil }
        return year
    }
}

enum LibrarySortDirection: String, Codable, Sendable, CaseIterable, Identifiable {
    case ascending, descending

    var id: Self { self }
    var tableOrder: SortOrder { self == .ascending ? .forward : .reverse }
}

struct LibraryFilters: Equatable, Codable, Sendable {
    static let suggestionsPreferenceKey = "ShowsLibraryFilterSuggestions"

    enum Field: String, CaseIterable, Identifiable, Codable, Sendable {
        case title, author, series, narrator, genre, language, releaseYear

        var id: Self { self }

        var displayName: String {
            switch self {
            case .title: tr("Title")
            case .author: tr("Author")
            case .series: tr("Series")
            case .narrator: tr("Narrator")
            case .genre: tr("Genre")
            case .language: tr("Language")
            case .releaseYear: tr("Release Year")
            }
        }

        func values(for book: AudibleBook) -> [String] {
            switch self {
            case .title: [book.title] + (book.subtitle.map { [$0] } ?? [])
            case .author: book.authors
            case .series: book.series.map { [$0] } ?? []
            case .narrator: book.narrators
            case .genre: book.genres ?? []
            case .language: book.language.map { [$0] } ?? []
            case .releaseYear: LibrarySortField.releaseYear(book.releaseDate).map { [String($0)] } ?? []
            }
        }

        func matches(_ book: AudibleBook, text: String) -> Bool {
            if self == .releaseYear {
                guard let year = Int(text) else { return false }
                return LibrarySortField.releaseYear(book.releaseDate) == year
            }
            return values(for: book).contains { $0.localizedStandardContains(text) }
        }
    }

    private var text: [Field: String] = [:]
    var status: LibraryDownloadStatus?
    var access: Access?
    var listening: Listening?
    var tag: String?
    var visibility: Visibility?

    var isEmpty: Bool { text.isEmpty && status == nil && access == nil && listening == nil && tag == nil && visibility == nil }

    enum Visibility: String, Codable, CaseIterable, Identifiable, Sendable {
        case hidden = "Hidden Titles"
        case ignored = "Ignored Titles"
        case all = "All Titles"

        var id: Self { self }

        var rule: LibraryTitlePreferences.Rule? {
            switch self {
            case .hidden: .hidden
            case .ignored: .ignored
            case .all: nil
            }
        }
    }

    enum Access: String, Codable, CaseIterable, Identifiable, Sendable {
        case owned = "Indefinite Access", plus = "Audible Plus", other = "Other Titles", unknown = "Unknown"

        var id: Self { self }

        static func status(for book: AudibleBook) -> Self {
            if book.isAudiblePlus == true { return .plus }
            if book.isIndefinite == true { return .owned }
            if book.isAudiblePlus == false, book.isIndefinite == false { return .other }
            return .unknown
        }
    }

    enum Listening: String, Codable, CaseIterable, Identifiable, Sendable {
        case unstarted = "Not Started", started = "In Progress", finished = "Finished", unknown = "Unknown"

        var id: Self { self }

        static func status(for book: AudibleBook) -> Self {
            if book.isFinished == true { return .finished }
            if let percent = book.percentComplete, percent.isFinite {
                if percent >= 100 { return .finished }
                if percent > 0 { return .started }
                if percent == 0 { return .unstarted }
            }
            return .unknown
        }
    }

    subscript(field: Field) -> String? {
        get { text[field] }
        set {
            let value = newValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            text[field] = value.isEmpty ? nil : value
        }
    }

    var summary: [String] {
        var values = Field.allCases.compactMap { field in text[field].map { "\(field.displayName) “\($0)”" } }
        if let status { values.append(status.displayName) }
        if let access { values.append(tr("Access {0}", tr(access.rawValue))) }
        if let listening { values.append(tr("Listening Progress {0}", tr(listening.rawValue))) }
        if let tag { values.append(tr("Tag “{0}”", tag)) }
        if let visibility { values.append(tr(visibility.rawValue)) }
        return values
    }

    func matches(_ book: AudibleBook) -> Bool {
        text.allSatisfy { $0.key.matches(book, text: $0.value) }
            && (access.map { $0 == Access.status(for: book) } ?? true)
            && (listening.map { $0 == Listening.status(for: book) } ?? true)
    }

    func includesTitle(_ book: AudibleBook, hasTitleRule: (LibraryTitlePreferences.Rule, AudibleBook) -> Bool) -> Bool {
        if let rule = visibility?.rule { return hasTitleRule(rule, book) }
        return visibility == .all || !hasTitleRule(.hidden, book)
    }

    func rows(
        in books: [AudibleBook], search: String, excluding field: Field? = nil,
        statusFor: (AudibleBook) -> LibraryDownloadStatus, missingFiles: (AudibleBook) -> [URL] = { _ in [] },
        tagsFor: (AudibleBook) -> [String] = { _ in [] },
        hasTitleRule: (LibraryTitlePreferences.Rule, AudibleBook) -> Bool = { _, _ in false }
    ) -> [LibraryRow] {
        var filters = self
        if let field { filters[field] = nil }
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return books.compactMap { book in
            guard filters.includesTitle(book, hasTitleRule: hasTitleRule), filters.matches(book) else { return nil }
            if let tag = filters.tag,
               !tagsFor(book).contains(where: { $0.localizedCaseInsensitiveCompare(tag) == .orderedSame }) { return nil }
            let status = statusFor(book)
            guard filters.status.map({ $0 == status }) ?? true else { return nil }
            let row = LibraryRow(book: book, status: status, missingFiles: missingFiles(book), isIgnored: hasTitleRule(.ignored, book))
            return query.isEmpty || row.matches(query) ? row : nil
        }
    }
}

struct LibraryRow: Identifiable {
    let book: AudibleBook
    let status: LibraryDownloadStatus
    let missingFiles: [URL]
    var isIgnored = false

    var id: String { book.id }
    var title: String { book.title }
    var authors: String { book.authors.isEmpty ? "—" : book.authors.formatted(.list(type: .and)) }
    var narrators: String { book.narrators.isEmpty ? "—" : book.narrators.formatted(.list(type: .and)) }
    var statusLabel: String { isIgnored ? tr("Ignored") : status.displayName }
    var statusSymbol: String {
        if !missingFiles.isEmpty { return "exclamationmark.triangle" }
        return isIgnored ? "minus.circle" : status.systemImage
    }
    private var missingFilesDescription: String {
        switch missingFiles.count {
        case 0: ""
        case 1: tr("1 saved file missing")
        default: tr("{0} saved files missing", missingFiles.count.formatted())
        }
    }
    var statusDetails: String {
        let ignoredExplanation = isIgnored ? tr("New audio downloads are ignored. {0}.", status.displayName) : nil
        let missing = missingFiles.isEmpty ? nil : "\(missingFilesDescription). \(missingFiles.map(\.lastPathComponent).formatted(.list(type: .and)))"
        let details = [ignoredExplanation, missing].compactMap { $0 }.joined(separator: " ")
        return details.isEmpty ? statusLabel : details
    }
    var spokenStatus: String {
        isIgnored || !missingFiles.isEmpty ? "\(statusLabel). \(statusDetails)" : statusLabel
    }

    func matches(_ query: String) -> Bool {
        [title, authors, narrators, book.asin, book.subtitle ?? "", book.series ?? ""].contains {
            $0.localizedStandardContains(query)
        }
    }
}

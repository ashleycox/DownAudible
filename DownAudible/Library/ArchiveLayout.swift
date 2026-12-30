import Foundation

struct OutputNaming: Codable, Equatable, Sendable {
    var filenameTemplate = ""
    var chapterFilenameTemplate = "{title} - {chapterNumber} - {chapter}"
    var whitespace = NamingWhitespace.preserve
    var letterCase = NamingLetterCase.preserve
    var transliterate = false
    var keepOriginalAAXFilename = false
    var saveBesideSource = false
    var keepSourceFilename = false

    init() {}

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        filenameTemplate = try values.decode(String.self, forKey: .filenameTemplate)
        chapterFilenameTemplate = try values.decode(String.self, forKey: .chapterFilenameTemplate)
        whitespace = try values.decode(NamingWhitespace.self, forKey: .whitespace)
        letterCase = try values.decode(NamingLetterCase.self, forKey: .letterCase)
        transliterate = try values.decode(Bool.self, forKey: .transliterate)
        keepOriginalAAXFilename = try values.decodeIfPresent(Bool.self, forKey: .keepOriginalAAXFilename) ?? false
        saveBesideSource = try values.decodeIfPresent(Bool.self, forKey: .saveBesideSource) ?? false
        keepSourceFilename = try values.decodeIfPresent(Bool.self, forKey: .keepSourceFilename) ?? false
    }

    func apply(to text: String) -> String {
        var text = transliterate ? FilenameStyle.ascii(text) : text
        switch whitespace {
        case .preserve: break
        case .hyphens, .underscores:
            text = text.split(whereSeparator: \.isWhitespace).joined(separator: whitespace == .hyphens ? "-" : "_")
        }
        return switch letterCase {
        case .preserve: text
        case .lowercase: text.lowercased()
        case .uppercase: text.uppercased()
        }
    }
}

enum NamingWhitespace: String, Codable, CaseIterable, Identifiable, Sendable {
    case preserve, hyphens, underscores

    var id: Self { self }
    var displayName: String {
        switch self {
        case .preserve: tr("Keep spaces")
        case .hyphens: tr("Use hyphens")
        case .underscores: tr("Use underscores")
        }
    }
}

enum NamingLetterCase: String, Codable, CaseIterable, Identifiable, Sendable {
    case preserve, lowercase, uppercase

    var id: Self { self }
    var displayName: String {
        switch self {
        case .preserve: tr("Keep original case")
        case .lowercase: tr("Lowercase")
        case .uppercase: tr("Uppercase")
        }
    }
}

struct ArchiveLayout: Codable, Equatable, Sendable {
    static let defaultTemplate = "{format}/{author}/{title}"
    private static let invalidFilenameCharacters = PortableArchive.invalidPathCharacters.union(.controlCharacters)
    private static let optionalSegment = #"\{\?([A-Za-z][A-Za-z0-9]*)\|((?:[^{}]|\{[A-Za-z][A-Za-z0-9]*\})+)\}"#
    static let tokens = [
        "title", "subtitle", "author", "authors", "narrator", "narrators", "series", "seriesNumber",
        "publisher", "year", "language", "asin", "format", "chapter", "chapterNumber", "partNumber"
    ]

    let root: URL
    let template: String
    var filenameStyle: FilenameStyle = .unicode
    var filenameLength = 230
    var naming = OutputNaming()

    /// The same folder and filename templates, saved under a different archive folder.
    func moved(to root: URL) -> ArchiveLayout {
        ArchiveLayout(root: root, template: template, filenameStyle: filenameStyle,
                      filenameLength: filenameLength, naming: naming)
    }

    var isValid: Bool {
        let components = template.split(separator: "/", omittingEmptySubsequences: false)
        return !components.isEmpty && components.count <= 12
            && components.allSatisfy { Self.validComponent(String($0)) }
            && (naming.filenameTemplate.isEmpty || Self.validComponent(naming.filenameTemplate))
            && (naming.chapterFilenameTemplate.isEmpty || Self.validComponent(naming.chapterFilenameTemplate))
    }

    func directory(
        for book: ArchiveTitle, format: String, chapterNumber: Int? = nil,
        chapterTitle: String? = nil, partNumber: Int? = nil
    ) throws -> URL {
        guard isValid else { throw ArchiveError.invalidTemplate }
        let values = substitutions(book, format: format, chapterNumber: chapterNumber, chapterTitle: chapterTitle, partNumber: partNumber)
        let resolvedRoot = root.standardizedFileURL.resolvingSymlinksInPath()
        var directory = resolvedRoot
        for component in template.split(separator: "/") {
            let active = Self.activeSegments(component) { field in
                !values[field, default: ""].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            guard !active.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let value = Self.render(active[...], values: values)
            var name = Self.filename(naming.apply(to: value))
            if directory == resolvedRoot, name.caseInsensitiveCompare(LiveLibrary.directoryName) == .orderedSame {
                name = "_" + name
            }
            let next = directory.appending(component: name, directoryHint: .isDirectory)
            let resolved = next.resolvingSymlinksInPath()
            guard resolved.pathComponents.starts(with: resolvedRoot.pathComponents) else {
                throw ArchiveError.outsideDestination
            }
            if resolved.path == next.path,
               (try? FileManager.default.destinationOfSymbolicLink(atPath: next.path)) != nil {
                throw ArchiveError.outsideDestination
            }
            directory = resolved
        }
        return directory
    }

    func filenameStem(
        for book: ArchiveTitle, format: String, chapterNumber: Int? = nil,
        chapterTitle: String? = nil, partNumber: Int? = nil
    ) -> String {
        let values = substitutions(book, format: format, chapterNumber: chapterNumber, chapterTitle: chapterTitle, partNumber: partNumber)
        let pattern = chapterNumber == nil ? naming.filenameTemplate : naming.chapterFilenameTemplate
        let active = Self.activeSegments(pattern[...]) { field in
            !values[field, default: ""].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        var stem: String
        if pattern.isEmpty {
            stem = filenameStyle.name(for: book)
            if let chapterNumber {
                stem += " - \(Self.number(chapterNumber))"
                if let chapterTitle, !chapterTitle.isEmpty { stem += " - \(chapterTitle)" }
            }
        } else {
            stem = Self.render(active[...], values: values)
        }
        if let partNumber, !active.contains("{partNumber}") { stem += " - Part \(partNumber)" }
        let cleaned = naming.apply(to: stem)
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? naming.apply(to: filenameStyle.name(for: book))
            : cleaned
    }

    func candidateName(base: String, title: ArchiveTitle, suffix: String, extensionPart: String,
                       original: String?, number: Int) throws -> String {
        let asin = ArchiveLayout.filename(title.asin, maxBytes: 12)
        let maxLength = min(filenameLength, 255)
        var collision = switch number {
        case 0: ""
        case 1: " (\(asin))"
        default: " (\(asin)) \(number)"
        }
        if number > 0 && (title.asin == ArchiveTitle.unknownASIN ||
                          maxLength - (suffix + collision + extensionPart).utf8.count < 7) {
            collision = " (\(number + 1))"
        }
        let tail = suffix + collision + extensionPart
        let budget = maxLength - tail.utf8.count
        guard budget >= "Unknown".utf8.count else { throw ArchiveError.filenameExhausted }
        return (number == 0 ? original : nil) ?? (ArchiveLayout.filename(base, maxBytes: budget) + tail)
    }

    func originalAAXFilename(_ name: String?) -> String? {
        guard naming.keepOriginalAAXFilename, let name,
              name.lowercased().hasSuffix(".aax"), !name.hasPrefix("."),
              name.utf8.count <= min(filenameLength, 255),
              name.rangeOfCharacter(from: Self.invalidFilenameCharacters) == nil,
              !PortableArchive.isReservedWindowsName(name),
              !name.dropLast(4).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return name
    }

    private func substitutions(
        _ book: ArchiveTitle, format: String, chapterNumber: Int?, chapterTitle: String?, partNumber: Int?
    ) -> [String: String] {
        var values = book.metadata
        values["title"] = book.title
        values["author"] = book.author
        values["asin"] = book.asin
        values["format"] = format
        values["chapter"] = chapterTitle
        values["chapterNumber"] = chapterNumber.map(Self.number)
        values["partNumber"] = partNumber.map(Self.number)
        return values
    }

    static func number(_ value: Int) -> String {
        value < 10 ? "0\(value)" : String(value)
    }

    private static func validComponent(_ component: String) -> Bool {
        let trimmed = component.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != ".", trimmed != "..", !component.contains("/"),
              component.utf8.count <= 240, component.rangeOfCharacter(from: .controlCharacters) == nil else {
            return false
        }
        var validFields = true
        let unwrapped = activeSegments(component[...]) { token in
            validFields = validFields && tokens.contains(token)
            return true
        }
        let literal = tokens.reduce(unwrapped) { text, token in text.replacingOccurrences(of: "{\(token)}", with: "") }
        return validFields && !literal.contains("{") && !literal.contains("}")
    }

    private static func activeSegments(_ pattern: Substring, include: (String) -> Bool) -> String {
        var remaining = pattern
        var result = ""
        while let match = remaining.range(of: optionalSegment, options: .regularExpression) {
            result += remaining[..<match.lowerBound]
            let segment = remaining[match].dropFirst(2).dropLast()
            if let separator = segment.firstIndex(of: "|"), include(String(segment[..<separator])) {
                result += segment[segment.index(after: separator)...]
            }
            remaining = remaining[match.upperBound...]
        }
        return result + remaining
    }

    private static func render(_ pattern: Substring, values: [String: String]) -> String {
        var result = ""
        var remaining = pattern
        while let start = remaining.firstIndex(of: "{"),
              let end = remaining[start...].firstIndex(of: "}") {
            result += String(remaining[..<start])
            let token = String(remaining[remaining.index(after: start)..<end])
            result += values[token, default: ""]
            remaining = remaining[remaining.index(after: end)...]
        }
        return result + remaining
    }

    static func filename(_ value: String, maxBytes: Int = 180) -> String {
        let name = value.components(separatedBy: invalidFilenameCharacters).joined(separator: "-")
        let trim = CharacterSet(charactersIn: ". ").union(.whitespacesAndNewlines)
        func fit(_ text: String) -> String {
            var bytes = 0
            let prefix = text.prefix { character in
                bytes += character.utf8.count
                return bytes <= maxBytes
            }
            return String(prefix).trimmingCharacters(in: trim)
        }
        let shortened = fit(name.trimmingCharacters(in: trim))
        if PortableArchive.isReservedWindowsName(shortened) { return fit("_" + shortened) }
        return shortened.isEmpty ? "Unknown" : shortened
    }
}

struct ArchiveTitle: Codable, Sendable {
    static let unknownASIN = "No ASIN"

    let title: String
    let author: String
    let asin: String
    let metadata: [String: String]

    init(title: String, author: String?, asin: String?, metadata: [String: String] = [:]) {
        self.title = title.isEmpty ? "Untitled" : title
        self.author = author.flatMap { $0.isEmpty ? nil : $0 } ?? "Unknown Author"
        self.asin = asin.flatMap { $0.isEmpty ? nil : $0 } ?? Self.unknownASIN
        self.metadata = metadata
    }

    init(_ book: AudibleBook) {
        let attributes: [String: String?] = [
            "subtitle": book.subtitle, "authors": book.authors.joined(separator: ", "),
            "narrator": book.narrators.first, "narrators": book.narrators.joined(separator: ", "),
            "series": book.series, "seriesNumber": book.seriesSequence, "publisher": book.publisher,
            "year": book.releaseDate.map { String($0.prefix(4)) }, "language": book.language
        ]
        self.init(title: book.title, author: book.authors.first, asin: book.asin, metadata: attributes.compactMapValues { $0 })
    }

    init(_ file: LocalAudioFile) {
        var metadata = file.metadata ?? [:]
        if metadata["authors"] == nil { metadata["authors"] = file.author }
        self.init(title: file.title, author: file.author, asin: file.asin, metadata: metadata)
    }
}

enum ArchiveError: LocalizedError {
    case invalidTemplate
    case outsideDestination
    case unavailable
    case noAudio
    case missingLocalFiles
    case invalidActivation
    case filenameExhausted
    case unsafeStaging
    case stagingUnavailable
    case cannotRestart
    case cannotClearStaging
    case cannotSaveOutput
    case matchedFileUnreadable
    case diskFull

    var errorDescription: String? {
        switch self {
        case .invalidTemplate:
            tr("Check the folder and filename templates. Use the listed placeholders and put slashes only in the folder template.")
        case .outsideDestination:
            tr("A folder in this template is a broken link or points outside the destination.")
        case .unavailable:
            tr("Audible isn’t offering this title for download.")
        case .noAudio:
            tr("No supported audio files were found.")
        case .missingLocalFiles:
            tr("The matched files are missing. Choose the files again or remove the match.")
        case .invalidActivation:
            tr("Enter the eight hexadecimal characters from your Audible activation bytes.")
        case .filenameExhausted:
            tr("DownAudible couldn’t find a free filename. Change the filename template or choose another destination folder.")
        case .unsafeStaging:
            tr("The folder for incomplete downloads is a link. Choose another destination or restore that folder.")
        case .stagingUnavailable:
            tr("DownAudible couldn’t prepare its temporary files. Reconnect the destination disk or choose a folder you can write to.")
        case .cannotRestart:
            tr("DownAudible couldn’t remove the incomplete download to start again. Check that you can write to the destination folder.")
        case .cannotClearStaging:
            tr("The audio was saved, but DownAudible couldn’t remove its temporary download files. Check that you can write to the destination folder.")
        case .cannotSaveOutput:
            tr("DownAudible couldn’t save the output in the archive. Reconnect the destination disk or choose a folder you can write to.")
        case .matchedFileUnreadable:
            tr("DownAudible couldn’t read the matched audio file. Check that it still exists and opens from Finder, or update the match.")
        case .diskFull:
            tr("The destination ran out of space. Free up space or choose another destination.")
        }
    }

    static func storageFailure(_ error: any Error, otherwise fallback: Self) -> any Error {
        if error is Self || error is CancellationError { return error }
        if (error as? CocoaError)?.code == .fileWriteOutOfSpace { return Self.diskFull }
        return fallback
    }
}

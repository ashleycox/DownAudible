import CryptoKit
import Foundation

extension ArchiveWorker {
    struct Record: Codable {
        var originals: [StoredAudio] = []
        var converted: URL?
        var conversions: [String: [URL]]?
        var conversionSettings: [String: String]?
        var outputIDs: [String: String]?
        var history: [[URL]]?
        var fileSizes: [URL: Int]?
        var requestID: UUID?
        var aaxCleanup: AAXCleanup?
        var removedOriginals: Set<URL>?
        var cover: URL?
        var covers: [String: URL]?
        var pdf: URL?
        var chapters: [String: URL]?
        var annotations: URL?
        var bookVariants: [BookFileVariant]?
        var conversionDates: [URL: Date]?
        var excludedFromTrash: Set<URL>?

        var archivedAudioGroups: [[URL]] {
            let groups = [originals.map(\.url), converted.map { [$0] } ?? []]
                + (conversions.map { Array($0.values) } ?? []) + (history ?? [])
            return groups.filter { !$0.isEmpty }
        }

        var audioGroups: [[URL]] {
            archivedAudioGroups + (bookVariants ?? []).filter { $0.kind == .converted && $0.isExternal != true }.map(\.files)
        }

        var companions: [(BookFileKind, URL)] {
            let single: [(BookFileKind, URL?)] = [(.cover, cover), (.pdf, pdf), (.annotations, annotations)]
            return single.compactMap { kind, url in url.map { (kind, $0) } }
                + (covers ?? [:]).values.map { (.cover, $0) }
                + (chapters ?? [:]).values.map { (.chapters, $0) }
        }

        var knownFiles: Set<URL> {
            var files = Set(audioGroups.joined())
            if let fileSizes { files.formUnion(fileSizes.keys) }
            files.formUnion(companions.map { $0.1 })
            return files.subtracting(removedOriginals ?? [])
        }

        func contains(_ url: URL) -> Bool {
            guard removedOriginals?.contains(url) != true, let bytes = ArchiveWorker.fileSize(url) else { return false }
            return fileSizes?[url].map { $0 == bytes } ?? true
        }

        func outputs(for preferences: ConversionPreferences, key: String) -> [URL] {
            if let urls = conversions?[key], !urls.isEmpty, urls.allSatisfy(contains) { return urls }
            for variant in bookVariants ?? [] where variant.kind == .converted {
                let recipe = ConversionPreferences.portableRecipe(variant.settings ?? variant.recipe)
                if (variant.recipe == key || recipe == preferences.outputRecipe),
                   !variant.files.isEmpty, variant.files.allSatisfy(contains) { return variant.files }
            }
            if preferences == ConversionPreferences(), let converted, contains(converted) { return [converted] }
            return []
        }

        mutating func addConversion(_ urls: [URL], key: String, output: ConversionPreferences? = nil) {
            if let output, let encoded = try? JSONEncoder().encode(output.outputRecipe) {
                if conversionSettings == nil { conversionSettings = [:] }
                conversionSettings?[key] = String(decoding: encoded, as: UTF8.self)
                if outputIDs == nil { outputIDs = [:] }
                outputIDs?[key] = output.outputID
            }
            let previous = conversions?[key] ?? []
            if !previous.isEmpty, previous != urls { history = (history ?? []) + [previous] }
            if conversions == nil { conversions = [:] }
            conversions?[key] = urls
        }

        mutating func retireBrokenCopies() {
            guard let history else { return }
            var kept: [[URL]] = []
            var broken: Set<URL> = []
            for group in history {
                if group.allSatisfy(contains) {
                    kept.append(group)
                } else {
                    broken.formUnion(group)
                }
            }
            self.history = kept
            let retired = broken.subtracting(audioGroups.joined())
            for url in retired { fileSizes?.removeValue(forKey: url) }
        }

        mutating func markOriginalsRemoved(_ urls: Set<URL>) -> Bool {
            var storedOriginals = Set(originals.map(\.url))
            storedOriginals.formUnion((history ?? []).joined())
            let removed = urls.intersection(storedOriginals)
            guard !removed.isEmpty else { return false }
            // A surviving part is still on disk, but the original multipart group is no longer complete.
            let intentionallyRemoved = (removedOriginals ?? []).union(removed)
            if originals.allSatisfy({ intentionallyRemoved.contains($0.url) }) { originals = [] }
            history?.removeAll { $0.allSatisfy(intentionallyRemoved.contains) }
            let labelled = intentionallyRemoved.intersection(audioGroups.joined())
            removedOriginals = labelled.isEmpty ? nil : labelled
            for url in removed { fileSizes?.removeValue(forKey: url) }
            return true
        }
    }

    struct AAXCleanup: Codable {
        let recipe: String
        let sources: [AAXOriginal]
        // Older records did not identify the outputs. They cannot authorize a move to Trash.
        let outputs: [AAXOutput]?

        init(recipe: String, sources: [AAXOriginal], converted: [URL]) {
            self.recipe = recipe
            self.sources = sources
            let fingerprints = converted.compactMap(AAXOutput.init)
            outputs = fingerprints.count == converted.count ? fingerprints : nil
        }

        func verifies(_ converted: [URL]) -> Bool {
            guard let outputs, outputs.map(\.url) == converted else { return false }
            return outputs.allSatisfy(\.isCurrent) && outputs.allSatisfy { AAXOutput(url: $0.url) == $0 }
                && outputs.allSatisfy(\.isCurrent)
        }
    }

    struct AAXOutput: Codable, Equatable {
        let url: URL
        private let digest: Data
        private let revision: FileRevision

        var isCurrent: Bool { FileRevision(url) == revision }

        init?(url: URL) {
            guard ["mp3", "m4a", "m4b"].contains(url.pathExtension.lowercased()), let before = FileRevision(url),
                  let handle = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? handle.close() }
            var hash = SHA256()
            do {
                while !Task.isCancelled, let data = try handle.read(upToCount: 1 << 20), !data.isEmpty {
                    hash.update(data: data)
                }
            } catch {
                return nil
            }
            guard !Task.isCancelled, FileRevision(url) == before else { return nil }
            self.url = url
            digest = Data(hash.finalize())
            revision = before
        }
    }

    struct AAXOriginal: Codable, Equatable {
        let url: URL
        private let resolvedPath: String
        private let inode: UInt64
        private let device: UInt64
        private let bytes: UInt64
        private let modified: Date

        init?(url: URL) {
            guard url.isFileURL, url.pathExtension.lowercased() == "aax",
                  let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                  attributes[.type] as? FileAttributeType == .typeRegular,
                  let inode = attributes[.systemFileNumber] as? NSNumber,
                  let device = attributes[.systemNumber] as? NSNumber,
                  let bytes = attributes[.size] as? NSNumber, bytes.uint64Value > 0,
                  let modified = attributes[.modificationDate] as? Date else { return nil }
            self.url = url
            resolvedPath = url.resolvingSymlinksInPath().path
            self.inode = inode.uint64Value
            self.device = device.uint64Value
            self.bytes = bytes.uint64Value
            self.modified = modified
        }

        var isMissing: Bool {
            do {
                return try !url.checkResourceIsReachable()
            } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile {
                return true
            } catch {
                return false
            }
        }

        func isInArchive(_ root: URL) -> Bool {
            let directory = root.resolvingSymlinksInPath().path
            return resolvedPath.hasPrefix(directory.hasSuffix("/") ? directory : directory + "/")
        }
    }
}

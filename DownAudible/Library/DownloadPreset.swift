import Foundation

struct DownloadPreset: Codable, Identifiable, Sendable {
    let id: UUID
    let name: String
    let options: DownloadOptions
    let conversion: ConversionPreferences

    init(id: UUID = UUID(), name: String, options: DownloadOptions, conversion: ConversionPreferences) {
        self.id = id
        self.name = name
        self.options = options
        self.conversion = conversion
    }

    static func validName(_ proposed: String, saved: [DownloadPreset], excluding id: UUID? = nil) -> String? {
        let name = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
        let used = BuiltInDownloadPreset.allCases.map(\.name) + saved.filter { $0.id != id }.map(\.name)
        guard !name.isEmpty, name.count <= 80,
              !used.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else { return nil }
        return name
    }

    static func preservingCustomNames(_ saved: [Self]) -> [Self] {
        var result = saved
        for index in result.indices {
            let preset = result[index]
            guard preset.name.caseInsensitiveCompare(BuiltInDownloadPreset.m4bAndMP3.name) == .orderedSame else { continue }
            var suffix = 1
            while result.contains(where: { $0.name.caseInsensitiveCompare("\(preset.name) (\(suffix))") == .orderedSame }) {
                suffix += 1
            }
            result[index] = Self(id: preset.id, name: "\(preset.name) (\(suffix))",
                                 options: preset.options, conversion: preset.conversion)
        }
        return result
    }

    func renamed(to proposed: String, saved: [DownloadPreset]) -> Self? {
        guard let name = Self.validName(proposed, saved: saved, excluding: id) else { return nil }
        return Self(id: id, name: name, options: options, conversion: conversion)
    }
}

enum BuiltInDownloadPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case m4bOnly, originalAndM4B, mp3ByChapter, m4bAndMP3

    var id: Self { self }

    var name: String {
        switch self {
        case .m4bOnly: "M4B only"
        case .originalAndM4B: "Original + M4B"
        case .mp3ByChapter: "MP3 by chapter"
        case .m4bAndMP3: "M4B + MP3 by chapter"
        }
    }

    func settings(keeping current: DownloadOptions) -> (DownloadOptions, ConversionPreferences) {
        var options = current
        options.downloadAudio = true
        options.convert = true
        options.keepOriginal = self == .originalAndM4B
        var conversion = ConversionPreferences()
        if self == .mp3ByChapter {
            conversion.format = .mp3
            conversion.chapterMode = .separate
        }
        if self == .m4bAndMP3 {
            conversion.addOutput(id: "mp3-chapters")
        }
        return (options, conversion)
    }
}

/// Keep the named default separate from the values copied into a batch.
enum DownloadPresetChoice: Codable, Equatable, Sendable {
    case builtIn(BuiltInDownloadPreset)
    case saved(UUID)

    func name(in presets: [DownloadPreset]) -> String? {
        switch self {
        case .builtIn(let item): tr(item.name)
        case .saved(let id): presets.first { $0.id == id }?.name
        }
    }

    func matches(_ options: DownloadOptions, _ conversion: ConversionPreferences, in presets: [DownloadPreset]) -> Bool {
        switch self {
        case .builtIn(let item):
            let (expected, profile) = item.settings(keeping: options)
            return expected == options && conversion == profile
        case .saved(let id):
            guard let preset = presets.first(where: { $0.id == id }) else { return false }
            return options == preset.options && conversion == preset.conversion
        }
    }
}

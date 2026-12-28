import Foundation

struct ConversionPreferences: Codable, Hashable, Sendable {
    var name: String?
    var format = ConversionFormat.m4b
    var chapterMode = ConversionChapterMode.single
    var audioMode = ConversionAudioMode.automatic
    var bitrate = ConversionBitrate.automatic
    var channels = ConversionChannels.automatic
    var sampleRate = ConversionSampleRate.automatic
    var mp3BitrateMode = MP3BitrateMode.automatic
    var mp3Quality = MP3Quality.high
    var embedArtwork = true
    var preserveMetadata = true
    var embedChapters = true
    private var losslessChapterAudio: Bool?
    private var trashConvertedAAX: Bool?

    // Older preferences, presets and queues contain the first conversion inline.
    private var identifier: String?
    private var additional: [Self]?
    private var uploadChoice: String?

    var outputID: String { identifier ?? "primary" }
    var outputs: [Self] {
        get {
            var first = self
            first.additional = nil
            first.uploadChoice = nil
            return [first] + (additional ?? [])
        }
        set {
            guard let first = newValue.first else { return }
            let selected = uploadID
            self = first
            additional = newValue.count > 1 ? Array(newValue.dropFirst()) : nil
            uploadChoice = selected == outputID ? nil : selected
        }
    }

    var uploadID: String {
        get { uploadChoice ?? outputID }
        set { uploadChoice = newValue == outputID ? nil : newValue }
    }

    var uploadOutput: Self? { outputs.first { $0.outputID == uploadID } }
    var formats: String { outputs.map { $0.format.displayName }.joined(separator: " + ") }
    var presetError: String? {
        configurationError ?? (uploadOutput == nil ? tr("Choose a conversion to upload to Audiobookshelf.") : nil)
    }

    var configurationError: String? {
        if Set(outputs.map(\.outputID)).count != outputs.count { return tr("Each conversion must have a unique identifier.") }
        if outputs.contains(where: \.hasIncompatibleBitrate) { return tr("Choose a compatible bitrate and sample rate.") }
        if Set(outputs.map(\.outputRecipe)).count != outputs.count { return tr("Change or remove the duplicate conversion.") }
        return nil
    }

    @discardableResult mutating func addOutput(id: String = UUID().uuidString) -> Int {
        var next = Self()
        next.identifier = id
        let used = Set(outputs.map(\.outputRecipe))
        outer: for rate in ConversionBitrate.allCases {
            for format in [ConversionFormat.mp3, .m4b, .m4a] {
                for chapters in [ConversionChapterMode.separate, .single] {
                    next.format = format
                    next.chapterMode = chapters
                    next.bitrate = rate
                    if !used.contains(next.outputRecipe) { break outer }
                }
            }
        }
        outputs.append(next)
        return outputs.count - 1
    }

    func label(at index: Int) -> String {
        let item = outputs[index]
        var name = item.summary
        if item.format == .mp3 && item.mp3BitrateMode == .variable {
            name += " · \(item.mp3Quality.displayName)"
        } else if item.bitrate != .automatic {
            name += " · \(item.bitrate.displayName)"
        }
        if item.channels != .automatic { name += " · \(item.channels.displayName)" }
        if outputs.filter({ $0.summary == item.summary }).count > 1 { name += " (\(index + 1))" }
        if let custom = item.name?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            return "\(custom) — \(name)"
        }
        return name
    }

    var copyChapterAudio: Bool {
        get { losslessChapterAudio == true }
        set { losslessChapterAudio = newValue ? true : nil }
    }

    var canCopyChapterAudio: Bool {
        chapterMode == .separate && format != .mp3
            && bitrate == .automatic && channels == .automatic && sampleRate == .automatic
    }

    var moveAAXToTrash: Bool {
        get { trashConvertedAAX == true }
        set { trashConvertedAAX = newValue ? true : nil }
    }

    var cleansUpAAX: Bool { format == .mp3 && moveAAXToTrash }

    var summary: String { "\(format.displayName) · \(chapterMode.displayName)" }

    var hasIncompatibleBitrate: Bool {
        guard sampleRate != .automatic, !(format == .mp3 && mp3BitrateMode == .variable) else { return false }
        let channelCount = channels == .automatic ? format.maximumChannels : channels.rawValue
        return bitrate.rawValue > format.maximumBitrate(at: sampleRate.rawValue, channels: channelCount)
    }

    /// Windows stores the normalized output settings in the recipe field.
    static func portableRecipe(_ text: String?) -> Self? {
        guard let text, let fields = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              fields["format"] != nil else { return nil }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard var result = try? decoder.decode(Self.self, from: Data(text.utf8)) else { return nil }
        if let copy = fields["copy_chapter_audio"] as? Bool { result.copyChapterAudio = copy }
        return result.outputRecipe
    }

    var outputRecipe: Self {
        var recipe = self
        recipe.identifier = nil
        recipe.name = nil
        recipe.additional = nil
        recipe.uploadChoice = nil
        if format != .mp3 { recipe.mp3BitrateMode = .automatic }
        if recipe.mp3BitrateMode != .variable {
            recipe.mp3Quality = .high
        } else {
            recipe.bitrate = .automatic
        }
        if chapterMode == .separate {
            recipe.embedChapters = false
            recipe.audioMode = .encode
        }
        if !canCopyChapterAudio { recipe.copyChapterAudio = false }
        recipe.moveAAXToTrash = false
        return recipe
    }
}

enum ConversionFormat: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case m4b, m4a, mp3

    var id: Self { self }
    var fileExtension: String { rawValue }
    var displayName: String { rawValue.uppercased() }
    var codecName: String { self == .mp3 ? "mp3" : "aac" }
    var muxer: String { self == .mp3 ? "mp3" : "ipod" }
    var maximumChannels: Int { self == .mp3 ? 2 : 6 }

    func maximumBitrate(at sampleRate: Int, channels: Int) -> Int {
        if self == .mp3 {
            return sampleRate >= 32_000 ? 320 : (sampleRate >= 16_000 ? 160 : 64)
        }
        // AAC allows up to 6,144 bits per channel per 1,024-sample frame.
        return sampleRate * channels * 6 / 1_000
    }
}

enum ConversionChapterMode: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case single, separate

    var id: Self { self }
    var displayName: String {
        switch self {
        case .single: tr("One file")
        case .separate: tr("Separate chapter files")
        }
    }
}

enum ConversionAudioMode: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case automatic, encode

    var id: Self { self }
    var displayName: String {
        switch self {
        case .automatic: tr("Copy audio when possible")
        case .encode: tr("Always encode")
        }
    }
}

enum ConversionBitrate: Int, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case automatic = 0
    case kbps32 = 32
    case kbps48 = 48
    case kbps64 = 64
    case kbps80 = 80
    case kbps96 = 96
    case kbps112 = 112
    case kbps128 = 128
    case kbps160 = 160
    case kbps192 = 192
    case kbps224 = 224
    case kbps256 = 256
    case kbps320 = 320

    var id: Self { self }
    var displayName: String { self == .automatic ? tr("Automatic") : "\(rawValue) kbps" }
}

enum ConversionChannels: Int, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case automatic = 0
    case mono = 1
    case stereo = 2

    var id: Self { self }
    var displayName: String {
        switch self {
        case .automatic: tr("Match source")
        case .mono: tr("Mono")
        case .stereo: tr("Stereo")
        }
    }
}

enum ConversionSampleRate: Int, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case automatic = 0
    case hz8000 = 8_000
    case hz11025 = 11_025
    case hz12000 = 12_000
    case hz16000 = 16_000
    case hz22050 = 22_050
    case hz24000 = 24_000
    case hz32000 = 32_000
    case hz44100 = 44_100
    case hz48000 = 48_000

    var id: Self { self }
    var displayName: String {
        guard self != .automatic else { return tr("Match source") }
        let kiloHertz = Double(rawValue) / 1_000
        return "\(kiloHertz.formatted(.number.precision(.fractionLength(0...3)))) kHz"
    }
}

enum MP3BitrateMode: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case automatic, constant, variable

    var id: Self { self }
    var displayName: String {
        switch self {
        case .automatic: tr("Automatic")
        case .constant: tr("Constant (CBR)")
        case .variable: tr("Variable (VBR)")
        }
    }
}

enum MP3Quality: Int, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case highest = 0
    case high = 2
    case medium = 4
    case small = 6
    case smallest = 8

    var id: Self { self }
    var displayName: String {
        switch self {
        case .highest: tr("Highest quality (V0)")
        case .high: tr("High quality (V2)")
        case .medium: tr("Medium quality (V4)")
        case .small: tr("Smaller file (V6)")
        case .smallest: tr("Smallest file (V8)")
        }
    }
}

struct ConversionOutput: Hashable, Sendable {
    let chapterNumber: Int?
    let chapterTitle: String?
}

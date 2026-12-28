import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum Panels {
    private static let extensions = ["aax", "aaxc", "aa", "mp3", "m4a", "m4b"]

    static func openFolder(allowCreation: Bool = false) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = allowCreation
        panel.allowsMultipleSelection = false
        panel.prompt = tr("Choose")
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func openAudio(allowFolders: Bool) -> [URL] {
        openBookFiles(extensions: extensions, allowFolders: allowFolders, prompt: tr("Add"))
    }

    static func openBookFiles(extensions: [String], allowFolders: Bool = false, prompt: String) -> [URL] {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = allowFolders
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = extensions.map {
            UTType(filenameExtension: $0) ?? .data
        }
        panel.prompt = prompt
        return panel.runModal() == .OK ? panel.urls : []
    }
}

struct DestinationPicker: View {
    @Binding var directory: URL

    var body: some View {
        LabeledContent(tr("Save to")) {
            HStack(spacing: 8) {
                Label {
                    Text(directory.path(percentEncoded: false))
                        .lineLimit(1)
                        .truncationMode(.middle)
                } icon: {
                    Image(systemName: "folder")
                        .foregroundStyle(.secondary)
                }
                .appHelp(directory.path(percentEncoded: false))
                Button(tr("Choose…")) {
                    if let selected = Panels.openFolder(allowCreation: true) { directory = selected }
                }
                .fixedSize()
                .keyboardShortcut("y", modifiers: [.control, .shift])
                .accessibilityLabel(tr("Choose destination folder"))
                .appHelp(tr("Choose where DownAudible saves audio and companion files."))
            }
        }
    }
}

extension ArchiveLayout {
    func conversionPreviews(for book: ArchiveTitle, preferences: ConversionPreferences, chapterTitle: String) -> [String] {
        var paths: [String] = []
        for output in preferences.outputs {
            let separate = output.chapterMode == .separate
            guard let path = previewPath(for: book, format: output.format.fileExtension,
                                         chapterNumber: separate ? 1 : nil, chapterTitle: separate ? chapterTitle : nil,
                                         occupied: paths) else { return [] }
            paths.append(path)
        }
        return paths
    }

    func previewPath(
        for book: ArchiveTitle, format: String, chapterNumber: Int? = nil,
        chapterTitle: String? = nil, folderOnly: Bool = false, occupied: [String] = []
    ) -> String? {
        guard let location = try? directory(
            for: book, format: format, chapterNumber: chapterNumber, chapterTitle: chapterTitle
        ) else { return nil }
        let baseURL = root.standardizedFileURL.resolvingSymlinksInPath()
        let folders = Array(location.pathComponents.dropFirst(baseURL.pathComponents.count))
        if folderOnly { return folders.joined(separator: "/") + "/" }

        let stem = filenameStem(for: book, format: format, chapterNumber: chapterNumber, chapterTitle: chapterTitle)
        for number in 0...1_000 {
            guard let name = try? candidateName(base: stem, title: book, suffix: "", extensionPart: "." + format,
                                                original: nil, number: number) else { return nil }
            let path = (folders + [name]).joined(separator: "/")
            if !occupied.contains(where: { $0.caseInsensitiveCompare(path) == .orderedSame }) { return path }
        }
        return nil
    }
}

enum DownAudibleLinks {
    static let repository = URL(string: "https://github.com/ashleycox/DownAudible")!
    static let website = URL(string: "https://ashleycox.co.uk")!
    static let donation = URL(string: "https://www.paypal.com/donate/?hosted_button_id=WMLX4PLED9PRE")!
}

struct AboutView: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 80, height: 80)
                .accessibilityHidden(true)
            Text("DownAudible")
                .font(.title2.bold())
            if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                Text(tr("Version {0}", version))
                    .foregroundStyle(.secondary)
            }
            Link(tr("Developed by Ashley Cox"), destination: DownAudibleLinks.website)
                .keyboardShortcut("w", modifiers: [.control, .shift])
                .padding(.top, 8)
                .appHelp(tr("Open Ashley Cox’s website in your browser."))
            Link(tr("View on GitHub"), destination: DownAudibleLinks.repository)
                .keyboardShortcut("g", modifiers: [.control, .shift])
                .appHelp(tr("Open the DownAudible project on GitHub."))
            Divider()
                .padding(.vertical, 4)
            VStack(alignment: .leading, spacing: 8) {
                Text(tr("If this app has helped you, a donation is one way to support my work. There’s no pressure or hard sell. DownAudible is and always will be free."))
                    .fixedSize(horizontal: false, vertical: true)
                Link(tr("Make a donation"), destination: DownAudibleLinks.donation)
                    .appHelp(tr("Open DownAudible’s donation page in your browser."))
            }
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(24)
        .frame(width: 380)
    }
}

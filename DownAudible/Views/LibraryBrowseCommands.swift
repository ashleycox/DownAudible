import Accessibility
import AppKit
import SwiftUI

struct LibraryBrowseActions {
    let field: Binding<LibrarySortField>
    let direction: Binding<LibrarySortDirection>
    let filters: Binding<LibraryFilters>
    let savedViews: [SavedLibraryView]
    let tags: [String]
    let applyView: (SavedLibraryView) -> Void
    let saveView: () -> Void
    let manageViews: () -> Void
    let editFilter: (LibraryFilters.Field) -> Void
}

extension FocusedValues {
    @Entry var libraryBrowseActions: LibraryBrowseActions?
}

struct LibraryBrowseCommands: View {
    @FocusedValue(\.libraryBrowseActions) private var actions

    var body: some View {
        if let actions {
            Divider()
            Menu(tr(LibraryBrowseMenu.sort.rawValue)) { LibrarySortItems(actions: actions) }
                .appHelp(tr("Choose the field and direction used to order the library."))
            Menu(tr(LibraryBrowseMenu.filter.rawValue)) { LibraryFilterItems(actions: actions) }
                .appHelp(tr("Choose what to show in the library without changing its contents."))
            Menu(tr("Saved Views")) { LibrarySavedViewItems(actions: actions) }
            Button(tr("Open Sort Menu"), action: LibraryBrowseMenu.sort.open)
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .appHelp(tr("Open the menu for choosing a library sort field and direction."))
            Button(tr("Open Filter Menu"), action: LibraryBrowseMenu.filter.open)
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .appHelp(tr("Open the menu for setting or clearing library filters."))
        }
    }
}

enum LibraryBrowseMenu: String {
    case sort = "Sort Library"
    case filter = "Filter Library"

    @MainActor func open() {
        // Wait for the View menu to finish tracking before presenting its submenu.
        DispatchQueue.main.async {
            guard let window = NSApp.keyWindow, window.attachedSheet == nil, window.sheetParent == nil,
                  let view = window.contentView,
                  let menu = NSApp.mainMenu?.items.lazy.compactMap({
                      $0.submenu?.item(withTitle: tr(rawValue))?.submenu
                  }).first else { return }
            let top = view.isFlipped ? view.bounds.minY + 16 : view.bounds.maxY - 16
            menu.popUp(positioning: nil, at: NSPoint(x: view.bounds.minX + 16, y: top), in: view)
        }
    }
}

struct LibrarySortItems: View {
    let actions: LibraryBrowseActions

    var body: some View {
        Picker(tr("Sort by"), selection: actions.field) {
            ForEach(LibrarySortField.allCases) { field in
                Text(field.displayName).tag(field)
            }
        }
        .pickerStyle(.inline)
        .appHelp(tr("Choose which book detail determines the order."))

        Divider()

        let field = actions.field.wrappedValue
        Picker(tr("Order"), selection: actions.direction) {
            ForEach(LibrarySortDirection.allCases) { direction in
                Text(field.orderName(direction)).tag(direction)
            }
        }
        .pickerStyle(.inline)
        .appHelp(tr("Choose the direction of the current sort."))

        Divider()

        Button(tr("Reverse Sort Order")) {
            actions.direction.wrappedValue = actions.direction.wrappedValue == .ascending ? .descending : .ascending
        }
        .keyboardShortcut("s", modifiers: [.command, .option, .shift])
        .appHelp(tr("Change the current sort to the opposite direction."))
    }
}

struct LibraryFilterItems: View {
    let actions: LibraryBrowseActions

    var body: some View {
        ForEach(LibraryFilters.Field.allCases) { field in
            Button {
                actions.editFilter(field)
            } label: {
                if let text = actions.filters.wrappedValue[field] {
                    Label("\(field.displayName)…", systemImage: "checkmark")
                        .accessibilityValue(text)
                } else {
                    Text("\(field.displayName)…")
                }
            }
            .appHelp(tr("Enter a filter value for this book detail."))
        }

        Menu(tr("Download Status")) {
            Picker(tr("Download Status"), selection: actions.filters.status) {
                Text(tr("Any Status")).tag(nil as LibraryDownloadStatus?)
                ForEach(LibraryDownloadStatus.allCases) { status in
                    Text(status.displayName).tag(Optional(status))
                }
            }
            .pickerStyle(.inline)
            .appHelp(tr("Show books with a particular download status."))
        }
        .appHelp(tr("Show books with a particular download status."))

        Menu(tr("Visibility")) {
            Picker(tr("Visibility"), selection: actions.filters.visibility) {
                Text(tr("Visible Titles")).tag(nil as LibraryFilters.Visibility?)
                ForEach(LibraryFilters.Visibility.allCases) { value in
                    Text(tr(value.rawValue)).tag(Optional(value))
                }
            }
            .pickerStyle(.inline)
        }
        .appHelp(tr("Show visible, hidden, or ignored titles, or the entire library."))

        Menu(tr("Access")) {
            Picker(tr("Access"), selection: actions.filters.access) {
                Text(tr("Any Access")).tag(nil as LibraryFilters.Access?)
                ForEach(LibraryFilters.Access.allCases) { value in Text(tr(value.rawValue)).tag(Optional(value)) }
            }
            .pickerStyle(.inline)
        }

        Menu(tr("Listening Progress")) {
            Picker(tr("Listening Progress"), selection: actions.filters.listening) {
                Text(tr("Any Progress")).tag(nil as LibraryFilters.Listening?)
                ForEach(LibraryFilters.Listening.allCases) { value in Text(tr(value.rawValue)).tag(Optional(value)) }
            }
            .pickerStyle(.inline)
        }

        if !actions.tags.isEmpty {
            Menu(tr("Tags")) {
                Picker(tr("Tag"), selection: actions.filters.tag) {
                    Text(tr("Any Tag")).tag(nil as String?)
                    ForEach(actions.tags, id: \.self) { tag in Text(tag).tag(Optional(tag)) }
                }
                .pickerStyle(.inline)
            }
        }

        Divider()

        Button(tr("Clear Filters")) { actions.filters.wrappedValue = LibraryFilters() }
            .keyboardShortcut("f", modifiers: [.command, .option, .shift])
            .disabled(actions.filters.wrappedValue.isEmpty)
            .appHelp(tr("Remove all filters from the library table."))
    }
}

struct LibrarySavedViewItems: View {
    let actions: LibraryBrowseActions

    var body: some View {
        ForEach(actions.savedViews) { view in
            Button(view.name) { actions.applyView(view) }
        }
        if !actions.savedViews.isEmpty { Divider() }
        Button(tr("Save Current View…"), action: actions.saveView)
        Button(tr("Manage Saved Views…"), action: actions.manageViews)
            .disabled(actions.savedViews.isEmpty)
    }
}

struct LibraryTextFilterView: View {
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var text: String
    @State private var highlighted: String?
    let field: LibraryFilters.Field
    let suggestions: LibraryFilterSuggestions?
    let apply: (String) -> Void
    private let hasFilter: Bool

    init(field: LibraryFilters.Field, value: String?, suggestions: LibraryFilterSuggestions?, apply: @escaping (String) -> Void) {
        self.field = field
        self.suggestions = suggestions
        self.apply = apply
        hasFilter = value != nil
        _text = State(initialValue: value ?? "")
    }

    var body: some View {
        let matches = suggestions?.matching(text) ?? []
        VStack(alignment: .leading, spacing: 16) {
            Text(tr("Filter by {0}", field.displayName))
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)

            TextField(field.displayName, text: $text)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                    guard press.modifiers.isDisjoint(with: [.shift, .control, .option, .command]) else { return .ignored }
                    return moveSuggestion(matches, down: press.key == .downArrow)
                }
                .onKeyPress(.return) {
                    guard highlighted != nil else { return .ignored }
                    applyFilter()
                    return .handled
                }
                .onSubmit(applyFilter)
                .accessibilityHint(suggestions == nil ? "" : tr("Use the Up and Down Arrow keys to choose a suggestion."))
                .appHelp(tr("Enter part of a matching book detail or choose a suggestion."))

            if !matches.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("Suggestions"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(matches, id: \.self) { suggestion in
                        suggestionButton(suggestion)
                    }
                }
            }

            HStack {
                if hasFilter {
                    Button(tr("Remove Filter")) { finish(with: "") }
                        .appHelp(tr("Remove this filter and keep the other active filters."))
                }
                Spacer()
                Button(tr("Cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .appHelp(tr("Close the sheet without changing this filter."))
                Button(tr("Apply Filter"), action: applyFilter)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canApply(highlighted ?? text))
                    .appHelp(tr("Filter the library using the entered value or highlighted suggestion."))
            }
        }
        .padding(24)
        .frame(width: 440)
        .onAppear { focused = true }
        .onChange(of: text) { highlighted = nil }
    }

    private func suggestionButton(_ suggestion: String) -> some View {
        let selected = highlighted == suggestion
        return Button { finish(with: suggestion) } label: {
            Text(suggestion)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .foregroundStyle(selected ? Color(nsColor: .alternateSelectedControlTextColor) : .primary)
                .background {
                    if selected { RoundedRectangle(cornerRadius: 4).fill(Color(nsColor: .selectedContentBackgroundColor)) }
                }
        }
        .buttonStyle(.plain)
        .appHelp(suggestion)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func moveSuggestion(_ matches: [String], down: Bool) -> KeyPress.Result {
        guard !matches.isEmpty else { return .ignored }
        let index: Int
        if let highlighted, let current = matches.firstIndex(of: highlighted) {
            index = min(max(current + (down ? 1 : -1), 0), matches.count - 1)
        } else {
            index = down ? 0 : matches.count - 1
        }
        let selection = matches[index]
        if highlighted != selection {
            highlighted = selection
            AccessibilityNotification.Announcement(selection).post()
        }
        return .handled
    }

    private func canApply(_ value: String) -> Bool {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return field == .releaseYear ? (Int(value).map { (1...9999).contains($0) } ?? false) : !value.isEmpty
    }

    private func applyFilter() {
        let value = highlighted.flatMap { suggestions?.matching(text).contains($0) == true ? $0 : nil } ?? text
        if canApply(value) { finish(with: value) }
    }

    private func finish(with value: String) {
        apply(value)
        dismiss()
    }
}

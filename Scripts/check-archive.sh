#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
scratch="$(mktemp -d "${TMPDIR:-/tmp}/downaudible-checks.XXXXXX")"

cleanup() {
    if [[ -f "$scratch/checks" ]]; then unlink "$scratch/checks"; fi
    rmdir "$scratch"
}
trap cleanup EXIT

xcrun swiftc -warnings-as-errors -swift-version 6 -strict-concurrency=complete \
    -target "$(uname -m)-apple-macosx15.0" \
    DownAudible/App/{DownAudibleIdentity,Localization}.swift \
    DownAudible/Audible/{AudibleAnnotations,AudibleClient,AudibleInsights}.swift \
    DownAudible/Media/*.swift \
    DownAudible/Library/{AppleBooks,ArchiveLayout,ArchiveVerification,ArchiveWatcher,ArchiveRecord,ArchiveCatalogue,ArchiveBookFiles,ArchivePortableFiles,ArchiveWorker,AutomationPreferences,IncompleteDownloads,CatalogueDatabase,LiveLibrary,LibraryExport,PortableArchive}.swift \
    DownAudible/Library/{Audiobookshelf,DownloadPacing,ShelfUploadQueue,SpreadsheetExport}.swift \
    DownAudible/Library/{GoodreadsExport,LibraryBrowsing,LibraryCatalog,LibraryFilterSuggestions,LibraryOrganization,LibraryTitlePreferences}.swift \
    DownAudible/Library/{QueueCompletionSound,TransferFeedback}.swift \
    DownAudible/Library/{BookFiles,DownloadPreset,Preferences,TransferLog,TransferQueue,Transfers}.swift \
    Tests/ArchiveChecks.swift -o "$scratch/checks"
"$scratch/checks"

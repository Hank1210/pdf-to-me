import DocKit
import PDFKit
import PDFToMeCore
import SwiftUI

/// Seitenleiste: Miniaturen, Inhaltsverzeichnis oder Suchtreffer.
struct SidebarView: View {
    @Bindable var model: DocumentViewModel
    /// Im neuen Design steht der Fortschritt in der Statusleiste.
    var showsProgress = true

    var body: some View {
        VStack(spacing: 0) {
            Picker(loc("Ansicht", "View"), selection: $model.sidebarMode) {
                Image(systemName: "square.grid.2x2")
                    .help(loc("Miniaturen", "Thumbnails"))
                    .accessibilityLabel(loc("Miniaturen", "Thumbnails"))
                    .tag(DocumentViewModel.SidebarMode.thumbnails)
                Image(systemName: "list.bullet.indent")
                    .help(loc("Inhaltsverzeichnis", "Table of Contents"))
                    .accessibilityLabel(loc("Inhaltsverzeichnis", "Table of Contents"))
                    .tag(DocumentViewModel.SidebarMode.outline)
                if !model.searchQuery.isEmpty {
                    Image(systemName: "magnifyingglass")
                        .help(loc("Suchtreffer", "Search Results"))
                    .accessibilityLabel(loc("Suchtreffer", "Search Results"))
                        .tag(DocumentViewModel.SidebarMode.search)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(8)

            if showsProgress, let progress = model.recognitionProgress {
                RecognitionBanner(done: progress.done, total: progress.total) {
                    model.commands?.cancelTextRecognition()
                }
            }

            Divider()

            switch model.sidebarMode {
            case .thumbnails: ThumbnailList(model: model)
            case .outline: OutlineList(model: model)
            case .search: SearchResultsList(model: model)
            }
        }
        .frame(minWidth: 160, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

// MARK: - Texterkennung

/// Fortschritt der Texterkennung über der Seitenleiste, mit „Abbrechen“. Das Dokument bleibt bedienbar.
private struct RecognitionBanner: View {
    let done: Int
    let total: Int
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(loc("Text erkennen: \(done) von \(total) Seiten", "Recognizing text: \(done) of \(total) pages"))
                    .font(.caption)
                Spacer(minLength: 4)
                Button(loc("Abbrechen", "Cancel"), action: cancel)
                    .controlSize(.small)
            }
            ProgressView(value: Double(done), total: Double(max(total, 1)))
                .progressViewStyle(.linear)
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Miniaturen

/// Farben der Quellmarker, reihum je Quelle.
private let sourceColors: [Color] = [.blue, .orange, .green, .purple, .pink, .teal, .yellow, .red, .indigo, .brown]

private struct ThumbnailList: View {
    @Bindable var model: DocumentViewModel

    var body: some View {
        ScrollViewReader { proxy in
            List(selection: $model.selectedPages) {
                ForEach(Array(model.pageIDs.enumerated()), id: \.element) { index, id in
                    ThumbnailRow(model: model, index: index, isCurrent: index == model.currentPageIndex)
                        .tag(id)
                        .id(id)
                }
                // Umsortieren per Drag & Drop, auch mehrere ausgewählte Seiten.
                .onMove { offsets, destination in
                    let ids = offsets.map { model.pageIDs[$0] }
                    model.commands?.movePages(ids, to: destination)
                }
                // PDFs und Bilder aus dem Finder zwischen zwei Miniaturen einfügen.
                .onInsert(of: [.fileURL]) { position, providers in
                    FileDrop.urls(from: providers) { urls in model.commands?.insertFiles(urls, at: position) }
                }
            }
            .contextMenu(forSelectionType: PageRef.ID.self) { ids in
                if !ids.isEmpty { pageMenu(Array(ids)) }
            }
            .onDeleteCommand { model.commands?.deletePages(model.targetPageIDs) }
            .onChange(of: model.selectedPages) { model.thumbnailSelectionDidChange() }
            .onChange(of: model.currentPageIndex) { _, index in
                guard model.pageIDs.indices.contains(index) else { return }
                proxy.scrollTo(model.pageIDs[index])
            }
            // Ablegen unterhalb der letzten Miniatur (auch bei leerem Dokument): ans Ende.
            .dropDestination(for: URL.self) { urls, _ in
                model.commands?.insertFiles(urls, at: model.pageIDs.count)
                return !urls.isEmpty
            }
        }
    }

    @ViewBuilder private func pageMenu(_ selection: [PageRef.ID]) -> some View {
        let ids = model.pageIDs.filter(selection.contains)
        Button(loc("Nach links drehen", "Rotate Left")) { model.commands?.rotatePages(ids, by: .threeQuarters) }
        Button(loc("Nach rechts drehen", "Rotate Right")) { model.commands?.rotatePages(ids, by: .quarter) }
        Divider()
        Button(loc("Extrahieren …", "Extract…")) { model.commands?.extractPages(ids) }
        Button(loc("Drucken …", "Print…")) { model.commands?.printPages(ids) }
        Divider()
        Button(loc("Löschen", "Delete"), role: .destructive) { model.commands?.deletePages(ids) }
    }
}

private struct ThumbnailRow: View {
    let model: DocumentViewModel
    let index: Int
    let isCurrent: Bool
    @State private var image: NSImage?

    var body: some View {
        HStack(spacing: 6) {
            marker
            VStack(spacing: 4) {
                Group {
                    if let image {
                        Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                    } else {
                        Rectangle().fill(.quaternary).aspectRatio(0.707, contentMode: .fit)
                    }
                }
                .frame(maxWidth: 120, maxHeight: 160)
                .shadow(radius: 1)
                .overlay(alignment: .bottomTrailing) { textBadge }
                Text("\(index + 1)")
                    .font(.caption)
                    .foregroundStyle(isCurrent ? .primary : .secondary)
                    .fontWeight(isCurrent ? .semibold : .regular)
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.vertical, 4)
        .help(sourceName)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(model.showsSourceMarkers
                            ? loc("Seite \(index + 1), aus \(sourceName)", "Page \(index + 1), from \(sourceName)")
                            : loc("Seite \(index + 1)", "Page \(index + 1)"))
        // Erst zeichnen, wenn die Zeile sichtbar wird; neu bei jeder neuen Vorschau.
        .task(id: TaskKey(index: index, version: model.previewVersion)) {
            image = model.page(at: index)?.thumbnail(of: CGSize(width: 240, height: 320), for: .cropBox)
        }
    }

    /// Zeigt an, dass die Seite beim Speichern eine Textebene aus der Texterkennung bekommt.
    @ViewBuilder private var textBadge: some View {
        if model.recognizesText.indices.contains(index), model.recognizesText[index] {
            Image(systemName: "text.viewfinder")
                .font(.caption)
                .padding(3)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 4))
                .padding(3)
                .help(loc("Text erkannt: Die Seite wird beim Speichern durchsuchbar.",
                          "Text recognized: the page becomes searchable when saved."))
                .accessibilityLabel(loc("Text erkannt", "Text recognized"))
        }
    }

    /// Farbmarker der Quelle, nur wenn das Dokument Seiten aus mehreren Dateien hat.
    @ViewBuilder private var marker: some View {
        if model.showsSourceMarkers, model.pageSources.indices.contains(index) {
            RoundedRectangle(cornerRadius: 2)
                .fill(sourceColors[model.pageSources[index].colorIndex % sourceColors.count])
                .frame(width: 4)
        }
    }

    private var sourceName: String {
        model.pageSources.indices.contains(index) ? model.pageSources[index].name : ""
    }

    private struct TaskKey: Equatable {
        let index: Int
        let version: Int
    }
}

// MARK: - Inhaltsverzeichnis

private struct OutlineList: View {
    let model: DocumentViewModel
    @State private var selection: OutlineEntry.ID?

    var body: some View {
        if model.outline.isEmpty {
            ContentUnavailableView(
                loc("Kein Inhaltsverzeichnis", "No Table of Contents"),
                systemImage: "list.bullet.indent",
                description: Text(loc("Dieses Dokument hat kein Inhaltsverzeichnis.",
                                      "This document has no table of contents.")))
        } else {
            List(model.outline, children: \.children, selection: $selection) { entry in
                HStack {
                    Text(entry.title).lineLimit(2)
                    Spacer()
                    if let page = entry.pageIndex {
                        Text("\(page + 1)").foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                .tag(entry.id)
            }
            .onChange(of: selection) { _, id in
                guard let id, let entry = find(id, in: model.outline), let page = entry.pageIndex else { return }
                model.go(toPage: page)
            }
        }
    }

    private func find(_ id: Int, in entries: [OutlineEntry]) -> OutlineEntry? {
        for entry in entries {
            if entry.id == id { return entry }
            if let found = find(id, in: entry.children ?? []) { return found }
        }
        return nil
    }
}

// MARK: - Suchtreffer

private struct SearchResultsList: View {
    @Bindable var model: DocumentViewModel

    var body: some View {
        if model.searchResults.isEmpty {
            if model.allMatchesRedacted {
                ContentUnavailableView(loc("Alle Treffer sind geschwärzt", "All matches are redacted"),
                                       systemImage: "rectangle.fill")
            } else {
                ContentUnavailableView.search(text: model.searchQuery)
            }
        } else {
            VStack(spacing: 0) {
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(6)
                Button(loc("Alle Treffer schwärzen", "Redact All Matches")) {
                    // Erst nach dieser Aktualisierung: Ändert sich die Liste, während die Meldung aufgeht, stört das SwiftUI.
                    DispatchQueue.main.async { model.commands?.redactAllMatches() }
                }
                    .controlSize(.small)
                    .disabled(model.recognitionProgress != nil || model.isPlacingSignature)
                    .help(loc("Schwärzt den Suchbegriff im ganzen Dokument. Lässt sich widerrufen, bis Sie speichern.",
                              "Redacts the search term in the whole document. Can be undone until you save."))
                Toggle(loc("Ganze Wörter", "Whole words"), isOn: $model.redactsWholeWords)
                    .font(.caption)
                    .controlSize(.small)
                    .help(loc("Schwärzt auch den Rest des Wortes: bei „Anzahl“ die ganze „Anzahlung“. Auf Scans immer an.",
                              "Also redacts the rest of the word: for “count”, all of “counting”. Always on for scans."))
                    .padding(.vertical, 6)
                // Ohne `Section`: In der Seitenleiste sind das aufklappbare Gruppen. Sie blieben nach einer neuen Suche teils
                // zu (Treffer fehlten), und das Entfernen daraus löste eine Ausnahme aus, nach der nichts mehr reagierte.
                List(selection: $model.selectedMatch) {
                    ForEach(rows) { row in
                        switch row {
                        case let .page(index):
                            Text(loc("Seite \(index + 1)", "Page \(index + 1)"))
                                .font(.caption.bold())
                                .foregroundStyle(.secondary)
                                .padding(.top, 4)
                                .accessibilityAddTraits(.isHeader)
                                .selectionDisabled()
                        case let .match(match):
                            Text(match.snippet).lineLimit(2).font(.callout).tag(match.id)
                        }
                    }
                }
                // Andere Treffer: neue Liste statt Abgleich.
                .id("\(model.matchCount) \(model.searchQuery)")
                .onChange(of: model.selectedMatch) { _, id in
                    if let id { model.show(matchID: id) }
                }
            }
        }
    }

    private enum Row: Identifiable {
        case page(Int)
        case match(SearchMatch)

        var id: String {
            switch self {
            case let .page(index): "page \(index)"
            case let .match(match): "match \(match.id)"
            }
        }
    }

    private var rows: [Row] {
        model.searchResults.flatMap { [Row.page($0.pageIndex)] + $0.matches.map(Row.match) }
    }

    private var summary: String {
        let matches = model.matchCount
        let pages = model.searchResults.count
        let limited = matches >= DocumentSearch.maximumMatches
        let more = limited ? loc(" (gekürzt)", " (truncated)") : ""
        return loc("\(matches) Treffer auf \(pages) \(pages == 1 ? "Seite" : "Seiten")\(more)",
                   "\(matches) \(matches == 1 ? "match" : "matches") on \(pages) \(pages == 1 ? "page" : "pages")"
                   + more)
    }
}

import KanagawaCore
import SwiftUI
import UniformTypeIdentifiers

#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

private enum LogFilterLevel: String, CaseIterable, Identifiable {
    case all = "All"
    case info = "Info+"
    case warning = "Warnings+"
    case error = "Errors"

    var id: String { rawValue }

    var appLogLevel: AppLogLevel {
        switch self {
        case .all: .debug
        case .info: .info
        case .warning: .warning
        case .error: .error
        }
    }
}

private struct PlainTextLogDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }

    var text: String

    init(text: String) {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        if let data = configuration.file.regularFileContents,
           let string = String(data: data, encoding: .utf8) {
            self.text = string
        } else {
            self.text = ""
        }
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

struct LogsView: View {
    @State private var entries: [AppLogEntry] = []
    @State private var searchText = ""
    @State private var filterLevel: LogFilterLevel = .all
    @State private var copiedFeedback = false
    @State private var shareFileURL: URL?
    @State private var isExporting = false
    @State private var exportDocument = PlainTextLogDocument(text: "")

    private var filteredEntries: [AppLogEntry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return entries
            .reversed()
            .filter { entry in
                guard entry.level >= filterLevel.appLogLevel else { return false }
                guard !query.isEmpty else { return true }
                return entry.message.localizedCaseInsensitiveContains(query)
                    || entry.category.localizedCaseInsensitiveContains(query)
                    || entry.level.label.localizedCaseInsensitiveContains(query)
            }
    }

    private var exportHeader: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "Kanagawa v\(version) (\(build)) • \(ProcessInfo.processInfo.operatingSystemVersionString)"
    }

    private var defaultExportFilename: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "kanagawa-logs-\(formatter.string(from: Date())).txt"
    }

    var body: some View {
        Group {
            if filteredEntries.isEmpty {
                ContentUnavailableView(
                    entries.isEmpty ? "No Logs Yet" : "No Matching Logs",
                    systemImage: "doc.text.magnifyingglass",
                    description: Text(
                        entries.isEmpty
                            ? "Playback, stream resolution, and network diagnostics will appear here."
                            : "Try clearing the search query or lowering the level filter."
                    )
                )
            } else {
                List(filteredEntries) { entry in
                    logRow(entry)
                        .listRowInsets(EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14))
                }
                #if os(iOS)
                .listStyle(.plain)
                #endif
            }
        }
        .navigationTitle("Logs")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .searchable(text: $searchText, prompt: "Filter logs")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                HStack(spacing: 10) {
                    Picker("Level", selection: $filterLevel) {
                        ForEach(LogFilterLevel.allCases) { level in
                            Text(level.rawValue).tag(level)
                        }
                    }
                    .pickerStyle(.menu)

                    Button {
                        reload()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }

                    Button {
                        copyLogs()
                    } label: {
                        Label(
                            copiedFeedback ? "Copied" : "Copy",
                            systemImage: copiedFeedback ? "checkmark" : "doc.on.doc"
                        )
                    }
                    .disabled(entries.isEmpty)

                    #if os(iOS)
                    if let shareFileURL {
                        ShareLink(item: shareFileURL) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                    }
                    #elseif os(macOS)
                    Button {
                        exportDocument = PlainTextLogDocument(
                            text: AppLogStore.shared.exportText(
                                header: exportHeader,
                                minimumLevel: filterLevel.appLogLevel
                            )
                        )
                        isExporting = true
                    } label: {
                        Label("Export", systemImage: "square.and.arrow.up")
                    }
                    .disabled(entries.isEmpty)
                    #endif

                    Button(role: .destructive) {
                        AppLogStore.shared.clear()
                        reload()
                    } label: {
                        Label("Clear", systemImage: "trash")
                    }
                    .disabled(entries.isEmpty)
                }
            }
        }
        .onAppear {
            reload()
        }
        .onChange(of: filterLevel) { _, _ in
            refreshShareFile()
        }
        #if os(macOS)
        .fileExporter(
            isPresented: $isExporting,
            document: exportDocument,
            contentType: .plainText,
            defaultFilename: defaultExportFilename
        ) { _ in }
        #endif
    }

    private func logRow(_ entry: AppLogEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(formatTimestamp(entry.timestamp))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)

                Text(entry.level.label)
                    .font(.caption2.weight(.semibold).monospaced())
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .foregroundStyle(levelColor(entry.level))
                    .background(levelColor(entry.level).opacity(0.14), in: .capsule)

                Text(entry.category)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            Text(entry.message)
                .font(.caption.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func reload() {
        entries = AppLogStore.shared.entries()
        refreshShareFile()
    }

    private func refreshShareFile() {
        guard !entries.isEmpty else {
            shareFileURL = nil
            return
        }
        shareFileURL = try? AppLogStore.shared.writeExportFile(
            header: exportHeader,
            minimumLevel: filterLevel.appLogLevel
        )
    }

    private func copyLogs() {
        let text = AppLogStore.shared.exportText(
            header: exportHeader,
            minimumLevel: filterLevel.appLogLevel
        )
        #if os(iOS)
        UIPasteboard.general.string = text
        #elseif os(macOS)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        #endif

        copiedFeedback = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            copiedFeedback = false
        }
    }

    private func levelColor(_ level: AppLogLevel) -> Color {
        switch level {
        case .debug: .secondary
        case .info: .blue
        case .warning: .orange
        case .error: .red
        }
    }

    private func formatTimestamp(_ date: Date) -> String {
        Self.timestampFormatter.string(from: date)
    }

    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()
}

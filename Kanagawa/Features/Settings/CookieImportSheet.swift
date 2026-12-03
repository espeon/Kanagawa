import KanagawaCore
import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

struct CookieImportSheet: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(\.dismiss) private var dismiss

    @State private var rawInput = ""
    @State private var isImporting = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("How to Copy Cookies") {
                    Text("Sign into music.youtube.com in Safari, Chrome, or Firefox (where security keys work), open DevTools → Network, right-click any request to music.youtube.com, and choose Copy as cURL — or paste a Cookie header / Netscape cookies.txt export.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section {
                    TextEditor(text: $rawInput)
                        .font(.system(.caption, design: .monospaced))
                        .frame(minHeight: 160)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        #endif

                    Button("Paste from Clipboard", systemImage: "doc.on.clipboard") {
                        pasteFromClipboard()
                    }
                } header: {
                    Text("cURL, Cookie Header, or cookies.txt")
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
            #if os(macOS)
            .formStyle(.grouped)
            #endif
            .navigationTitle("Import Cookies")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(isImporting)
                }

                ToolbarItem(placement: .confirmationAction) {
                    if isImporting {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Button("Import") {
                            Task { await importSession() }
                        }
                        .disabled(rawInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 460)
        #endif
        .interactiveDismissDisabled(isImporting)
    }

    private func pasteFromClipboard() {
        #if os(macOS)
        if let string = NSPasteboard.general.string(forType: .string) {
            rawInput = string
            errorMessage = nil
        }
        #elseif os(iOS)
        if let string = UIPasteboard.general.string {
            rawInput = string
            errorMessage = nil
        }
        #endif
    }

    @MainActor
    private func importSession() async {
        guard !isImporting else { return }
        isImporting = true
        errorMessage = nil
        defer { isImporting = false }

        do {
            let parsed = try BrowserCookieImporter.parse(rawInput)
            try await playbackStore.completeSignIn(
                cookies: parsed.cookies,
                sapisid: parsed.sapisid,
                dataSyncId: parsed.dataSyncId
            )
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

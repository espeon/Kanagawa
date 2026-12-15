import Foundation
import Testing
@testable import KanagawaCore

@Test func appLogStoreCapsRingBufferRedactsSecretsAndExportsFile() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let logURL = tempDir.appendingPathComponent("test.log")
    let store = AppLogStore(maxEntries: 3, logFileURL: logURL)

    store.log("first event", level: .debug, category: "App")
    store.log("GET https://example.com/videoplayback?itag=251&pot=secret_token_123&range=0-1", level: .info, category: "Net")
    store.log("Authorization: SAPISIDHASH 1700000000_abcdef123456\nCookie: SID=abc; SAPISID=xyz", level: .warning, category: "Auth")
    store.log("final error", level: .error, category: "Audio")

    let entries = store.entries()
    #expect(entries.count == 3)
    #expect(entries[0].category == "Net")
    #expect(entries[0].message == "GET https://example.com/videoplayback?itag=251&pot=<redacted>&range=0-1")
    #expect(entries[1].message.contains("SAPISIDHASH <redacted>"))
    #expect(entries[1].message.contains("Cookie: <redacted>"))
    #expect(!entries[1].message.contains("abcdef123456"))
    #expect(!entries[1].message.contains("SAPISID=xyz"))

    let exportURL = try store.writeExportFile(header: "Test Header", minimumLevel: .warning)
    defer { try? FileManager.default.removeItem(at: exportURL) }
    let exported = try String(contentsOf: exportURL, encoding: .utf8)
    #expect(exported.contains("Test Header"))
    #expect(!exported.contains("[INFO]"))
    #expect(exported.contains("[WARNING] [Auth]"))
    #expect(exported.contains("[ERROR] [Audio] final error"))

    let authOnly = store.exportText(minimumLevel: .debug, category: "Auth")
    #expect(authOnly.contains("[Auth]"))
    #expect(!authOnly.contains("[Audio]"))
    #expect(!authOnly.contains("[Net]"))

    store.clear()
    #expect(store.entries().isEmpty)
}

import Foundation
import Testing
@testable import KanagawaCore

@Test func browserCookieImporterParsesRawCookieHeader() throws {
    let raw = "Cookie: VISITOR_INFO1_LIVE=xyz; SAPISID=abc123/def; __Secure-3PAPISID=secure999/ghi; SID=sidval"
    let session = try BrowserCookieImporter.parse(raw)
    #expect(session.cookies["SAPISID"] == "abc123/def")
    #expect(session.cookies["__Secure-3PAPISID"] == "secure999/ghi")
    #expect(session.cookies["SID"] == "sidval")
    #expect(session.sapisid == "secure999/ghi")
    #expect(session.dataSyncId == nil)
}

@Test func browserCookieImporterParsesCopyAsCURLWithPageIdAndBFlag() throws {
    let curlWithHeader = """
    curl 'https://music.youtube.com/youtubei/v1/browse' \\
      -H 'accept: */*' \\
      -H 'x-goog-pageid: 102938475601234' \\
      -H 'cookie: SID=s1; __Secure-3PAPISID=p3pid_value; SAPISID=sap_value' \\
      --compressed
    """
    let session = try BrowserCookieImporter.parse(curlWithHeader)
    #expect(session.cookies["SID"] == "s1")
    #expect(session.cookies["SAPISID"] == "sap_value")
    #expect(session.sapisid == "p3pid_value")
    #expect(session.dataSyncId == "102938475601234")

    let curlWithBFlag = """
    curl "https://music.youtube.com/youtubei/v1/account/account_menu" \\
      -b "SID=s2; SAPISID=sap_b_flag" \\
      -H "X-Goog-PageId: 99887766"
    """
    let sessionB = try BrowserCookieImporter.parse(curlWithBFlag)
    #expect(sessionB.cookies["SID"] == "s2")
    #expect(sessionB.sapisid == "sap_b_flag")
    #expect(sessionB.dataSyncId == "99887766")
}

@Test func browserCookieImporterParsesNetscapeCookiesTxtAndRejectsMissingSAPISID() throws {
    let cookiesTxt = """
    # Netscape HTTP Cookie File
    .example.com\tTRUE\t/\tTRUE\t0\tOTHER\tignored
    .youtube.com\tTRUE\t/\tTRUE\t1800000000\tSAPISID\tyt_sapisid
    .youtube.com\tTRUE\t/\tTRUE\t1800000000\tSID\tyt_sid
    """
    let session = try BrowserCookieImporter.parse(cookiesTxt)
    #expect(session.cookies["SAPISID"] == "yt_sapisid")
    #expect(session.cookies["SID"] == "yt_sid")
    #expect(session.cookies["OTHER"] == nil)
    #expect(session.sapisid == "yt_sapisid")

    #expect(throws: MusicBackendError.self) {
        _ = try BrowserCookieImporter.parse("SID=only_sid; VISITOR_INFO1_LIVE=v1")
    }
    #expect(throws: MusicBackendError.self) {
        _ = try BrowserCookieImporter.parse("   ")
    }
}

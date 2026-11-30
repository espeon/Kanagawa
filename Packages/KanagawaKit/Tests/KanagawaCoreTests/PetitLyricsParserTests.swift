import Foundation
import Testing
@testable import KanagawaCore

@Test func petitLyricsParsesWSYWordSyncedXML() {
    let wsy = """
    <wsy>
      <line>
        <word><starttime>1000</starttime><endtime>1500</endtime><wordstring>Ka</wordstring></word>
        <word><starttime>1500</starttime><endtime>2200</endtime><wordstring>na</wordstring></word>
        <word><starttime>2200</starttime><endtime>3000</endtime><wordstring>gawa</wordstring></word>
      </line>
    </wsy>
    """
    let b64 = Data(wsy.utf8).base64EncodedString()
    let xml = """
    <?xml version="1.0" encoding="UTF-8"?>
    <response>
      <songs>
        <song>
          <lyricsId>123</lyricsId>
          <duration>180000</duration>
          <lyricsType>3</lyricsType>
          <lyricsData>\(b64)</lyricsData>
        </song>
      </songs>
    </response>
    """

    let payload = PetitLyricsClient.parseResponseXML(Data(xml.utf8), expectedDuration: 180)
    #expect(payload?.isSynced == true)
    #expect(payload?.lines.count == 1)
    #expect(payload?.lines.first?.text == "Kanagawa")
    #expect(payload?.lines.first?.startTime == 1.0)
    #expect(payload?.lines.first?.endTime == 3.0)
    #expect(payload?.lines.first?.words.count == 3)
}

@Test func petitLyricsFallsBackToPlainTextPayload() {
    let plain = "Line one\nLine two"
    let b64 = Data(plain.utf8).base64EncodedString()
    let xml = """
    <response>
      <songs>
        <song>
          <lyricsId>456</lyricsId>
          <duration>200000</duration>
          <lyricsType>1</lyricsType>
          <lyricsData>\(b64)</lyricsData>
        </song>
      </songs>
    </response>
    """

    let payload = PetitLyricsClient.parseResponseXML(Data(xml.utf8))
    #expect(payload?.isSynced == false)
    #expect(payload?.plainText == plain)
    #expect(payload?.lines.count == 2)
}

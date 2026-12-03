import Foundation
import Testing
@testable import KanagawaCore

@Test func ttmlParserHandlesMultipartDuetSyllablesAndTimestamps() throws {
    let ttml = #"""
    <tt xmlns="http://www.w3.org/ns/ttml" xmlns:lrc="http://lrc.red/lyric-ttml-internal" xmlns:ttm="http://www.w3.org/ns/ttml#metadata" lrc:timing="Word" xml:lang="en">
      <head>
        <metadata>
          <ttm:agent type="person" xml:id="v1"/>
          <ttm:agent type="person" xml:id="v2"/>
          <ttm:agent type="group" xml:id="v3"/>
        </metadata>
      </head>
      <body dur="2:07.109">
        <div begin="4.816" end="18.808" lrc:songPart="Intro">
          <p begin="4.816" end="7.097" lrc:key="L1" ttm:agent="v1"><span begin="4.816" end="5.150">Okay,</span> <span begin="5.150" end="5.297">can</span> <span begin="5.297" end="5.429">I</span> <span begin="5.429" end="5.690">just,</span> <span begin="6.005" end="6.177">say</span> <span begin="6.177" end="6.356">some</span><span begin="6.356" end="6.534">thing</span> <span begin="6.643" end="6.870">cra</span><span begin="6.870" end="7.097">zy?</span></p>
          <p begin="7.682" end="8.715" lrc:key="L2" ttm:agent="v2"><span begin="7.682" end="7.935">I</span> <span begin="7.935" end="8.216">love</span> <span begin="8.216" end="8.715">crazy</span></p>
          <p begin="1:35.979" end="1:39.209" lrc:key="L43" ttm:agent="v1"><span begin="1:35.979" end="1:39.209">Door</span></p>
          <p begin="1:36.577" end="1:38.999" lrc:key="L44" ttm:agent="v2"><span begin="1:36.577" end="1:38.999">Door</span></p>
          <p begin="1:39.593" end="1:41.864" lrc:key="L45" ttm:agent="v3"><span begin="1:39.593" end="1:39.750">Life</span> <span begin="1:39.750" end="1:41.864">more</span></p>
        </div>
      </body>
    </tt>
    """#

    let payload = try #require(TTMLParser.parse(Data(ttml.utf8)))
    #expect(payload.isSynced)
    #expect(payload.lines.count == 5)

    let l1 = payload.lines[0]
    #expect(l1.id == "L1")
    #expect(l1.alignment == .leading)
    #expect(!l1.isBackground)
    #expect(l1.text == "Okay, can I just, say something crazy?")
    #expect(l1.words.map(\.text) == [
        "Okay, ", "can ", "I ", "just, ", "say ", "some", "thing ", "cra", "zy?"
    ])

    let l2 = payload.lines[1]
    #expect(l2.id == "L2")
    #expect(l2.alignment == .trailing)
    #expect(l2.words.map(\.text) == ["I ", "love ", "crazy"])

    let l43 = payload.lines[2]
    let l44 = payload.lines[3]
    #expect(l43.alignment == .leading)
    #expect(l44.alignment == .trailing)
    #expect(abs(l43.startTime - 95.979) < 0.001)
    #expect(abs(l44.startTime - 96.577) < 0.001)
    #expect(l44.startTime < l43.endTime) // Overlapping duet lines

    let l45 = payload.lines[4]
    #expect(l45.alignment == .leading) // group v3 maps to leading
}

@Test func ttmlParserExtractsBackgroundVocalsAndSingleVoiceAlignment() throws {
    let ttml = #"""
    <tt xmlns="http://www.w3.org/ns/ttml" xmlns:lrc="http://lrc.red/lyric-ttml-internal" xmlns:ttm="http://www.w3.org/ns/ttml#metadata" lrc:timing="Word" xml:lang="en">
      <head>
        <metadata>
          <ttm:agent type="person" xml:id="v1"/>
        </metadata>
      </head>
      <body>
        <div>
          <p begin="10.000" end="14.500" lrc:key="L1" ttm:agent="v1">
            <span begin="10.000" end="10.800">Hold</span> <span begin="10.800" end="12.000">on</span>
            <span ttm:role="x-bg" begin="12.100" end="14.400"><span begin="12.100" end="13.000">oh</span> <span begin="13.000" end="14.400">yeah</span></span>
          </p>
        </div>
      </body>
    </tt>
    """#

    let payload = try #require(TTMLParser.parse(Data(ttml.utf8)))
    #expect(payload.isSynced)
    #expect(payload.lines.count == 2)

    let main = payload.lines[0]
    let bg = payload.lines[1]

    #expect(main.text == "Hold on")
    #expect(!main.isBackground)
    #expect(main.alignment == .leading)
    #expect(abs(main.endTime - 12.0) < 0.001)

    #expect(bg.text == "(oh yeah)")
    #expect(bg.isBackground)
    #expect(bg.alignment == .leading)
    #expect(abs(bg.startTime - 12.1) < 0.001)
    #expect(abs(bg.endTime - 14.4) < 0.001)
    #expect(bg.words.map(\.text) == ["oh ", "yeah"])
}

@Test func lrcRedSelectBestHitMatchesDurationAndRejectsMismatches() throws {
    let soundtrack = LRCRedClient.SearchHit(
        isrc: "USWD11366375",
        title: "Love Is an Open Door (『アナと雪の女王』より)",
        artist: "Kristen Bell, Santino Fontana",
        album: "Frozen (Original Motion Picture Soundtrack)",
        year: 2013,
        duration: 125.147
    )
    let broadway = LRCRedClient.SearchHit(
        isrc: "USWD11887980",
        title: "Love Is an Open Door",
        artist: "Patti Murin, John Riddle",
        album: "Frozen: The Broadway Musical",
        year: 2018,
        duration: 190.013
    )
    let wrongArtist = LRCRedClient.SearchHit(
        isrc: "KRA382402004",
        title: "Love is an open Door",
        artist: "TAN",
        album: "TAN W SERIES",
        year: 2024,
        duration: 126.0
    )

    let track = Track(
        id: "yt_123",
        title: "Love Is an Open Door",
        artist: "Kristen Bell & Santino Fontana",
        duration: 125
    )

    let best = try #require(LRCRedClient.selectBestHit([wrongArtist, broadway, soundtrack], for: track))
    #expect(best.isrc == "USWD11366375")

    let unrelated = Track(id: "yt_999", title: "Let It Go", artist: "Idina Menzel", duration: 224)
    #expect(LRCRedClient.selectBestHit([soundtrack, broadway, wrongArtist], for: unrelated) == nil)
}

@Test func lyricLineDecodesLegacyJSONWithoutAlignmentOrBackgroundFields() throws {
    let json = #"{"id":"1","startTime":1.5,"endTime":3.0,"text":"Hello","words":[]}"#
    let decoded = try JSONDecoder().decode(LyricLine.self, from: Data(json.utf8))
    #expect(decoded.alignment == .leading)
    #expect(!decoded.isBackground)
}

@Test func lyricsPlusParserHandlesWordTimingDuetAndBackgroundVocals() throws {
    let json = #"""
    {
      "type": "Word",
      "metadata": {
        "source": "Apple Music",
        "agents": {
          "v1": { "type": "person" },
          "v2": { "type": "person" },
          "v3": { "type": "group" }
        }
      },
      "lyrics": [
        {
          "time": 10000,
          "duration": 3500,
          "text": "Hold on (oh yeah)",
          "element": { "key": "L1", "singer": "v1" },
          "syllabus": [
            { "time": 10000, "duration": 600, "text": "Hold ", "isBackground": false },
            { "time": 10600, "duration": 800, "text": "on", "isBackground": false },
            { "time": 11500, "duration": 900, "text": "oh ", "isBackground": true },
            { "time": 12400, "duration": 1100, "text": "yeah", "isBackground": true }
          ]
        },
        {
          "time": 14000,
          "duration": 2000,
          "text": "I'm here",
          "element": { "key": "L2", "singer": "v2" },
          "syllabus": [
            { "time": 14000, "duration": 900, "text": "I'm ", "isBackground": false },
            { "time": 14900, "duration": 1100, "text": "here", "isBackground": false }
          ]
        },
        {
          "time": 16500,
          "duration": 2000,
          "text": "Together",
          "element": { "key": "L3", "singer": "v3" },
          "syllabus": [
            { "time": 16500, "duration": 2000, "text": "Together", "isBackground": false }
          ]
        }
      ]
    }
    """#

    let payload = try #require(LyricsPlusClient.parseResponseJSON(Data(json.utf8)))
    #expect(payload.isSynced)
    #expect(payload.provider == "Apple Music")
    #expect(payload.lines.count == 4)

    let lead = payload.lines[0]
    let bg = payload.lines[1]
    let duet = payload.lines[2]
    let group = payload.lines[3]

    #expect(lead.id == "L1")
    #expect(lead.alignment == .leading)
    #expect(!lead.isBackground)
    #expect(lead.text == "Hold on")
    #expect(abs(lead.startTime - 10.0) < 0.001)
    #expect(abs(lead.endTime - 11.4) < 0.001)
    #expect(lead.words.map(\.text) == ["Hold ", "on"])

    #expect(bg.id == "L1_bg")
    #expect(bg.alignment == .leading)
    #expect(bg.isBackground)
    #expect(bg.text == "(oh yeah)")
    #expect(abs(bg.startTime - 11.5) < 0.001)
    #expect(abs(bg.endTime - 13.5) < 0.001)

    #expect(duet.id == "L2")
    #expect(duet.alignment == .trailing)

    #expect(group.id == "L3")
    #expect(group.alignment == .leading)
}

@Test func lrcRedHighConfidenceISRCValidatesFormatTitleArtistAndDuration() {
    let track = Track(
        id: "matsuri_yt",
        title: "まつり - Matsuri",
        artist: "藤井風 - Fujii Kaze",
        duration: 220
    )

    let exactHit = LRCRedClient.SearchHit(
        isrc: " jppo02200123 ",
        title: "まつり (Single Version)",
        artist: "藤井風",
        duration: 223.5
    )
    #expect(LRCRedClient.isHighConfidenceISRC(exactHit, for: track))

    let durationMismatch = LRCRedClient.SearchHit(
        isrc: "JPPO02200123",
        title: "まつり",
        artist: "藤井風",
        duration: 226.0
    )
    #expect(!LRCRedClient.isHighConfidenceISRC(durationMismatch, for: track))

    let invalidISRC = LRCRedClient.SearchHit(
        isrc: "INVALID123",
        title: "まつり",
        artist: "藤井風",
        duration: 220.0
    )
    #expect(!LRCRedClient.isHighConfidenceISRC(invalidISRC, for: track))

    let partialTitleHit = LRCRedClient.SearchHit(
        isrc: "JPPO02200123",
        title: "まつりばやし",
        artist: "藤井風",
        duration: 220.0
    )
    #expect(!LRCRedClient.isHighConfidenceISRC(partialTitleHit, for: track))
}

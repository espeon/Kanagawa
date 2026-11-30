import Testing
@testable import KanagawaCore

@Test func parsesStandardAndEnhancedLRC() {
    let lrc = """
    [ar:Artist]
    [00:12.50]First line
    [00:16.00]<00:16.00>Word <00:16.75>by <00:17.50>word
    """

    let lines = LRCParser.parse(lrc)
    #expect(lines.count == 2)
    #expect(lines[0].startTime == 12.5)
    #expect(lines[0].endTime == 16.0)
    #expect(lines[0].text == "First line")

    #expect(lines[1].startTime == 16.0)
    #expect(lines[1].words.count == 3)
    #expect(lines[1].words[1].text.trimmingCharacters(in: .whitespaces) == "by")
    #expect(lines[1].words[1].startTime == 16.75)
}

import Foundation
import Testing
@testable import KanagawaCore

private func makeDate(weekday: Int, hour: Int, calendar: Calendar = testCalendar) -> Date {
    // 2026-11-29 is a Sunday (weekday = 1)
    let sunday = calendar.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: hour))!
    let dayOffset = weekday - 1
    return calendar.date(byAdding: .day, value: dayOffset, to: sunday)!
}

private var testCalendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    return calendar
}

@Test func timeRangesMatchMorningAfternoonEveningAndLateNightWrap() {
    let calendar = testCalendar

    let morningStart = GreetingCatalog.candidates(for: makeDate(weekday: 4, hour: 6), calendar: calendar, hasName: true).map(\.text)
    let morningEnd = GreetingCatalog.candidates(for: makeDate(weekday: 4, hour: 11), calendar: calendar, hasName: true).map(\.text)
    #expect(morningStart.contains("Good morning, {name}."))
    #expect(morningStart.contains("Happy Wednesday, {name}."))
    #expect(!morningStart.contains("Hello, night owl"))
    #expect(morningEnd == morningStart)

    let afternoon = GreetingCatalog.candidates(for: makeDate(weekday: 4, hour: 12), calendar: calendar, hasName: true).map(\.text)
    let afternoonEnd = GreetingCatalog.candidates(for: makeDate(weekday: 4, hour: 16), calendar: calendar, hasName: true).map(\.text)
    #expect(afternoon == [
        "Good afternoon, {name}",
        "Hi {name}, how are you?",
        "What’s new, {name}?",
        "Back at it, {name}?"
    ])
    #expect(afternoonEnd == afternoon)

    let evening = GreetingCatalog.candidates(for: makeDate(weekday: 4, hour: 17), calendar: calendar, hasName: true).map(\.text)
    let eveningEnd = GreetingCatalog.candidates(for: makeDate(weekday: 4, hour: 20), calendar: calendar, hasName: true).map(\.text)
    #expect(evening == [
        "{name} returns!",
        "Good evening, {name}",
        "Evening, {name}",
        "How was your day, {name}?"
    ])
    #expect(eveningEnd == evening)

    for lateHour in [21, 23, 0, 5] {
        let lateNight = GreetingCatalog.candidates(for: makeDate(weekday: 4, hour: lateHour), calendar: calendar, hasName: true).map(\.text)
        #expect(lateNight == [
            "How’s it going, {name}?",
            "What’s on your mind tonight?",
            "Hello, night owl"
        ])
    }
}

@Test func weekdayFilteringMatchesSpecificMorningDays() {
    let calendar = testCalendar

    let friday = GreetingCatalog.candidates(for: makeDate(weekday: 6, hour: 9), calendar: calendar, hasName: true).map(\.text)
    #expect(friday.contains("Happy Friday, {name}."))
    #expect(!friday.contains("Happy Monday, {name}."))
    #expect(!friday.contains("It's the weekend, {name}."))

    let saturday = GreetingCatalog.candidates(for: makeDate(weekday: 7, hour: 9), calendar: calendar, hasName: true).map(\.text)
    #expect(saturday.contains("It's the weekend, {name}."))
    #expect(saturday.contains("What’s on your mind, {name}?"))
    #expect(saturday.contains("Happy Saturday, {name}."))
    #expect(!saturday.contains("Happy Sunday, {name}."))

    let sunday = GreetingCatalog.candidates(for: makeDate(weekday: 1, hour: 9), calendar: calendar, hasName: true).map(\.text)
    #expect(sunday.contains("It's the weekend, {name}."))
    #expect(sunday.contains("What’s on your mind, {name}?"))
    #expect(sunday.contains("Happy Sunday, {name}."))
    #expect(!sunday.contains("Happy Saturday, {name}."))

    let wednesday = GreetingCatalog.candidates(for: makeDate(weekday: 4, hour: 9), calendar: calendar, hasName: true).map(\.text)
    #expect(!wednesday.contains("Happy Monday, {name}."))
    #expect(!wednesday.contains("Happy Friday, {name}."))
    #expect(!wednesday.contains("It's the weekend, {name}."))
}

@Test func nameRenderingUsesFirstNameAndDropsPlaceholderWhenSignedOut() {
    let calendar = testCalendar
    let afternoon = makeDate(weekday: 4, hour: 14)

    let hiTemplate = GreetingTemplate(text: "Hi {name}, how are you?", startHour: 12, endHour: 17)
    #expect(GreetingCatalog.render(hiTemplate, firstName: "Natalie") == "Hi Natalie, how are you?")

    let renderedSignedIn = GreetingCatalog.greeting(for: afternoon, accountName: "Natalie Smith", seed: 1, calendar: calendar)
    #expect(renderedSignedIn == "Hi Natalie, how are you?")

    for weekday in 1...7 {
        for hour in 0...23 {
            let date = makeDate(weekday: weekday, hour: hour)
            let pool = GreetingCatalog.candidates(for: date, calendar: calendar, hasName: false)
            #expect(!pool.isEmpty)
            for seed in 0..<UInt64(pool.count) {
                let text = GreetingCatalog.greeting(for: date, accountName: nil, seed: seed, calendar: calendar)
                #expect(!text.contains("{name}"))
                #expect(!text.isEmpty)
            }
            let blankText = GreetingCatalog.greeting(for: date, accountName: "   ", seed: 0, calendar: calendar)
            #expect(!blankText.contains("{name}"))
        }
    }
}

@Test func seedDeterministicallySelectsAcrossPool() {
    let calendar = testCalendar
    let date = makeDate(weekday: 4, hour: 18) // Evening: 4 templates
    let results = (0..<UInt64(4)).map {
        GreetingCatalog.greeting(for: date, accountName: "Kai", seed: $0, calendar: calendar)
    }
    #expect(results == [
        "Kai returns!",
        "Good evening, Kai",
        "Evening, Kai",
        "How was your day, Kai?"
    ])
    #expect(GreetingCatalog.greeting(for: date, accountName: "Kai", seed: 4, calendar: calendar) == "Kai returns!")
}

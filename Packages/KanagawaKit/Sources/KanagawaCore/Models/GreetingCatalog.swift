import Foundation

public struct GreetingTemplate: Sendable, Hashable {
    public let text: String
    public let weekdays: Set<Int>
    public let startHour: Int
    public let endHour: Int

    public init(text: String, weekdays: Set<Int> = [], startHour: Int, endHour: Int) {
        self.text = text
        self.weekdays = weekdays
        self.startHour = startHour
        self.endHour = endHour
    }

    public func matches(hour: Int, weekday: Int) -> Bool {
        guard weekdays.isEmpty || weekdays.contains(weekday) else {
            return false
        }
        if startHour < endHour {
            return hour >= startHour && hour < endHour
        }
        return hour >= startHour || hour < endHour
    }
}

public enum GreetingCatalog {
    public static let all: [GreetingTemplate] = [
        // Morning [6, 12]
        GreetingTemplate(text: "Good morning, {name}.", startHour: 6, endHour: 12),
        GreetingTemplate(text: "Welcome, {name}.", startHour: 6, endHour: 12),
        GreetingTemplate(text: "Hey there, {name}.", startHour: 6, endHour: 12),
        GreetingTemplate(text: "Happy Monday, {name}.", weekdays: [2], startHour: 6, endHour: 12),
        GreetingTemplate(text: "Happy Tuesday, {name}.", weekdays: [3], startHour: 6, endHour: 12),
        GreetingTemplate(text: "Happy Wednesday, {name}.", weekdays: [4], startHour: 6, endHour: 12),
        GreetingTemplate(text: "Happy Thursday, {name}.", weekdays: [5], startHour: 6, endHour: 12),
        GreetingTemplate(text: "Happy Friday, {name}.", weekdays: [6], startHour: 6, endHour: 12),
        GreetingTemplate(text: "It's the weekend, {name}.", weekdays: [1, 7], startHour: 6, endHour: 12),
        GreetingTemplate(text: "Happy Saturday, {name}.", weekdays: [7], startHour: 6, endHour: 12),
        GreetingTemplate(text: "What’s on your mind, {name}?", weekdays: [1, 7], startHour: 6, endHour: 12),
        GreetingTemplate(text: "Happy Sunday, {name}.", weekdays: [1], startHour: 6, endHour: 12),

        // Afternoon [12, 17]
        GreetingTemplate(text: "Good afternoon, {name}", startHour: 12, endHour: 17),
        GreetingTemplate(text: "Hi {name}, how are you?", startHour: 12, endHour: 17),
        GreetingTemplate(text: "What’s new, {name}?", startHour: 12, endHour: 17),
        GreetingTemplate(text: "Back at it, {name}?", startHour: 12, endHour: 17),

        // Evening [17, 21]
        GreetingTemplate(text: "{name} returns!", startHour: 17, endHour: 21),
        GreetingTemplate(text: "Good evening, {name}", startHour: 17, endHour: 21),
        GreetingTemplate(text: "Evening, {name}", startHour: 17, endHour: 21),
        GreetingTemplate(text: "How was your day, {name}?", startHour: 17, endHour: 21),

        // Late night [21, 6]
        GreetingTemplate(text: "How’s it going, {name}?", startHour: 21, endHour: 6),
        GreetingTemplate(text: "What’s on your mind tonight?", startHour: 21, endHour: 6),
        GreetingTemplate(text: "Hello, night owl", startHour: 21, endHour: 6)
    ]

    public static func candidates(
        for date: Date = Date(),
        calendar: Calendar = .current,
        hasName: Bool
    ) -> [GreetingTemplate] {
        let hour = calendar.component(.hour, from: date)
        let weekday = calendar.component(.weekday, from: date)

        return all.filter { template in
            guard template.matches(hour: hour, weekday: weekday) else {
                return false
            }
            if !hasName && template.text.contains("{name}") && !template.text.contains(", {name}") {
                return false
            }
            return true
        }
    }

    public static func render(_ template: GreetingTemplate, firstName: String?) -> String {
        if let firstName, !firstName.isEmpty {
            return template.text.replacingOccurrences(of: "{name}", with: firstName)
        }
        return template.text
            .replacingOccurrences(of: ", {name}", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func greeting(
        for date: Date = Date(),
        accountName: String?,
        seed: UInt64,
        calendar: Calendar = .current
    ) -> String {
        let firstName = accountName?
            .split(whereSeparator: \.isWhitespace)
            .first
            .map(String.init)
            .flatMap { $0.isEmpty ? nil : $0 }

        let pool = candidates(for: date, calendar: calendar, hasName: firstName != nil)
        guard !pool.isEmpty else {
            return "Welcome"
        }

        let index = Int(seed % UInt64(pool.count))
        return render(pool[index], firstName: firstName)
    }
}

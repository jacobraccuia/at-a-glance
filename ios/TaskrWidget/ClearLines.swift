import Foundation

/// Short lines for an empty Today widget. Finished means the day had tasks and they are done.
/// Only plain, sensible lines live here. The line changes every few hours, not every few minutes.
enum ClearLines {
    /// How long one line stays up.
    static let hoursPerLine = 4

    static let finished = [
        "All finished",
        "Nice work",
        "You did it",
        "That's a wrap",
        "Well done",
        "Clean finish",
        "Proud of you",
        "You cleared it",
        "Today is done",
        "That felt good",
        "You made it",
        "Lovely work",
        "Rest easy",
    ]

    static let open = [
        "Nothing pressing",
        "Nothing due today",
        "A clear day",
        "All clear",
        "No rush",
        "Room to breathe",
        "Easy does it",
        "Take it slow",
        "A free day",
        "A quiet day",
        "Enjoy the quiet",
        "Take a breath",
        "A good pause",
        "Nothing on today",
        "Open day",
        "Go enjoy it",
        "Unhurried",
        "Rest a minute",
        "A gentle day",
        "Today has room",
    ]

    static func line(finished: Bool, at date: Date) -> String {
        let pool = finished ? Self.finished : open
        let slot = Int(date.timeIntervalSince1970 / Double(hoursPerLine * 60 * 60))
        let index = ((slot % pool.count) + pool.count) % pool.count
        return pool[index]
    }
}

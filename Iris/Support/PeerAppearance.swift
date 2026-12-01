import Foundation

/// How a Mac is drawn: initials and a stable avatar hue. Pure, so it is
/// tested in the hostless test target.
enum PeerAppearance {

    /// Up to two initials: "John's MacBook Pro" → "JM", "ana" → "A".
    static func initials(_ name: String) -> String {
        let words = name.split(whereSeparator: { $0.isWhitespace })
        let letters = words.compactMap { word in word.first { $0.isLetter || $0.isNumber } }
        if letters.isEmpty {
            return name.trimmingCharacters(in: .whitespaces).first.map { String($0) } ?? "?"
        }
        return String(letters.prefix(2)).uppercased()
    }

    /// A hue in 0..<1 from a stable key (the device ID). FNV-1a, because
    /// `hashValue` changes on every launch.
    static func hue(for key: String) -> Double {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return Double(hash % 360) / 360
    }
}

/// Where day headers go and how consecutive messages group into runs.
/// Pure, so it is tested in the hostless test target.
enum ChatLayout {
    struct Entry: Equatable {
        let senderID: String
        let timestamp: Date
        var isSystem = false
    }

    struct Row: Equatable {
        /// Start of the day to show a header for, before this row.
        var dayHeader: Date?
        /// First message of a run from one sender (name, extra space).
        var startsRun: Bool
        /// Last message of a run (time and status underneath).
        var endsRun: Bool
    }

    /// Messages more than this far apart start a new run.
    static let runGap: TimeInterval = 5 * 60

    static func rows(_ entries: [Entry], calendar: Calendar = .current) -> [Row] {
        var headers: [Date?] = []
        var lastDay: Date?
        for entry in entries {
            let day = calendar.startOfDay(for: entry.timestamp)
            // Messages are in Lamport order, so a clock that is behind can
            // go back a day; only ever move the header forward.
            if lastDay == nil || day > lastDay! {
                headers.append(day)
                lastDay = day
            } else {
                headers.append(nil)
            }
        }
        func breaks(_ index: Int) -> Bool {
            guard index > 0 else { return true }
            let previous = entries[index - 1], current = entries[index]
            return headers[index] != nil || previous.isSystem || current.isSystem
                || previous.senderID != current.senderID
                || current.timestamp.timeIntervalSince(previous.timestamp) > runGap
        }
        return entries.indices.map { index in
            Row(dayHeader: headers[index],
                startsRun: breaks(index),
                endsRun: index == entries.count - 1 || breaks(index + 1))
        }
    }
}

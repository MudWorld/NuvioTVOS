import Foundation

/// Texts of the friends list: when someone was last seen, what runs there, error messages.
enum FriendsText {
    enum Day: Equatable { case today, yesterday, earlier }

    /// By the calendar, not by hours: 23:50 is "yesterday" ten minutes later.
    static func day(of at: Date, now: Date, calendar: Calendar = .current) -> Day {
        // A clock that runs a little ahead must not produce a date.
        if at > now || calendar.isDate(at, inSameDayAs: now) { return .today }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(at, inSameDayAs: yesterday) { return .yesterday }
        return .earlier
    }

    static func clock(_ at: Date, calendar: Calendar = .current, locale: Locale? = nil) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale ?? AppLocaleManager.shared.locale
        formatter.timeZone = calendar.timeZone
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: at)
    }

    /// Day and month, with the year only when it is not the current one.
    static func shortDate(_ at: Date, now: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: at)
        let day = String(format: "%02d", parts.day ?? 0)
        let month = String(format: "%02d", parts.month ?? 0)
        if parts.year == calendar.component(.year, from: now) {
            return L10n.format("friends_date", fallback: "%2$s/%1$s", day, month)
        }
        return L10n.format("friends_date_year", fallback: "%2$s/%1$s/%3$s", day, month, String(parts.year ?? 0))
    }

    /// "Zuletzt heute um 18:30", "Zuletzt gestern um 21:04" or "Zuletzt am 12.12. um 20:15".
    static func lastSeen(_ atMs: Int64, nowMs: Int64, calendar: Calendar = .current, locale: Locale? = nil) -> String {
        let at = date(atMs), now = date(nowMs)
        let clock = clock(at, calendar: calendar, locale: locale)
        switch day(of: at, now: now, calendar: calendar) {
        case .today: return L10n.format("friends_seen_today", fallback: "Last seen today at %1$s", clock)
        case .yesterday: return L10n.format("friends_seen_yesterday", fallback: "Last seen yesterday at %1$s", clock)
        case .earlier:
            return L10n.format("friends_seen_date", fallback: "Last seen %1$s at %2$s",
                               shortDate(at, now: now, calendar: calendar), clock)
        }
    }

    /// "Heute um 18:30", "Gestern um 18:30" or "12.12. um 18:30".
    static func moment(_ atMs: Int64, nowMs: Int64, calendar: Calendar = .current, locale: Locale? = nil) -> String {
        let at = date(atMs), now = date(nowMs)
        let clock = clock(at, calendar: calendar, locale: locale)
        switch day(of: at, now: now, calendar: calendar) {
        case .today: return L10n.format("friends_at_today", fallback: "Today at %1$s", clock)
        case .yesterday: return L10n.format("friends_at_yesterday", fallback: "Yesterday at %1$s", clock)
        case .earlier:
            return L10n.format("friends_at_date", fallback: "%1$s at %2$s",
                               shortDate(at, now: now, calendar: calendar), clock)
        }
    }

    /// "Dune" or "Dark · S1 F2".
    static func label(_ media: FriendMedia) -> String {
        guard let season = media.season, let episode = media.episode else { return media.title }
        return media.title + " · " + L10n.format("friends_episode", fallback: "S%1$d E%2$d", season, episode)
    }

    static func status(_ friend: Friend, nowMs: Int64, calendar: Calendar = .current, locale: Locale? = nil) -> String {
        if let activity = friend.activity {
            let title = label(activity.media)
            return activity.paused ? L10n.format("friends_status_paused", fallback: "%1$s (paused)", title) : title
        }
        if friend.isOnline { return L10n.string("friends_group_online", fallback: "Online") }
        guard let seen = friend.lastSeenMs else { return L10n.string("friends_group_offline", fallback: "Offline") }
        return lastSeen(seen, nowMs: nowMs, calendar: calendar, locale: locale)
    }

    static func lastWatched(_ last: FriendLastWatched) -> String {
        L10n.format("friends_last_watched", fallback: "Last watched: %1$s", label(last.media))
    }

    static func watchTime(minutes: Int) -> String {
        minutes < 60
            ? L10n.format("friends_minutes", fallback: "%1$d min", minutes)
            : L10n.format("friends_hours_minutes", fallback: "%1$d h %2$d min", minutes / 60, minutes % 60)
    }

    private static func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: Double(ms) / 1000) }
}

enum FriendsError: Error, Equatable {
    case notFound, isSelf, alreadyFriends, tooMany, rateLimited, notFriends, notWatching, cannotAnswer, notMember, network

    init?(code: String?) {
        guard let code else { return nil }
        switch code {
        case "not_found": self = .notFound
        case "self": self = .isSelf
        case "already_friends": self = .alreadyFriends
        case "too_many": self = .tooMany
        case "rate_limited": self = .rateLimited
        case "not_friends": self = .notFriends
        case "not_watching": self = .notWatching
        case "cannot_answer": self = .cannotAnswer
        case "not_member": self = .notMember
        default: self = .network
        }
    }

    var message: String {
        switch self {
        case .notFound: return L10n.string("friends_error_not_found", fallback: "There is no such username")
        case .isSelf: return L10n.string("friends_error_self", fallback: "That is you")
        case .alreadyFriends: return L10n.string("friends_error_already", fallback: "You are already friends")
        case .tooMany: return L10n.string("friends_error_too_many", fallback: "The list is full")
        case .rateLimited:
            return L10n.string("friends_error_rate_limited", fallback: "Too many attempts. Please wait a moment.")
        case .notFriends: return L10n.string("friends_error_not_friends", fallback: "You are not friends anymore")
        case .notWatching:
            return L10n.string("friends_error_not_watching", fallback: "Nothing is playing there anymore")
        case .cannotAnswer:
            return L10n.string("friends_error_cannot_answer", fallback: "Watching along is not possible on that device yet")
        case .notMember: return L10n.string("friends_error_no_party", fallback: "No watch party is running")
        case .network: return L10n.string("friends_error_network", fallback: "No connection to the server")
        }
    }
}

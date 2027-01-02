import Foundation
import Observation

/// Something told to everyone by who looks after Ski Apex: a title and a few lines, in Italian
/// and, when it was written so, in English too.
struct Announcement: Codable, Identifiable, Hashable {
    let id: String
    /// When it was made, in milliseconds since 1970, as the server says it.
    let at: Double
    let title: String
    let text: String
    var titleEn: String? = nil
    var textEn: String? = nil
    /// Told only to who looks after Ski Apex: whether a notification went with it, how many
    /// iPhones Apple took it for so far, and whether it is still going out.
    var notified: Bool? = nil
    var sent: Int? = nil
    var pending: Bool? = nil

    var date: Date { Date(timeIntervalSince1970: at / 1000) }

    /// Its title and its words as this app shows them: in English when the app is in English
    /// and it was written in English too, in Italian for everyone else.
    func words(english: Bool = Announcements.english) -> (title: String, text: String) {
        if english, let titleEn, let textEn, !titleEn.isEmpty, !textEn.isEmpty { return (titleEn, textEn) }
        return (title, text)
    }

    /// Some words with the addresses in them made into links: an announcement may say where to
    /// read more, and that is to be touched, not copied by hand.
    static func linked(_ words: String) -> AttributedString {
        var out = AttributedString(words)
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return out }
        for match in detector.matches(in: words, range: NSRange(words.startIndex..., in: words)) {
            // Only what opens a page: not a phone number, nor an address to write to.
            guard let url = match.url, url.scheme == "https" || url.scheme == "http",
                  let range = Range(match.range, in: words),
                  let from = AttributedString.Index(range.lowerBound, within: out),
                  let to = AttributedString.Index(range.upperBound, within: out) else { continue }
            out[from..<to].link = url
        }
        return out
    }
}

/// An announcement as it is being written, by who looks after Ski Apex.
struct AnnouncementDraft {
    var title = ""
    var text = ""
    var titleEn = ""
    var textEn = ""

    /// Some words as they go: without the room before and after them.
    static func clean(_ words: String) -> String { words.trimmingCharacters(in: .whitespacesAndNewlines) }

    var cleanTitle: String { Self.clean(title) }
    var cleanText: String { Self.clean(text) }
    var cleanTitleEn: String { Self.clean(titleEn) }
    var cleanTextEn: String { Self.clean(textEn) }

    /// Whether it can be sent: a title and some words, within what the server takes; in English
    /// both or neither.
    var fits: Bool {
        let title = cleanTitle, text = cleanText, titleEn = cleanTitleEn, textEn = cleanTextEn
        return !title.isEmpty && !text.isEmpty
            && title.utf16.count <= Announcements.maxTitle && text.utf16.count <= Announcements.maxText
            && titleEn.isEmpty == textEn.isEmpty
            && titleEn.utf16.count <= Announcements.maxTitle && textEn.utf16.count <= Announcements.maxText
    }

    /// As it will be read: in Italian and, when it is written in English too, in English under it.
    var shown: [Announcement] {
        let now = Date().timeIntervalSince1970 * 1000
        var out = [Announcement(id: "draft-it", at: now, title: cleanTitle, text: cleanText)]
        if !cleanTitleEn.isEmpty { out.append(Announcement(id: "draft-en", at: now, title: cleanTitleEn, text: cleanTextEn)) }
        return out
    }
}

/// The announcements on this iPhone: the last ones the server gave, kept to be read where there
/// is no signal, and which of them are new. The app asks when it opens and when it comes back,
/// without saying who is asking. What is new is shown once, over the screen (`SheetRoot`); all
/// of them stay in Settings. New is what was told since the last one seen; to an app that
/// never asked before, what was told since it was put on this iPhone: so an app updated a week
/// after an announcement still shows it, and one installed today is not shown what others were
/// told before.
@Observable final class Announcements {
    /// The last ones the server gave, the newest first.
    private(set) var all: [Announcement] = []
    /// When the newest one seen was made: what was made after it is new. nil until the server
    /// answered once; it starts then from when the app was put on this iPhone (`since`).
    private(set) var seenUntil: Double?
    /// The one whose notification was touched: shown, seen already or not.
    private(set) var wanted: String?
    /// Goes up each time the app opens or comes back: what is new may be shown then.
    private(set) var wakes = 0

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let server: URL
    @ObservationIgnored private let demo: Bool
    /// When the app was put on this iPhone: what was told before is not news here.
    @ObservationIgnored private let since: Date
    /// When the server was last asked.
    @ObservationIgnored private var asked: Date?

    private static let listKey = "announcements"
    private static let seenKey = "announcementsSeen"
    /// The server is not asked again sooner than this, unless something says there is news.
    static let pause: TimeInterval = 15 * 60
    /// One made longer ago than this is not put over the screen any more: it is in Settings.
    static let freshFor: TimeInterval = 30 * 86_400
    /// How long a title and the words may be, counted as the server counts them (`utf16`: a
    /// sign like a face is two).
    static let maxTitle = 80
    static let maxText = 1500

    /// Whether the app is in English on this iPhone. It is in Italian in every other language.
    static var english: Bool { Bundle.main.preferredLocalizations.first == "en" }

    /// When the app was put on this iPhone: when the folder of its documents was made, which
    /// an update leaves as it is. Now, where that cannot be read.
    static var installed: Date {
        guard let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
              let made = (try? FileManager.default.attributesOfItem(atPath: folder.path))?[.creationDate] as? Date else { return Date() }
        return made
    }

    init(defaults: UserDefaults = .standard, server: URL = Server.base, demo: Bool = false, since: Date = Announcements.installed) {
        self.defaults = defaults
        self.server = server
        self.demo = demo
        self.since = since
        if demo {
            all = Self.demoList
            seenUntil = all.first?.at
            // For the picture of one shown over the screen.
            if Demo.screen == "announcement" { wanted = all.first?.id }
            return
        }
        if let data = defaults.data(forKey: Self.listKey), let kept = try? JSONDecoder().decode([Announcement].self, from: data) {
            all = kept
        }
        seenUntil = defaults.object(forKey: Self.seenKey) as? Double
    }

    /// The ones to put over the screen: made after the last one seen, and not so long ago that
    /// they are about nothing any more; and the one whose notification was touched. The newest first.
    var fresh: [Announcement] { Self.fresh(all, seenUntil: seenUntil, wanted: wanted, now: Date()) }

    static func fresh(_ all: [Announcement], seenUntil: Double?, wanted: String?, now: Date) -> [Announcement] {
        let oldest = (now.timeIntervalSince1970 - freshFor) * 1000
        return all.filter { one in
            if one.id == wanted { return true }
            guard let seenUntil else { return false }
            return one.at > seenUntil && one.at >= oldest
        }
    }

    /// The app opened, or came back: the server is asked, and what is new may be shown.
    @MainActor func wake() {
        wakes += 1
        Task { await refresh() }
    }

    /// Asks the server for the announcements, without an account: not more often than every
    /// quarter of an hour, unless `now` (the notification of one just came). Without an account
    /// it is one of the things the app asks by itself, and is not asked when those are turned
    /// off (`Server.mayAsk`); `byHand`, when their page is opened, it is asked all the same, and now.
    @MainActor func refresh(now: Bool = false, byHand: Bool = false) async {
        guard !demo, byHand || Server.mayAsk || Shared.social.signedIn else { return }
        if !now, !byHand, let asked, Date().timeIntervalSince(asked) < Self.pause { return }
        var request = URLRequest(url: server.appendingPathComponent("v1/announcements"), timeoutInterval: 15)
        request.setValue("SkiApex iOS app", forHTTPHeaderField: "User-Agent")
        let before = asked, mine = Date()
        asked = mine
        struct Answer: Decodable { let announcements: [Announcement] }
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let answer = try? JSONDecoder().decode(Answer.self, from: data) else {
            // Not heard: as if it had not been asked, so that it is asked again soon. Unless
            // it was asked once more meanwhile, which has its own say.
            if asked == mine { asked = before }
            return
        }
        take(answer.announcements)
    }

    /// What the server gave: kept. The first time, new is what was told since the app is on
    /// this iPhone.
    func take(_ list: [Announcement]) {
        // Only what everyone is told: what who looks after Ski Apex also hears is not kept here.
        all = list.sorted { $0.at > $1.at }.map {
            Announcement(id: $0.id, at: $0.at, title: $0.title, text: $0.text, titleEn: $0.titleEn, textEn: $0.textEn)
        }
        if seenUntil == nil { see(until: since.timeIntervalSince1970 * 1000) }
        // The one asked for was taken back: there is nothing to show.
        if let wanted, !all.contains(where: { $0.id == wanted }) { self.wanted = nil }
        if let data = try? JSONEncoder().encode(all) { defaults.set(data, forKey: Self.listKey) }
    }

    /// These were on the screen: nothing made until the newest of them is new any more.
    func seen(_ shown: [Announcement]) {
        wanted = nil
        if let newest = shown.map(\.at).max(), newest > (seenUntil ?? 0) { see(until: newest) }
    }

    /// The notification of one was touched: it is shown as soon as it is here, and the server
    /// is asked for it at once.
    @MainActor func want(_ id: String) {
        wanted = id
        Task { await refresh(now: true) }
    }

    private func see(until at: Double) {
        seenUntil = at
        if !demo { defaults.set(at, forKey: Self.seenKey) }
    }

    /// For the pictures: two made-up ones, as who looks after Ski Apex sees them.
    static var demoList: [Announcement] {
        let now = Date().timeIntervalSince1970 * 1000
        return [
            Announcement(id: "1", at: now - 40 * 60_000, title: "Arrivano gli annunci",
                         text: "Da oggi, quando c'è qualcosa da dire a tutti lo trovi qui: una novità, un avviso, un problema al server.\n\nBuona neve a tutti!",
                         titleEn: "Announcements are here",
                         textEn: "From today, when there is something to tell everyone you find it here: something new, a notice, a problem with the server.\n\nGood snow to everyone!",
                         notified: true, sent: 128, pending: true),
            Announcement(id: "2", at: now - 6 * 86_400_000, title: "Server più veloce",
                         text: "Le piste e gli impianti ora si caricano prima, anche quando i server delle mappe sono pieni.",
                         titleEn: "A faster server", textEn: "Pistes and lifts now load sooner, also when the map servers are full.",
                         notified: true, sent: 131),
        ]
    }
}

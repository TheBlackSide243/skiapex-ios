import XCTest
@testable import SkiApex

/// The announcements: what who looks after Ski Apex tells everyone, which of them are new on
/// this iPhone, and how they are written and taken back (1.1.0).
final class AnnouncementTests: XCTestCase {
    /// The server, played: what it would answer to each thing the app asks here, and what the
    /// app sent with it.
    private final class FakeServer: URLProtocol {
        static var host: String?
        private static let lock = NSLock()
        private static var askedSoFar: [(key: String, body: [String: Any])] = []
        private static var listNow: [Announcement] = []
        private static var brokenNow = false

        /// What was asked, as "POST /v1/announcements".
        static var asked: [String] { lock.withLock { askedSoFar.map { $0.key } } }
        /// What was sent the last time this was asked.
        static func sent(with key: String) -> [String: Any]? { lock.withLock { askedSoFar.last { $0.key == key }?.body } }
        /// The announcements there are.
        static var list: [Announcement] {
            get { lock.withLock { listNow } }
            set { lock.withLock { listNow = newValue } }
        }
        /// True to play a server that answers with an error.
        static var broken: Bool {
            get { lock.withLock { brokenNow } }
            set { lock.withLock { brokenNow = newValue } }
        }
        static func reset() {
            lock.withLock {
                askedSoFar = []
                listNow = []
                brokenNow = false
            }
        }

        private static func answer(to key: String, body: [String: Any]) -> String {
            let announcements = (try? JSONEncoder().encode(list)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
            switch key {
            case "POST /v1/sessions": return #"{"token":"t","account":{"id":"me","name":"Prova"}}"#
            case "GET /v1/announcements", "POST /v1/announcements": return "{\"ok\":true,\"announcements\":\(announcements)}"
            case "DELETE /v1/announcements/001798761600000-ABC234": return #"{"ok":true,"announcements":[]}"#
            case "PUT /v1/me/announcements":
                let choice = body["notify"] as? Bool == false ? #","announcements":false"# : ""
                return "{\"id\":\"me\",\"name\":\"Prova\",\"photo\":0,\"kind\":\"password\",\"devices\":1\(choice)}"
            case "PUT /v1/me/device": return #"{"ok":true,"push":true}"#
            default: return "{}"
            }
        }

        /// What a request carries: by the time it gets here it is a stream, not the bytes.
        private static func body(of request: URLRequest) -> [String: Any] {
            var data = request.httpBody ?? Data()
            if data.isEmpty, let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var buffer = [UInt8](repeating: 0, count: 4096)
                while stream.hasBytesAvailable {
                    let read = stream.read(&buffer, maxLength: buffer.count)
                    if read <= 0 { break }
                    data.append(buffer, count: read)
                }
            }
            return ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any]) ?? [:]
        }

        override class func canInit(with request: URLRequest) -> Bool { host != nil && request.url?.host == host }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            let key = "\(request.httpMethod ?? "GET") \(request.url?.path ?? "")"
            let body = Self.body(of: request)
            Self.lock.withLock { Self.askedSoFar.append((key, body)) }
            guard let url = request.url,
                  let response = HTTPURLResponse(url: url, statusCode: Self.broken ? 500 : 200, httpVersion: nil,
                                                 headerFields: ["Content-Type": "application/json"]) else { return }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(Self.answer(to: key, body: body).utf8))
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }

    /// Settings of its own for each test: nothing is left on the device, nothing is read from it.
    private var suite = ""
    private var defaults: UserDefaults!
    /// A server of its own too: what the app asks the real one while the tests run is not counted here.
    private let place = URL(string: "https://announcements.test")!

    override func setUp() {
        super.setUp()
        suite = "announcement-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        defaults = nil
        super.tearDown()
    }

    /// One made so many days ago.
    private func one(_ id: String, daysAgo: Double, title: String = "Titolo") -> Announcement {
        Announcement(id: id, at: (Date().timeIntervalSince1970 - daysAgo * 86_400) * 1000, title: title, text: "Testo.")
    }

    // MARK: What is new

    /// New is what was made after the last one seen, and not so long ago that it is about
    /// nothing any more; and the one whose notification was touched, whatever it is.
    func testWhatIsNewIsWhatCameAfterTheLastOneSeen() {
        let now = Date()
        let all = [one("c", daysAgo: 1), one("b", daysAgo: 10), one("a", daysAgo: 45)]
        XCTAssertEqual(Announcements.fresh(all, seenUntil: nil, wanted: nil, now: now), [], "never asked: nothing is new")
        XCTAssertEqual(Announcements.fresh(all, seenUntil: all[1].at, wanted: nil, now: now).map(\.id), ["c"])
        XCTAssertEqual(Announcements.fresh(all, seenUntil: all[0].at, wanted: nil, now: now), [])
        // One of a month and a half ago, never seen, is not put over the screen: it is in Settings.
        XCTAssertEqual(Announcements.fresh(all, seenUntil: 0, wanted: nil, now: now).map(\.id), ["c", "b"])
        // Its notification touched: shown, seen already or old.
        XCTAssertEqual(Announcements.fresh(all, seenUntil: all[0].at, wanted: "a", now: now).map(\.id), ["a"])
        XCTAssertEqual(Announcements.fresh(all, seenUntil: nil, wanted: "b", now: now).map(\.id), ["b"])
        XCTAssertEqual(Announcements.fresh(all, seenUntil: all[1].at, wanted: "gone", now: now).map(\.id), ["c"])
    }

    /// What was told before the app was on this iPhone is kept to be read, not shown as new.
    /// What comes after is new until it was on the screen, and that is remembered the next
    /// time the app opens.
    func testTheFirstAnswerIsNotNewsAndWhatComesAfterIsNewOnce() {
        let news = Announcements(defaults: defaults, since: Date(timeIntervalSinceNow: -86_400))
        XCTAssertEqual(news.all, [])
        XCTAssertNil(news.seenUntil)
        // As who looks after Ski Apex hears them: what only they are told is not kept here.
        var heard = one("b", daysAgo: 2)
        heard.notified = true
        heard.sent = 12
        news.take([one("a", daysAgo: 5), heard])
        XCTAssertEqual(news.all.map(\.id), ["b", "a"], "the newest first")
        XCTAssertNil(news.all[0].sent)
        XCTAssertNil(news.all[0].notified)
        XCTAssertEqual(news.fresh, [])

        let new = one("c", daysAgo: 0.01)
        news.take([new, heard, one("a", daysAgo: 5)])
        XCTAssertEqual(news.fresh.map(\.id), ["c"])
        news.seen(news.fresh)
        XCTAssertEqual(news.fresh, [])
        XCTAssertEqual(news.seenUntil, new.at)
        // Seeing an older one again does not make the newer ones new.
        news.seen([one("a", daysAgo: 5)])
        XCTAssertEqual(news.seenUntil, new.at)

        let again = Announcements(defaults: defaults)
        XCTAssertEqual(again.all.map(\.id), ["c", "b", "a"], "kept, to read them where there is no signal")
        XCTAssertEqual(again.fresh, [])
        // Taken back: it is not there any more.
        again.take([heard])
        XCTAssertEqual(again.all.map(\.id), ["b"])
    }

    /// An app that never heard of any announcement shows the first one made.
    func testTheFirstAnnouncementEverIsNew() {
        let since = Date(timeIntervalSinceNow: -3 * 86_400)
        let news = Announcements(defaults: defaults, since: since)
        news.take([])
        XCTAssertEqual(news.seenUntil, since.timeIntervalSince1970 * 1000)
        news.take([one("a", daysAgo: 0.1)])
        XCTAssertEqual(news.fresh.map(\.id), ["a"])
    }

    /// An app that was on the iPhone already when something was told to everyone, and learns of
    /// announcements only now (it was updated later), shows it; what is too old stays in
    /// Settings. One put on the iPhone today is not shown what others were told before.
    func testWhatWasToldSinceTheAppIsHereIsNewToAnAppUpdatedLater() throws {
        let list = [one("c", daysAgo: 1), one("b", daysAgo: 10), one("a", daysAgo: 45)]
        let updated = Announcements(defaults: defaults, since: Date(timeIntervalSinceNow: -60 * 86_400))
        updated.take(list)
        XCTAssertEqual(updated.fresh.map(\.id), ["c", "b"], "told while the app was here, and not long ago")
        updated.seen(updated.fresh)
        XCTAssertEqual(updated.fresh, [])

        let name = suite + "-today"
        let other = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { other.removePersistentDomain(forName: name) }
        let today = Announcements(defaults: other, since: Date())
        today.take(list)
        XCTAssertEqual(today.fresh, [], "told to others, before this app was here")
        today.take([one("d", daysAgo: -0.001)] + list)
        XCTAssertEqual(today.fresh.map(\.id), ["d"])

        // When the app was put here is read from the iPhone: the tests did not put it here just now.
        XCTAssertLessThan(Announcements.installed, Date(timeIntervalSinceNow: -0.05))
    }

    /// The app asks the server when it opens, not again a moment later unless something says
    /// there is news; the notification of one, touched, shows it; and the server out of reach
    /// leaves what was kept.
    @MainActor func testTheAppAsksTheServerAndShowsWhatIsNewOnce() async throws {
        try XCTSkipUnless(Server.mayAsk, "the app was told not to ask the internet by itself")
        URLProtocol.registerClass(FakeServer.self)
        FakeServer.reset()
        FakeServer.host = place.host
        defer {
            FakeServer.host = nil
            URLProtocol.unregisterClass(FakeServer.self)
        }
        let asked = { FakeServer.asked.filter { $0 == "GET /v1/announcements" }.count }
        let old = one("001798761600000-ABC234", daysAgo: 3), older = one("001798761500000-ABC234", daysAgo: 8)
        let news = Announcements(defaults: defaults, server: place, since: Date(timeIntervalSinceNow: -3600))

        FakeServer.list = [old, older]
        await news.refresh()
        XCTAssertEqual(news.all.map(\.id), [old.id, older.id])
        XCTAssertEqual(news.fresh, [], "what was there already is not news")
        await news.refresh()
        XCTAssertEqual(asked(), 1, "not asked again a moment later")

        // A new one, and its notification: asked at once.
        let new = one("001798770000000-XYZ789", daysAgo: 0.001, title: "Neve fresca")
        FakeServer.list = [new, old, older]
        await news.refresh(now: true)
        XCTAssertEqual(asked(), 2)
        XCTAssertEqual(news.fresh.map(\.title), ["Neve fresca"])
        news.seen(news.fresh)
        XCTAssertEqual(news.fresh, [])

        // The notification of one seen already is touched: it is shown again, at once.
        news.want(old.id)
        XCTAssertEqual(news.fresh.map(\.id), [old.id])
        // Taken back meanwhile: there is nothing to show.
        FakeServer.list = [new, older]
        await news.refresh(now: true)
        XCTAssertNil(news.wanted)
        XCTAssertEqual(news.fresh, [])
        // The asking that `want` began by itself ends before anything else is counted.
        try await Task.sleep(for: .milliseconds(300))

        // The server out of reach: what was kept stays.
        FakeServer.broken = true
        await news.refresh(now: true)
        XCTAssertEqual(news.all.map(\.id), [new.id, older.id])
        // An asking that was not heard does not count: it is asked again the next time the
        // app opens, not a quarter of an hour later.
        let other = Announcements(defaults: defaults, server: place)
        let before = asked()
        await other.refresh()
        await other.refresh()
        XCTAssertEqual(asked(), before + 2, "not heard: asked again")
        FakeServer.broken = false
        await other.refresh()
        await other.refresh()
        XCTAssertEqual(asked(), before + 3, "heard: not asked again a moment later")
    }

    /// Without an account, and told not to ask the internet by itself, the app does not ask for
    /// the announcements either; it does when their page is opened by hand.
    @MainActor func testWhatTheAppMayNotAskByItselfIsAskedByHand() async throws {
        try XCTSkipIf(Shared.social.signedIn, "there is an account on this device already")
        URLProtocol.registerClass(FakeServer.self)
        FakeServer.reset()
        FakeServer.host = place.host
        let before = UserDefaults.standard.object(forKey: Prefs.online)
        UserDefaults.standard.set(false, forKey: Prefs.online)
        defer {
            if let before { UserDefaults.standard.set(before, forKey: Prefs.online) } else { UserDefaults.standard.removeObject(forKey: Prefs.online) }
            FakeServer.host = nil
            URLProtocol.unregisterClass(FakeServer.self)
        }
        FakeServer.list = [one("a", daysAgo: 1)]
        let news = Announcements(defaults: defaults, server: place)
        await news.refresh(now: true)
        XCTAssertEqual(FakeServer.asked, [])
        XCTAssertEqual(news.all, [])
        await news.refresh(byHand: true)
        XCTAssertEqual(FakeServer.asked, ["GET /v1/announcements"])
        XCTAssertEqual(news.all.map(\.id), ["a"])
    }

    // MARK: How one is read

    /// In English for an app in English when it was written in English too; in Italian otherwise.
    func testAnAnnouncementIsReadInTheLanguageOfTheApp() {
        let both = Announcement(id: "a", at: 1, title: "Manutenzione", text: "Sabato.", titleEn: "Maintenance", textEn: "On Saturday.")
        XCTAssertEqual(both.words(english: true).title, "Maintenance")
        XCTAssertEqual(both.words(english: true).text, "On Saturday.")
        XCTAssertEqual(both.words(english: false).title, "Manutenzione")
        let italian = Announcement(id: "b", at: 1, title: "Manutenzione", text: "Sabato.")
        XCTAssertEqual(italian.words(english: true).title, "Manutenzione")
        XCTAssertEqual(italian.words(english: true).text, "Sabato.")
        // Half an English is no English.
        let half = Announcement(id: "c", at: 1, title: "Manutenzione", text: "Sabato.", titleEn: "Maintenance", textEn: "")
        XCTAssertEqual(half.words(english: true).title, "Manutenzione")
    }

    /// An address in the words is a link to touch; an address to write to is left as words.
    func testTheAddressesInAnAnnouncementAreLinks() throws {
        let words = "Leggi di più su https://skiapex.tbsgaming.win/support oppure scrivi a aiuto@example.org."
        let linked = Announcement.linked(words)
        let page = try XCTUnwrap(URL(string: "https://skiapex.tbsgaming.win/support"))
        XCTAssertEqual(String(linked.characters), words, "the words are as they were")
        XCTAssertEqual(linked.runs.compactMap { $0.link }, [page])
        XCTAssertEqual(Announcement.linked("Niente indirizzi qui.").runs.compactMap { $0.link }, [])
    }

    /// As the server sends them: to everyone, and to who looks after Ski Apex with how the
    /// notification went.
    func testAnnouncementsAsTheServerSendsThem() throws {
        let json = #"""
        {"announcements":[
          {"id":"001798761600000-ABC234","at":1798761600000,"title":"Manutenzione","text":"Sabato.","titleEn":"Maintenance","textEn":"On Saturday.","notified":true,"sent":3,"pending":true},
          {"id":"001798761500000-XYZ789","at":1798761500000,"title":"Neve","text":"Tanta."}
        ]}
        """#
        struct Answer: Decodable { let announcements: [Announcement] }
        let list = try JSONDecoder().decode(Answer.self, from: Data(json.utf8)).announcements
        XCTAssertEqual(list.map(\.title), ["Manutenzione", "Neve"])
        XCTAssertEqual(list[0].date, Date(timeIntervalSince1970: 1_798_761_600))
        XCTAssertEqual([list[0].notified, list[0].pending], [true, true])
        XCTAssertEqual(list[0].sent, 3)
        XCTAssertNil(list[1].titleEn)
        XCTAssertNil(list[1].notified)
    }

    // MARK: Writing one

    /// What is written can be sent when it has a title and words within what the server takes,
    /// counted as the server counts them, and its English is whole or not there.
    func testADraftGoesOnlyWhenItFits() {
        XCTAssertFalse(AnnouncementDraft().fits)
        XCTAssertFalse(AnnouncementDraft(title: "Neve", text: "  \n ").fits)
        XCTAssertFalse(AnnouncementDraft(title: " ", text: "Tanta.").fits)
        XCTAssertTrue(AnnouncementDraft(title: " Neve ", text: "Tanta.\n").fits)
        XCTAssertEqual(AnnouncementDraft(title: " Neve ", text: "Tanta.\n").cleanTitle, "Neve")
        XCTAssertEqual(AnnouncementDraft(title: " Neve ", text: "Tanta.\n").cleanText, "Tanta.")
        XCTAssertTrue(AnnouncementDraft(title: String(repeating: "a", count: 80), text: String(repeating: "b", count: 1500)).fits)
        XCTAssertFalse(AnnouncementDraft(title: String(repeating: "a", count: 81), text: "Tanta.").fits)
        XCTAssertFalse(AnnouncementDraft(title: "Neve", text: String(repeating: "b", count: 1501)).fits)
        // A face is two for the server: forty of them are a title, forty-one are not.
        XCTAssertTrue(AnnouncementDraft(title: String(repeating: "😀", count: 40), text: "Tanta.").fits)
        XCTAssertFalse(AnnouncementDraft(title: String(repeating: "😀", count: 41), text: "Tanta.").fits)
        // In English both, or neither.
        XCTAssertTrue(AnnouncementDraft(title: "Neve", text: "Tanta.", titleEn: "Snow", textEn: "A lot.").fits)
        XCTAssertFalse(AnnouncementDraft(title: "Neve", text: "Tanta.", titleEn: "Snow").fits)
        XCTAssertFalse(AnnouncementDraft(title: "Neve", text: "Tanta.", textEn: "A lot.").fits)
        XCTAssertFalse(AnnouncementDraft(title: "Neve", text: "Tanta.", titleEn: "Snow", textEn: String(repeating: "b", count: 1501)).fits)
        // Shown before it goes: as it is read in Italian, and in English under it when there is one.
        XCTAssertEqual(AnnouncementDraft(title: "Neve", text: "Tanta.").shown.map(\.title), ["Neve"])
        XCTAssertEqual(AnnouncementDraft(title: "Neve", text: "Tanta.", titleEn: "Snow", textEn: "A lot.").shown.map(\.title), ["Neve", "Snow"])
    }

    /// The limits the app stops at are the ones the server has (`MAX_TITLE` and `MAX_ANNOUNCEMENT` there).
    func testTheLimitsAreTheOnesOfTheServer() {
        XCTAssertEqual(Announcements.maxTitle, 80)
        XCTAssertEqual(Announcements.maxText, 1500)
    }

    /// Who looks after Ski Apex reads what was told, tells something new, takes one back; and
    /// an account says whether it wants the notifications, and in which language its app is.
    @MainActor func testWhoLooksAfterSkiApexTellsEveryoneAndTakesItBack() async throws {
        let social = Social()
        try XCTSkipIf(social.signedIn, "there is an account on this device already")
        URLProtocol.registerClass(FakeServer.self)
        FakeServer.reset()
        FakeServer.host = social.server.host
        defer {
            FakeServer.host = nil
            URLProtocol.unregisterClass(FakeServer.self)
        }
        await social.enter(name: "prova", password: "password", new: false)
        XCTAssertTrue(social.signedIn)

        var told = Announcement(id: "001798761600000-ABC234", at: 1_798_761_600_000, title: "Neve", text: "Tanta.")
        told.notified = true
        told.sent = 3
        told.pending = true
        FakeServer.list = [told]
        let read = await social.loadAnnouncements()
        XCTAssertEqual(read, [told])
        let quietly = await social.loadAnnouncements(quiet: true)
        XCTAssertEqual(quietly?.first?.sent, 3)

        // In Italian only: no English is sent, and the notification goes unless it is turned off.
        let made = await social.announce(title: "Neve", text: "Tanta.")
        XCTAssertEqual(made, [told])
        var sent = try XCTUnwrap(FakeServer.sent(with: "POST /v1/announcements"))
        XCTAssertEqual(sent["title"] as? String, "Neve")
        XCTAssertEqual(sent["text"] as? String, "Tanta.")
        XCTAssertEqual(sent["notify"] as? Bool, true)
        XCTAssertNil(sent["titleEn"])
        XCTAssertNil(sent["textEn"])
        _ = await social.announce(title: "Neve", text: "Tanta.", titleEn: "Snow", textEn: "A lot.", notify: false)
        sent = try XCTUnwrap(FakeServer.sent(with: "POST /v1/announcements"))
        XCTAssertEqual(sent["titleEn"] as? String, "Snow")
        XCTAssertEqual(sent["textEn"] as? String, "A lot.")
        XCTAssertEqual(sent["notify"] as? Bool, false)

        let left = await social.withdraw(told)
        XCTAssertEqual(left, [])
        XCTAssertTrue(FakeServer.asked.contains("DELETE /v1/announcements/001798761600000-ABC234"))

        // The notifications of the announcements: wanted until the account says no.
        XCTAssertNil(social.account?.announcements)
        let off = await social.setAnnouncementAlerts(false)
        XCTAssertTrue(off)
        XCTAssertEqual(social.account?.announcements, false)
        XCTAssertEqual(FakeServer.sent(with: "PUT /v1/me/announcements")?["notify"] as? Bool, false)
        let on = await social.setAnnouncementAlerts(true)
        XCTAssertTrue(on)
        XCTAssertNil(social.account?.announcements)

        // With the token for the notifications goes the language of the app.
        await social.sendDevice(String(repeating: "a", count: 64))
        XCTAssertEqual(FakeServer.sent(with: "PUT /v1/me/device")?["lang"] as? String, Announcements.english ? "en" : "it")
        XCTAssertNil(social.error)

        // The server that refuses: said, and nothing is made up.
        FakeServer.broken = true
        let failed = await social.announce(title: "Neve", text: "Tanta.")
        XCTAssertNil(failed)
        XCTAssertNotNil(social.error)
        FakeServer.broken = false

        await social.signOut()
        XCTAssertFalse(social.signedIn)
    }

    /// What the server refuses of an announcement is said in words of its own.
    func testWhatTheServerRefusesOfAnAnnouncementIsSaidInWords() {
        let plain = SocialError.server("anything else").errorDescription
        for code in ["bad announcement", "too many announcements"] {
            XCTAssertNotEqual(SocialError.server(code).errorDescription, plain, code)
        }
    }

    /// An account that wants no notification of the announcements says so when it is read; one
    /// kept by the version before says nothing, and wants them.
    func testAnAccountSaysWhetherItWantsTheNotifications() throws {
        let quiet = try JSONDecoder().decode(SocialAccount.self, from: Data(#"{"id":"a","name":"Alessio","announcements":false}"#.utf8))
        XCTAssertEqual(quiet.announcements, false)
        let old = try JSONDecoder().decode(SocialAccount.self, from: Data(#"{"id":"a","name":"Alessio"}"#.utf8))
        XCTAssertNil(old.announcements)
    }
}

import XCTest
@testable import SkiApex

/// Reporting and blocking a friend, and the reports as who looks at them reads them (1.0.0).
final class ReportTests: XCTestCase {
    /// The server, played: what it would answer to each thing the app asks here.
    private final class FakeServer: URLProtocol {
        static var host: String?
        private static let lock = NSLock()
        private static var askedSoFar: [String] = []
        /// What was asked, as "POST /v1/reports".
        static var asked: [String] { lock.withLock { askedSoFar } }
        private static var unreadableNow = false
        /// True to play a server whose answer about the people blocked cannot be read.
        static var unreadable: Bool {
            get { lock.withLock { unreadableNow } }
            set { lock.withLock { unreadableNow = newValue } }
        }
        static func reset() {
            lock.withLock {
                askedSoFar = []
                unreadableNow = false
            }
        }

        static let report = #"{"key":"001798761600000-ABC234","at":1798761600000,"reason":"photo","note":"No.","label":"Da me","from":null,"about":{"id":"b","name":"Alex","photo":0,"gone":false}}"#

        private static func answer(to key: String) -> String {
            if key == "GET /v1/blocks", unreadable { return "not an answer" }
            return switch key {
            case "POST /v1/sessions": #"{"token":"t","account":{"id":"me","name":"Prova"}}"#
            case "POST /v1/me/invite": #"{"code":"ABCDEFGH"}"#
            case "GET /v1/me": #"{"id":"me","name":"Prova","photo":0,"kind":"password","devices":0,"moderator":true}"#
            case "GET /v1/friends": #"{"friends":[{"id":"b","name":"Alex","photo":0,"since":1798761600000,"medals":[]}]}"#
            case "GET /v1/board": #"{"season":2026,"rows":[]}"#
            case "PUT /v1/blocks/b", "GET /v1/blocks": #"{"ok":true,"blocked":[{"id":"b","name":"Alex","at":1798761600000}]}"#
            case "DELETE /v1/blocks/b": #"{"ok":true,"blocked":[]}"#
            case "GET /v1/reports": "{\"reports\":[\(report)]}"
            case "PUT /v1/reports/001798761600000-ABC234": #"{"reports":[]}"#
            default: "{}"
            }
        }

        override class func canInit(with request: URLRequest) -> Bool { host != nil && request.url?.host == host }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            let key = "\(request.httpMethod ?? "GET") \(request.url?.path ?? "")"
            Self.lock.withLock { Self.askedSoFar.append(key) }
            guard let url = request.url,
                  let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                                 headerFields: ["Content-Type": "application/json"]) else { return }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(Self.answer(to: key).utf8))
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }

    @MainActor func testAFriendIsReportedAndBlockedAndTheReportsAreLookedAt() async throws {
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
        XCTAssertNil(social.account?.moderator)
        await social.refresh(season: Season(Date()), days: [])
        XCTAssertEqual(social.friends.map(\.name), ["Alex"])
        XCTAssertEqual(social.account?.moderator, true, "the account is read again with the friends")
        let alex = try XCTUnwrap(social.friends.first)
        await social.makeInvite()
        XCTAssertEqual(social.inviteCode, "ABCDEFGH")

        // Reported, then blocked: gone from the friends, and in the list of the blocked.
        let sent = await social.report(alex, reason: .photo, note: "No.")
        XCTAssertTrue(sent)
        XCTAssertTrue(FakeServer.asked.contains("POST /v1/reports"))
        let blocked = await social.block(alex)
        XCTAssertTrue(blocked)
        XCTAssertTrue(FakeServer.asked.contains("PUT /v1/blocks/b"))
        XCTAssertEqual(social.friends, [])
        XCTAssertEqual(Social.keptFriends(), [], "nor kept for when there is no signal")
        XCTAssertEqual(social.blocked.map(\.name), ["Alex"])
        // The server stops the link of before for everyone: the app does not go on showing it.
        XCTAssertNil(social.inviteCode)

        // Read again, the list says that it was read. When it cannot be, it says so and stays
        // as it was: an empty list that was not read is not "nobody blocked".
        let read = await social.loadBlocked()
        XCTAssertTrue(read)
        FakeServer.unreadable = true
        let unread = await social.loadBlocked()
        XCTAssertFalse(unread)
        XCTAssertEqual(social.blocked.map(\.name), ["Alex"])
        FakeServer.unreadable = false

        // The reports, for who looks at them.
        let reports = await social.loadReports()
        let first = try XCTUnwrap(reports?.first)
        XCTAssertEqual(first.about.name, "Alex")
        XCTAssertEqual(first.label, "Da me")
        XCTAssertNil(first.from, "whoever sent it is gone")
        XCTAssertEqual(ReportReason(rawValue: first.reason), .photo)
        let left = await social.settle(first, action: "content")
        XCTAssertEqual(left, [])
        XCTAssertTrue(FakeServer.asked.contains("PUT /v1/reports/001798761600000-ABC234"))

        let person = try XCTUnwrap(social.blocked.first)
        await social.unblock(person)
        XCTAssertEqual(social.blocked, [])
        XCTAssertNil(social.error)

        await social.signOut()
        XCTAssertFalse(social.signedIn)
        XCTAssertEqual(social.blocked, [])
    }

    /// A report about the account reading it says so (who sent it is not told then); one from a
    /// server of before says nothing, and is read all the same.
    func testAReportAboutWhoReadsItSaysSo() throws {
        let own = #"{"key":"k","at":1,"reason":"other","note":"","label":"","from":null,"about":{"id":"me","name":"Prova","photo":0,"gone":false},"own":true}"#
        XCTAssertEqual(try JSONDecoder().decode(Report.self, from: Data(own.utf8)).own, true)
        XCTAssertNil(try JSONDecoder().decode(Report.self, from: Data(FakeServer.report.utf8)).own)
    }

    /// The reasons the app offers are the ones the server takes (`REPORT_REASONS` there).
    func testEveryReasonOfferedIsOneTheServerTakes() {
        XCTAssertEqual(Set(ReportReason.allCases.map(\.rawValue)), ["name", "photo", "meeting", "behaviour", "other"])
    }

    /// What the server refuses is said in words of its own, not as "the server answered with an error".
    func testWhatTheServerRefusesIsSaidInWords() {
        let plain = SocialError.server("anything else").errorDescription
        for code in ["blocked", "banned", "bad words", "too many reports", "too many blocked"] {
            XCTAssertNotEqual(SocialError.server(code).errorDescription, plain, code)
        }
    }

    /// An account kept by a version before this one is still read.
    func testAnAccountKeptFromBeforeIsRead() throws {
        let old = try JSONDecoder().decode(SocialAccount.self, from: Data(#"{"id":"a","name":"Alessio"}"#.utf8))
        XCTAssertEqual(old.name, "Alessio")
        XCTAssertNil(old.moderator)
    }
}

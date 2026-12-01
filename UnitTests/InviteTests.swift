import XCTest
@testable import SkiApex

/// The invitation opened from its link (0.12.2): it has to make the friend.
final class InviteTests: XCTestCase {
    /// The server, played: it answers the sign-in with an account and everything else with
    /// nothing, and takes its time over a new friend, as a real one does.
    private final class FakeServer: URLProtocol {
        static var host: String?
        private static let lock = NSLock()
        private static var askedSoFar: [String] = []
        private static var droppedSoFar: [String] = []
        /// What was asked, as "POST /v1/friends".
        static var asked: [String] { lock.withLock { askedSoFar } }
        /// What was given up before its answer.
        static var dropped: [String] { lock.withLock { droppedSoFar } }
        static func reset() { lock.withLock { askedSoFar = []; droppedSoFar = [] } }

        private var over = false
        private var key: String { "\(request.httpMethod ?? "GET") \(request.url?.path ?? "")" }

        override class func canInit(with request: URLRequest) -> Bool { host != nil && request.url?.host == host }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            let key = key
            Self.lock.withLock { Self.askedSoFar.append(key) }
            let body = key == "POST /v1/sessions" ? #"{"token":"t","account":{"id":"me","name":"Prova"}}"# : "{}"
            DispatchQueue.global().asyncAfter(deadline: .now() + (key == "POST /v1/friends" ? 0.5 : 0.01)) { [self] in
                let late: Bool = Self.lock.withLock {
                    if over { return true }
                    over = true
                    return false
                }
                guard !late, let url = request.url,
                      let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                                     headerFields: ["Content-Type": "application/json"]) else { return }
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Data(body.utf8))
                client?.urlProtocolDidFinishLoading(self)
            }
        }

        override func stopLoading() {
            let key = key
            Self.lock.withLock {
                if !over {
                    over = true
                    Self.droppedSoFar.append(key)
                }
            }
        }
    }

    private final class Flag { var on = false }

    /// The Friends screen takes the code from a task that ends the moment the code is taken: the
    /// request to the server must not end with it. And a link opened before there is an account
    /// waits for it.
    @MainActor func testTheLinkOfAnInvitationMakesTheFriend() async throws {
        let social = Social()
        try XCTSkipIf(social.signedIn, "there is an account on this device already")
        URLProtocol.registerClass(FakeServer.self)
        FakeServer.reset()
        FakeServer.host = social.server.host
        defer {
            FakeServer.host = nil
            URLProtocol.unregisterClass(FakeServer.self)
        }

        // The link before the account: the code waits.
        social.pendingCode = "ABCDEFGH"
        XCTAssertNil(social.acceptPending { })
        XCTAssertEqual(social.pendingCode, "ABCDEFGH")
        XCTAssertEqual(FakeServer.asked, [])

        await social.enter(name: "prova", password: "password", new: false)
        XCTAssertTrue(social.signedIn)

        let told = Flag()
        let screen = Task { @MainActor in
            let work = social.acceptPending { told.on = true }
            await work?.value
        }
        // The request is on its way, and the task that asked for it ends.
        try await Task.sleep(for: .milliseconds(150))
        screen.cancel()
        await screen.value

        XCTAssertNil(social.pendingCode)
        XCTAssertTrue(FakeServer.asked.contains("POST /v1/friends"))
        XCTAssertEqual(FakeServer.dropped, [], "the request ended with the task that asked for it")
        XCTAssertTrue(told.on, "the friend was not made")
        XCTAssertNil(social.error)

        await social.signOut()
        XCTAssertFalse(social.signedIn)
    }
}

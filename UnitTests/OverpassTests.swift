import XCTest
@testable import SkiApex

/// The pistes from OpenStreetMap when its servers are busy (0.12.4): at Livigno the map stayed on
/// "Cerco piste e impianti" and the day had no piste.
final class OverpassTests: XCTestCase {
    /// Four Overpass servers, played, each with its own way of failing; `good` is the one with data.
    private final class FakeOverpass: URLProtocol {
        private static let lock = NSLock()
        private static var askedSoFar: [String] = []
        /// The hosts that fail only the first time they are asked.
        static var onceBroken: Set<String> = []
        static var asked: [String] { lock.withLock { askedSoFar } }
        static func reset() { lock.withLock { askedSoFar = []; onceBroken = [] } }

        override class func canInit(with request: URLRequest) -> Bool { request.url?.host?.hasSuffix(".overpass.test") == true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            let host = request.url?.host ?? ""
            let first: Bool = Self.lock.withLock {
                let first = !Self.askedSoFar.contains(host)
                Self.askedSoFar.append(host)
                return first
            }
            var status = 200
            var type = "application/json"
            var body: String
            switch host {
            case "full.overpass.test":
                status = 502
                type = "text/plain"
                body = "# 502 Gateway Timeout\nThis Overpass API server is currently at capacity."
            case "broken.overpass.test":
                type = "text/html"
                body = "<html><body>Error: runtime error: open64: 2 No such file or directory</body></html>"
            case "busy.overpass.test":
                body = #"{"version":0.6,"elements":[],"remark":"runtime error: Query timed out in \"query\" at line 2 after 31 seconds."}"#
            case "slow.overpass.test":
                body = #"{"version":0.6,"elements":[{"type":"way","id":2,"tags":{"piste:type":"downhill","name":"Lenta"},"geometry":[{"lat":46.53,"lon":10.14},{"lat":46.52,"lon":10.15}]}]}"#
            default:
                body = #"{"version":0.6,"elements":[{"type":"way","id":1,"tags":{"piste:type":"downhill","name":"Federia"},"geometry":[{"lat":46.53,"lon":10.14},{"lat":46.52,"lon":10.15}]}]}"#
            }
            if first, Self.lock.withLock({ Self.onceBroken.contains(host) }) {
                status = 429
                body = "Too Many Requests"
            }
            guard let url = request.url,
                  let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": type]) else { return }
            let answer = { [self] in
                guard !Self.lock.withLock({ stopped }) else { return }
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Data(body.utf8))
                client?.urlProtocolDidFinishLoading(self)
            }
            // The slow server has the data, but takes its time.
            if host == "slow.overpass.test" {
                DispatchQueue.global().asyncAfter(deadline: .now() + 4, execute: answer)
            } else {
                answer()
            }
        }

        private var stopped = false

        override func stopLoading() { Self.lock.withLock { stopped = true } }
    }

    private func server(_ name: String) -> URL { URL(string: "https://\(name).overpass.test/api/interpreter")! }

    override func setUp() {
        FakeOverpass.reset()
        URLProtocol.registerClass(FakeOverpass.self)
    }

    override func tearDown() {
        URLProtocol.unregisterClass(FakeOverpass.self)
    }

    /// A full server, an error page with 200 and an answer with an error and nothing in it are
    /// passed over: the pistes come from the server with data.
    func testABusyServerIsNotTheAnswer() async throws {
        let servers = ["full", "broken", "busy", "good"].map(server)
        let data = try await Pistes.ask("q", servers: servers, rounds: 1)
        let map = try Pistes.parse(data)
        XCTAssertEqual(map.ways.map(\.name), ["Federia"])
        XCTAssertEqual(FakeOverpass.asked, ["full.overpass.test", "broken.overpass.test", "busy.overpass.test", "good.overpass.test"])
    }

    /// No server with data: an error, not an empty map taken for a place with no pistes.
    func testNoServerWithDataIsAnError() async {
        let servers = ["full", "broken", "busy"].map(server)
        do {
            _ = try await Pistes.ask("q", servers: servers, rounds: 1)
            XCTFail("an empty answer was taken")
        } catch {}
    }

    /// When every server says no, they are asked once more after a pause.
    func testAskedAgainAfterAPause() async throws {
        FakeOverpass.onceBroken = ["good.overpass.test"]
        let data = try await Pistes.ask("q", servers: [server("full"), server("good")], rounds: 2, pause: .milliseconds(10))
        XCTAssertTrue(Pistes.usable(data))
        XCTAssertEqual(FakeOverpass.asked, ["full.overpass.test", "good.overpass.test", "full.overpass.test", "good.overpass.test"])
    }

    /// A server that takes long is not waited for: the next one is asked too, and the first
    /// with data is the answer (8/12: one server in four worked, and took 27 seconds).
    func testASlowServerIsNotWaitedFor() async throws {
        let began = Date()
        let data = try await Pistes.ask("q", servers: [server("slow"), server("good")], rounds: 1, patience: .milliseconds(150))
        XCTAssertEqual(try Pistes.parse(data).ways.map(\.name), ["Federia"])
        XCTAssertLessThan(Date().timeIntervalSince(began), 3, "the slow server was waited for")
        XCTAssertEqual(FakeOverpass.asked, ["slow.overpass.test", "good.overpass.test"])
    }

    /// A server that says no at once is not waited for either: the next is asked right away.
    func testTheNextServerIsAskedAsSoonAsOneFails() async throws {
        let began = Date()
        let data = try await Pistes.ask("q", servers: [server("full"), server("broken"), server("good")], rounds: 1, patience: .seconds(30))
        XCTAssertTrue(Pistes.usable(data))
        XCTAssertLessThan(Date().timeIntervalSince(began), 10)
    }

    /// A day looked up before the answers were checked, with no piste and no ski area, is looked
    /// up once more; one with names, or already looked up again, is not.
    func testADayWithNoPisteIsLookedUpAgain() {
        var day = SkiDay(points: SkiSim.day(laps: 4, seed: 5, lat0: 46.53, lon0: 10.14))
        XCTAssertFalse(day.runs.isEmpty)
        XCTAssertTrue(day.needsMap, "never looked up")
        day.mapped = true
        XCTAssertTrue(day.needsMap, "looked up before 0.12.4, nothing found")
        day.mapChecked = true
        XCTAssertFalse(day.needsMap, "looked up again")
        day.mapChecked = nil
        if let first = day.segments.firstIndex(where: { $0.kind == .run }) { day.segments[first].name = "Federia" }
        XCTAssertFalse(day.needsMap, "it has a piste")
        let manual = SkiDay(manual: Date(), duration: 3600, place: "Livigno", sport: .ski, runs: 3, vertical: 900, distance: 5000, maxSpeed: 0)
        XCTAssertFalse(manual.needsMap)
    }
}

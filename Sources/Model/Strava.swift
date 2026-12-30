import AuthenticationServices
import Foundation
import Observation
import UIKit

/// What Strava is asked and what it answers, apart from the network: the page that asks for the
/// permission, what comes back from it, the form of an upload and the news of it.
enum StravaLink {
    /// Where Strava sends the answer back: the scheme of the app, on the domain written as the
    /// "Authorization Callback Domain" of the Strava application.
    static let scheme = "skiapex"
    static let callback = "skiapex://skiapex.tbsgaming.win/strava"
    /// The orange of Strava, for what leads there.
    static let orange: UInt32 = 0xFC5200

    /// The page of Strava that asks to let Ski Apex upload activities, and nothing else.
    static func page(client: String, state: String) -> URL? {
        var parts = URLComponents(string: "https://www.strava.com/oauth/mobile/authorize")
        parts?.queryItems = [
            URLQueryItem(name: "client_id", value: client),
            URLQueryItem(name: "redirect_uri", value: callback),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "approval_prompt", value: "auto"),
            URLQueryItem(name: "scope", value: "activity:write"),
            URLQueryItem(name: "state", value: state),
        ]
        return parts?.url
    }

    enum Answer: Equatable {
        case code(String)
        /// "Cancel" on the page of Strava.
        case denied
        /// Allowed, but with the box of the uploads unticked: there is nothing to do with it.
        case noWrite
        /// Not the answer to the page that was opened.
        case wrong
    }

    /// What came back from the page of Strava.
    static func answer(_ url: URL, state: String) -> Answer {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        if value("error") != nil { return .denied }
        guard value("state") == state, let code = value("code"), !code.isEmpty else { return .wrong }
        let allowed = (value("scope") ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        return allowed.contains("activity:write") ? .code(code) : .noWrite
    }

    /// The kind of activity at Strava. It has none for a sled.
    static func sportType(_ sport: Sport) -> String {
        switch sport {
        case .ski, .telemark: "AlpineSki"
        case .snowboard: "Snowboard"
        case .sled: "Workout"
        }
    }

    /// The name of the activity: the place, or the activity alone.
    static func name(of day: SkiDay) -> String {
        let sport = String(localized: String.LocalizationValue((day.sport ?? .ski).label))
        guard let place = day.title, !place.isEmpty else { return sport }
        return "\(sport) · \(place)"
    }

    /// A line under it: the numbers of the day.
    static func words(of day: SkiDay) -> String {
        let s = day.stats
        return String(localized: "\(s.runs) discese · \(Fmt.height(s.vertical)) di dislivello · \(Fmt.speed(s.maxSpeed)) max · Ski Apex")
    }

    /// The body of an upload: a form with its fields and the file of the day.
    static func form(file: Data, fields: [(String, String)], fileName: String, boundary: String) -> Data {
        var body = Data()
        for (name, value) in fields {
            // One line each: a field cannot go on to the next line.
            let line = value.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(line)\r\n".utf8))
        }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(fileName)\"\r\n".utf8))
        body.append(Data("Content-Type: application/gpx+xml\r\n\r\n".utf8))
        body.append(file)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        return body
    }

    /// How an upload is going, as Strava says it.
    enum Progress: Equatable {
        /// Still being read.
        case working
        /// An activity now, with its number.
        case ready(Int64)
        /// The day is there already: its number, when Strava says it.
        case duplicate(Int64?)
        case failed(String)
    }

    static func progress(_ data: Data) -> Progress {
        guard let said = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .failed("") }
        if let activity = (said["activity_id"] as? NSNumber)?.int64Value { return .ready(activity) }
        if let error = said["error"] as? String, !error.isEmpty {
            return error.localizedCaseInsensitiveContains("duplicate") ? .duplicate(number(in: error)) : .failed(plain(error))
        }
        return .working
    }

    /// The number of an upload, to ask about it again.
    static func upload(_ data: Data) -> String? {
        guard let said = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let id = said["id_str"] as? String, !id.isEmpty, id.allSatisfy(\.isNumber) { return id }
        return (said["id"] as? NSNumber).map { String($0.int64Value) }
    }

    /// The number of an activity in the words of an error: "duplicate of activity 123", or a
    /// link to /activities/123.
    static func number(in text: String) -> Int64? {
        guard let found = text.range(of: #"activit(y|ies)[ /]+[0-9]+"#, options: .regularExpression) else { return nil }
        return Int64(text[found].filter { $0.isASCII && $0.isNumber })
    }

    /// The words of an error without the tags of a page around them.
    static func plain(_ text: String) -> String {
        text.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The page of an activity, for "View on Strava".
    static func activity(_ number: Int64) -> URL? { URL(string: "https://www.strava.com/activities/\(number)") }
}

/// A day sent to Strava as an activity. The page of Strava opens in the browser sheet of iOS; the
/// code it gives back is changed for the tokens by the server of Ski Apex, which holds the
/// secret of the Strava application and keeps nothing; the file of the day then goes from the
/// iPhone straight to Strava. Until the server has a Strava application, nothing of this is shown.
@MainActor @Observable final class Strava: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = Strava()

    enum Failure: LocalizedError {
        case canceled
        case noWrite
        /// The connection is no more, on the side of Strava.
        case again
        case failed
        /// Sent, and not an activity yet after a couple of minutes.
        case slow
        case rejected(String)

        var errorDescription: String? {
            switch self {
            case .canceled: nil
            case .noWrite: String(localized: "A Strava serve il permesso di caricare le attività: riprova lasciando la casella spuntata.")
            case .again: String(localized: "Strava chiede di collegarti di nuovo: fallo da Impostazioni, Integrazioni.")
            case .failed: String(localized: "Strava non risponde ora. Riprova tra poco.")
            case .slow: String(localized: "Strava sta ancora leggendo la giornata: tra poco la trovi lì.")
            case .rejected(let why): String(localized: "Strava non ha accettato la giornata. \(why)")
            }
        }
    }

    private static let clientKey = "stravaClient"
    private enum Kept {
        static let access = "strava.access", refresh = "strava.refresh", expires = "strava.expires", name = "strava.name"
    }

    /// The Strava application the server works with. nil until it is known, and when there is
    /// none. In the pictures there is one, to show the button.
    private(set) var client: String? = Demo.isOn ? "demo" : UserDefaults.standard.string(forKey: Strava.clientKey)
    /// The name of who is connected, as Strava gave it ("" when it gave none). nil: nobody is.
    private(set) var athlete: String? = Keychain.get(Kept.refresh) == nil ? nil : (Keychain.get(Kept.name) ?? "")
    /// The days going up now.
    private(set) var sending: Set<UUID> = []
    @ObservationIgnored private var session: ASWebAuthenticationSession?

    var connected: Bool { athlete != nil }
    /// Whether Strava is shown at all.
    var offered: Bool { client != nil || connected }
    /// Send each day when it ends. Off unless set on.
    static var auto: Bool { UserDefaults.standard.bool(forKey: Prefs.stravaAuto) }

    /// Asks the server whether it has a Strava application. Not asked with "Nomi delle piste e
    /// meteo" off: then Strava stays as it was last known.
    func look() async {
        guard !Demo.isOn, Server.mayAsk, let request = Server.request("strava/config", timeout: 15) else { return }
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let said = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        let known = said["ready"] as? Bool == true ? said["client"] as? String : nil
        if known != client { client = known }
        if let known {
            UserDefaults.standard.set(known, forKey: Self.clientKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.clientKey)
        }
    }

    // MARK: Connecting

    /// Opens the page of Strava and keeps what it gives. Throws `canceled` when it is closed.
    func connect() async throws {
        guard let client else { throw Failure.failed }
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let state = bytes.map { String(format: "%02x", $0) }.joined()
        guard let page = StravaLink.page(client: client, state: state) else { throw Failure.failed }
        let back: URL = try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: page, callbackURLScheme: StravaLink.scheme) { url, error in
                if let url {
                    continuation.resume(returning: url)
                } else if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin {
                    continuation.resume(throwing: Failure.canceled)
                } else {
                    continuation.resume(throwing: Failure.failed)
                }
            }
            session.presentationContextProvider = self
            self.session = session
            if !session.start() { continuation.resume(throwing: Failure.failed) }
        }
        session = nil
        switch StravaLink.answer(back, state: state) {
        case .code(let code):
            let tokens = try await exchange(["code": code])
            keep(tokens)
        case .denied: throw Failure.canceled
        case .noWrite: throw Failure.noWrite
        case .wrong: throw Failure.failed
        }
    }

    /// Takes the connection away: at Strava when it answers, here in any case.
    func disconnect() async {
        if let token = try? await access(), let request = Server.request("strava/revoke", json: ["token": token]) {
            _ = try? await URLSession.shared.data(for: request)
        }
        forget()
    }

    private struct Tokens {
        let access: String
        let refresh: String
        /// Seconds since 1970.
        let expires: Double
        let name: String?
    }

    /// The server changes a code, or a refresh token, for the tokens: it has the secret.
    private func exchange(_ body: [String: String]) async throws -> Tokens {
        guard let request = Server.request("strava/token", json: body, timeout: 25),
              let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse else { throw Failure.failed }
        if http.statusCode == 401 { throw Failure.again }
        guard http.statusCode == 200, let said = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = said["access"] as? String, let refresh = said["refresh"] as? String else { throw Failure.failed }
        return Tokens(access: access, refresh: refresh, expires: (said["expires"] as? NSNumber)?.doubleValue ?? 0,
                      name: said["name"] as? String)
    }

    private func keep(_ tokens: Tokens) {
        Keychain.set(tokens.access, for: Kept.access)
        // Strava may give a new one each time: the last one is the one that works.
        Keychain.set(tokens.refresh, for: Kept.refresh)
        Keychain.set(String(tokens.expires), for: Kept.expires)
        if let name = tokens.name { Keychain.set(name, for: Kept.name) }
        athlete = tokens.name ?? athlete ?? ""
    }

    private func forget() {
        for key in [Kept.access, Kept.refresh, Kept.expires, Kept.name] { Keychain.set(nil, for: key) }
        athlete = nil
    }

    /// A token good for the next minutes: the one kept, or a new one for the refresh token.
    private func access() async throws -> String {
        if let token = Keychain.get(Kept.access), let until = Double(Keychain.get(Kept.expires) ?? ""),
           until - Date().timeIntervalSince1970 > 300 {
            return token
        }
        guard let refresh = Keychain.get(Kept.refresh) else { throw Failure.again }
        do {
            let tokens = try await exchange(["refresh": refresh])
            keep(tokens)
            return tokens.access
        } catch Failure.again {
            // Taken away from the side of Strava: here too.
            forget()
            throw Failure.again
        }
    }

    // MARK: Sending a day

    /// Sends a day to Strava and waits for it to become an activity: gives its number there,
    /// which is kept with the day. A day sent already is not sent again.
    @discardableResult func upload(_ id: UUID) async throws -> Int64 {
        guard let day = Shared.library.day(id), !day.points.isEmpty, !sending.contains(id) else { throw Failure.failed }
        if let known = day.strava { return known }
        sending.insert(id)
        defer { sending.remove(id) }
        let token = try await access()
        guard let address = URL(string: "https://www.strava.com/api/v3/uploads") else { throw Failure.failed }
        let boundary = "skiapex-\(UUID().uuidString)"
        var request = URLRequest(url: address, timeoutInterval: 90)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let fields = [("data_type", "gpx"), ("name", StravaLink.name(of: day)), ("description", StravaLink.words(of: day)),
                      ("external_id", "skiapex-\(id.uuidString)"), ("sport_type", StravaLink.sportType(day.sport ?? .ski))]
        let body = StravaLink.form(file: Data(GPX.document(day).utf8), fields: fields, fileName: "\(id.uuidString).gpx", boundary: boundary)
        guard let (data, response) = try? await URLSession.shared.upload(for: request, from: body),
              let http = response as? HTTPURLResponse else { throw Failure.failed }
        switch http.statusCode {
        case 200, 201:
            break
        case 401:
            // The token was good a moment ago: the connection is no more.
            forget()
            throw Failure.again
        case 403:
            throw Failure.noWrite
        default:
            // Refused as it is (a file Strava cannot read): it says why.
            if case .failed(let why) = StravaLink.progress(data), !why.isEmpty { throw Failure.rejected(why) }
            throw Failure.failed
        }
        var progress = StravaLink.progress(data)
        let number = StravaLink.upload(data)
        var asked = 0
        // Strava reads the file after it answered: asked again every few seconds, for two minutes.
        while progress == .working, let number, asked < 34, let check = URL(string: "https://www.strava.com/api/v3/uploads/\(number)") {
            try await Task.sleep(for: .seconds(asked < 6 ? 2 : 4))
            asked += 1
            var again = URLRequest(url: check, timeoutInterval: 20)
            again.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            guard let (answer, said) = try? await URLSession.shared.data(for: again),
                  (said as? HTTPURLResponse)?.statusCode == 200 else { continue }
            progress = StravaLink.progress(answer)
        }
        switch progress {
        case .ready(let activity):
            remember(activity, for: id)
            return activity
        case .duplicate(let activity):
            // There already, sent from here before or by another app: the same as sent.
            guard let activity else { throw Failure.rejected(String(localized: "C'è già un'attività uguale.")) }
            remember(activity, for: id)
            return activity
        case .failed(let why):
            throw Failure.rejected(why)
        case .working:
            throw Failure.slow
        }
    }

    private func remember(_ activity: Int64, for id: UUID) {
        guard var day = Shared.library.day(id), day.strava != activity else { return }
        day.strava = activity
        try? Shared.library.save(day)
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.compactMap(\.keyWindow).first ?? ASPresentationAnchor()
    }
}

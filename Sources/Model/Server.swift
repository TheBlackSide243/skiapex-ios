import Foundation

/// The server of Ski Apex (see server/): the accounts and the friends, the copy of the pistes,
/// the avalanche bulletin, the open lifts and the way to Strava.
enum Server {
    /// `-server <url>` for a server of one's own, or a test one.
    static let base: URL = {
        let args = ProcessInfo.processInfo.arguments
        let custom = args.firstIndex(of: "-server").flatMap { $0 + 1 < args.count ? URL(string: args[$0 + 1]) : nil }
        return custom ?? site
    }()

    /// The pages of Ski Apex on the web (help, what happens to the data, the terms of use): always
    /// the public server, also when the app talks to a test one.
    static let site = URL(string: "https://skiapex.tbsgaming.win")!
    static let support = site.appendingPathComponent("support")
    static let privacy = site.appendingPathComponent("privacy")
    static let terms = site.appendingPathComponent("terms")
    /// Ski Apex on the App Store.
    static let store = URL(string: "https://apps.apple.com/app/id6838224949")!

    /// A request to it without an account: a path, what is asked in the address, and JSON to
    /// send when there is some.
    static func request(_ path: String, query: [URLQueryItem] = [], json: [String: Any]? = nil,
                        timeout: TimeInterval = 20) -> URLRequest? {
        guard var parts = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false) else { return nil }
        if !query.isEmpty { parts.queryItems = query }
        guard let url = parts.url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue("SkiApex iOS app", forHTTPHeaderField: "User-Agent")
        if let json {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: json)
        }
        return request
    }

    /// Whether the app may ask the internet by itself: "Nomi delle piste e meteo" in Settings.
    static var mayAsk: Bool { UserDefaults.standard.object(forKey: Prefs.online) as? Bool ?? true }
}

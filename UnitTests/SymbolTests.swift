import UIKit
import XCTest

/// Every symbol the code names is one the system draws. A name mistyped compiles and draws
/// nothing, and without a Mac at hand nobody sees the hole until the app is on an iPhone: so the
/// code is read here, where the tests run, and each name is asked of the system.
///
/// What it cannot say: a symbol that the newest system has and an older one has not.
final class SymbolTests: XCTestCase {
    /// Where the code is: the folders next to the one of the tests.
    private static let folders = ["Sources", "Shared", "LiveWidget", "Watch", "WatchFace"]

    /// Small letters with dots between them that are not symbols: numbers, files, keys, places
    /// on the internet.
    static func isSymbol(_ name: String) -> Bool {
        if name.allSatisfy({ $0.isNumber || $0 == "." }) { return false }
        if name.hasSuffix(".json") || name.hasSuffix(".jsonl") { return false }
        if name.hasPrefix("skiapex.") || name.hasPrefix("strava.") { return false }
        return !["avalanche.report", "opendatahub.com"].contains(name)
    }

    /// The names of the symbols in a piece of code.
    static func symbols(in text: String) -> Set<String> {
        // After the word that asks for a symbol: its name, or the names of a choice between some
        // (`on ? "star.fill" : "star"`). Not past a comma: what follows is said of something else.
        let asked = #"\b(?:systemName|systemImage|systemImageName|symbol)\s*:\s*((?:[^",\n]*?\?\s*)?"[^"\\\n]*"(?:\s*:\s*(?:[^",\n]*?\?\s*)?"[^"\\\n]*")*)"#
        // Anywhere else, as in the lists that give a symbol to each kind of snow or of weather:
        // small letters and numbers with dots between them.
        let dotted = #""([a-z0-9]+(?:\.[a-z0-9]+)+)""#
        var names: Set<String> = []
        for piece in matches(of: asked, in: text) {
            for name in matches(of: #""([^"\\\n]*)""#, in: piece) where name.range(of: #"^[a-z0-9]+(\.[a-z0-9]+)*$"#, options: .regularExpression) != nil {
                names.insert(name)
            }
        }
        for name in matches(of: dotted, in: text) where isSymbol(name) { names.insert(name) }
        return names
    }

    /// What the first pair of brackets of a pattern holds, each time the pattern is found.
    private static func matches(of pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            Range(match.range(at: 1), in: text).map { String(text[$0]) }
        }
    }

    func testTheNamesAreReadFromTheCode() {
        let code = """
        Image(systemName: "flame")
        Label("Viaggio", systemImage: favorite ? "star.fill" : "star")
        StatTile(value, "discese", symbol: "arrow.triangle.2.circlepath")
        case .wet: "drop.fill"
        let file = "indice.json", key = "strava.access", part = "1.0"
        Image(systemName: "\\(count).circle")
        """
        XCTAssertEqual(Self.symbols(in: code), ["flame", "star.fill", "star", "arrow.triangle.2.circlepath", "drop.fill"])
    }

    func testEverySymbolNamedInTheCodeIsDrawn() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        // Each name with the first file it is in.
        var found: [String: String] = [:]
        for folder in Self.folders {
            let directory = root.appendingPathComponent(folder, isDirectory: true)
            guard let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil) else { continue }
            for case let file as URL in files where file.pathExtension == "swift" {
                guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
                for name in Self.symbols(in: text) where found[name] == nil { found[name] = file.lastPathComponent }
            }
        }
        // The tests run somewhere the code is not: nothing to read.
        try XCTSkipIf(found.isEmpty, "the code is not here to be read")
        XCTAssertGreaterThan(found.count, 100, "Few symbols found: is the code read as it should be?")
        // What is asked of the system tells a name it has from one it has not.
        XCTAssertNil(UIImage(systemName: "figure.skiing.nowhere.at.all"))
        let missing = found.filter { UIImage(systemName: $0.key) == nil }.map { "\($0.key) (\($0.value))" }.sorted()
        XCTAssertTrue(missing.isEmpty, "The system has no symbol by these names: \(missing.joined(separator: ", ")). What is not a symbol is told apart in isSymbol.")
    }
}

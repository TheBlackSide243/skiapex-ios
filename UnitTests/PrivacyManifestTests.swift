import XCTest
@testable import SkiApex

/// What the app declares to Apple about the data: only in the words Apple lists (read on its pages
/// on 1 January 2027). With a word of its own Xcode makes no privacy report, and a use of a "required
/// reason" API with no reason stops the upload.
final class PrivacyManifestTests: XCTestCase {
    private static let types: Set<String> = Set([
        "Name", "EmailAddress", "PhoneNumber", "PhysicalAddress", "OtherUserContactInfo", "Health", "Fitness",
        "PaymentInfo", "CreditInfo", "OtherFinancialInfo", "PreciseLocation", "CoarseLocation", "SensitiveInfo",
        "Contacts", "EmailsOrTextMessages", "PhotosorVideos", "AudioData", "GameplayContent", "CustomerSupport",
        "OtherUserContent", "BrowsingHistory", "SearchHistory", "UserID", "DeviceID", "PurchaseHistory",
        "ProductInteraction", "AdvertisingData", "OtherUsageData", "CrashData", "PerformanceData",
        "OtherDiagnosticData", "EnvironmentScanning", "Hands", "Head", "OtherDataTypes",
    ].map { "NSPrivacyCollectedDataType" + $0 })

    private static let purposes: Set<String> = Set([
        "ThirdPartyAdvertising", "DeveloperAdvertising", "Analytics", "ProductPersonalization", "AppFunctionality", "Other",
    ].map { "NSPrivacyCollectedDataTypePurpose" + $0 })

    /// The reasons of the three kinds of API the app uses. Another kind here means a new use:
    /// its reasons are to be read on Apple's page and added.
    private static let reasons: [String: Set<String>] = [
        "NSPrivacyAccessedAPICategoryFileTimestamp": ["DDA9.1", "C617.1", "3B52.1", "0A2A.1"],
        "NSPrivacyAccessedAPICategorySystemBootTime": ["35F9.1", "8FFB.1", "3D61.1"],
        "NSPrivacyAccessedAPICategoryUserDefaults": ["CA92.1", "1C8F.1", "C56D.1", "AC6B.1"],
    ]

    private func manifest(_ url: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    private func collected(_ plist: [String: Any]) -> [[String: Any]] { plist["NSPrivacyCollectedDataTypes"] as? [[String: Any]] ?? [] }
    private func used(_ plist: [String: Any]) -> [[String: Any]] { plist["NSPrivacyAccessedAPITypes"] as? [[String: Any]] ?? [] }

    private func check(_ plist: [String: Any], _ name: String) {
        XCTAssertEqual(plist["NSPrivacyTracking"] as? Bool, false, name)
        XCTAssertEqual((plist["NSPrivacyTrackingDomains"] as? [String])?.count, 0, name)
        for entry in collected(plist) {
            let type = entry["NSPrivacyCollectedDataType"] as? String ?? ""
            XCTAssertTrue(Self.types.contains(type), "\(name): \(type)")
            XCTAssertNotNil(entry["NSPrivacyCollectedDataTypeLinked"] as? Bool, "\(name): \(type)")
            XCTAssertEqual(entry["NSPrivacyCollectedDataTypeTracking"] as? Bool, false, "\(name): \(type)")
            let why = entry["NSPrivacyCollectedDataTypePurposes"] as? [String] ?? []
            XCTAssertFalse(why.isEmpty, "\(name): \(type)")
            XCTAssertTrue(Set(why).isSubset(of: Self.purposes), "\(name): \(type) \(why)")
        }
        for entry in used(plist) {
            let type = entry["NSPrivacyAccessedAPIType"] as? String ?? ""
            let why = entry["NSPrivacyAccessedAPITypeReasons"] as? [String] ?? []
            XCTAssertFalse(why.isEmpty, "\(name): \(type)")
            XCTAssertTrue(Set(why).isSubset(of: Self.reasons[type] ?? []), "\(name): \(type) \(why)")
        }
    }

    func testTheAppSaysWhatItCollectsInTheWordsOfApple() throws {
        let url = try XCTUnwrap(Bundle(for: Library.self).url(forResource: "PrivacyInfo", withExtension: "xcprivacy"),
                                "the manifest is not at the root of the app")
        let plist = try manifest(url)
        check(plist, "app")
        let types = Set(collected(plist).compactMap { $0["NSPrivacyCollectedDataType"] as? String })
        XCTAssertEqual(types.count, collected(plist).count, "a kind of data is said twice")
        // With an account the server knows who you are, where you ski and your totals, and for
        // the announcements the language of the app and whether their notifications are wanted: said.
        for needed in ["UserID", "Name", "PhotosorVideos", "PreciseLocation", "CoarseLocation", "Fitness", "OtherUserContent", "DeviceID", "OtherDataTypes"] {
            XCTAssertTrue(types.contains("NSPrivacyCollectedDataType" + needed), needed)
        }
        // The heart rate never leaves the iPhone, and no email is asked: it must stay so, or be said.
        XCTAssertFalse(types.contains("NSPrivacyCollectedDataTypeHealth"))
        XCTAssertFalse(types.contains("NSPrivacyCollectedDataTypeEmailAddress"))
        XCTAssertEqual(Set(used(plist).compactMap { $0["NSPrivacyAccessedAPIType"] as? String }), Set(Self.reasons.keys))
    }

    /// The widgets and the Apple Watch app are programs of their own: each says what it uses.
    func testTheWidgetsAndTheWatchAppSayTheirs() throws {
        let app = Bundle(for: Library.self).bundleURL
        for place in ["PlugIns/SkiApexLive.appex", "Watch/SkiApexWatch.app"] {
            let folder = app.appendingPathComponent(place)
            // Not built into the app in every kind of build: checked where it is.
            guard FileManager.default.fileExists(atPath: folder.path) else { continue }
            let url = folder.appendingPathComponent("PrivacyInfo.xcprivacy")
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), place)
            guard let plist = try? manifest(url) else { continue }
            check(plist, place)
            XCTAssertTrue(collected(plist).isEmpty, place)
            XCTAssertEqual(used(plist).compactMap { $0["NSPrivacyAccessedAPIType"] as? String }, ["NSPrivacyAccessedAPICategoryUserDefaults"], place)
        }
    }
}

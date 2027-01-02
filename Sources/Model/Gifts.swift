import Foundation

/// The ways to offer a coffee to who makes Ski Apex: the pages of others that who makes it
/// already has on the page of their links. They open outside the app.
///
/// A gift and nothing more, from one person to another (App Review guideline 3.2.1 vii): the app
/// unlocks nothing for it and shows nothing for it, it does not see the payment and it does not
/// tie it to an account. It has to stay so: a gift that gives something in the app is a
/// purchase, and a purchase in an app goes through Apple.
enum Gifts {
    /// One of them: its name, which is the same in every language, and the page it opens.
    struct Way: Identifiable, Equatable {
        let name: String
        let url: URL

        var id: String { name }
    }

    static let ways = [
        Way(name: "Ko-fi", url: URL(string: "https://ko-fi.com/theblackside")!),
        Way(name: "PayPal", url: URL(string: "https://paypal.me/theblackside243")!)
    ]
}

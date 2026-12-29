import SwiftUI

/// Every user-facing string goes through here, so the app can run in Arabic or English.
enum L {
    static var code: String { Settings.shared.language }
    static var isArabic: Bool { code == "ar" }
    static var direction: LayoutDirection { isArabic ? .rightToLeft : .leftToRight }

    static func t(_ arabic: String, _ english: String) -> String {
        isArabic ? arabic : english
    }
}

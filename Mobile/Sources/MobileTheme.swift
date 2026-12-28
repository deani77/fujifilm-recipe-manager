import SwiftUI
import UIKit

/// The shared iPhone/iPad/Android palette. Use rose for one primary action or
/// selection per page, never every link or toolbar item.
enum MobileTheme {
    static let main = Color(red: 25/255, green: 61/255, blue: 73/255)
    static let rose = Color(red: 242/255, green: 83/255, blue: 156/255)
    static let powder = Color(red: 155/255, green: 194/255, blue: 207/255)
    static let dark = Color(red: 10/255, green: 23/255, blue: 28/255)
    static let background = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 10/255, green: 23/255, blue: 28/255, alpha: 1) : UIColor(red: 234/255, green: 242/255, blue: 245/255, alpha: 1)
    })
    static let card = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 25/255, green: 61/255, blue: 73/255, alpha: 1) : .white
    })
    static let control = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 155/255, green: 194/255, blue: 207/255, alpha: 1) : UIColor(red: 25/255, green: 61/255, blue: 73/255, alpha: 1)
    })
}

extension View {
    func mobilePage() -> some View { scrollContentBackground(.hidden).background(MobileTheme.background).tint(MobileTheme.control) }
    func mobileRoseAction() -> some View { buttonStyle(.borderedProminent).tint(MobileTheme.rose).foregroundStyle(MobileTheme.dark) }
    func mobileCard() -> some View { listRowBackground(MobileTheme.card) }
}

import SwiftUI
import UIKit

enum AppSpacing {
    static let extraSmall: CGFloat = 4
    static let small: CGFloat = 8
    static let medium: CGFloat = 12
    static let large: CGFloat = 16
    static let extraLarge: CGFloat = 24
    static let section: CGFloat = 32
}

enum AppCorner {
    static let thumbnail: CGFloat = 8
    static let control: CGFloat = 12
    static let reader: CGFloat = 20
    static let panel: CGFloat = 24
}

enum AppInterface {
    static let minimumTouchSize: CGFloat = 44
    static let readerWidth: CGFloat = 800
    static let toolsWidth: CGFloat = 720
    static let accent = Color(uiColor: .systemBlue)
    static let background = Color(uiColor: .systemGroupedBackground)
    static let panel = Color(uiColor: .secondarySystemGroupedBackground)
    static let field = Color(uiColor: .tertiarySystemFill)
    static let separator = Color(uiColor: .separator)
}

extension View {
    @ViewBuilder
    func navigationGlass<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
    }

    @ViewBuilder
    func prominentActionStyle() -> some View {
        if #available(iOS 26.0, *) {
            buttonStyle(.glassProminent)
        } else {
            buttonStyle(.borderedProminent)
        }
    }
}

import AppKit
import SwiftUI

enum DashboardTheme {
    // Limit how much the window behind the menu can change text contrast.
    static let panel = adaptive(light: 0xE9EDF3, dark: 0x1B1D21).opacity(0.91)
    static let card = adaptive(light: 0xFFFFFF, dark: 0x313338).opacity(0.96)
    // Leave room for the selection tint without washing out the green labels.
    static let selectedCard = adaptive(light: 0xFFFFFF, dark: 0x1B1D21).opacity(0.96)
    static let border = adaptive(light: 0x293748, dark: 0xFFFFFF).opacity(0.16)

    static let heading = adaptive(light: 0x353D49, dark: 0xE5E8ED)
    static let detail = adaptive(light: 0x505967, dark: 0xBEC5CF)
    static let positive = adaptive(light: 0x008234, dark: 0x39C86B)
    static let link = adaptive(light: 0x0054AF, dark: 0x85C5FF)
    static let warning = adaptive(light: 0x8C4A00, dark: 0xFFC16C)
    static let critical = adaptive(light: 0xAF2539, dark: 0xFF969D)
    static let cache = adaptive(light: 0x80259B, dark: 0xECA8FF)

    struct SelectionTint: ShapeStyle {
        let color: Color

        func resolve(in environment: EnvironmentValues) -> Color {
            color.opacity(environment.colorScheme == .dark ? 0.08 : 0.03)
        }
    }

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(
                srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255,
                green: CGFloat((rgb >> 8) & 0xFF) / 255,
                blue: CGFloat(rgb & 0xFF) / 255,
                alpha: 1
            )
        })
    }
}

extension QuotaBucket {
    var labelColor: Color {
        switch level {
        case .critical: DashboardTheme.critical
        case .warning: DashboardTheme.warning
        case .normal: gaugeColor
        }
    }
}

extension View {
    func dashboardCard(
        cornerRadius: CGFloat,
        selection: Color? = nil,
        border: Color = DashboardTheme.border
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius)
        return background {
            shape.fill(selection == nil ? DashboardTheme.card : DashboardTheme.selectedCard)
                .shadow(color: .black.opacity(0.07), radius: 2, y: 1)
                .overlay {
                    if let selection { shape.fill(DashboardTheme.SelectionTint(color: selection)) }
                }
                .overlay(shape.strokeBorder(selection ?? border, lineWidth: selection == nil ? 1 : 1.5))
        }
    }
}

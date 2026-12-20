import AppKit
import SwiftUI
import Testing
@testable import Graviton

@MainActor
struct DashboardThemeTests {
    @Test("Healthy quota labels and gauges share the dashboard green")
    func quotaGreen() {
        let quota = QuotaBucket(id: "5h", name: "5h", window: "5h", remainingFraction: 1)
        #expect(quota.labelColor == DashboardTheme.positive)
        #expect(quota.gaugeColor == DashboardTheme.positive)
    }

    @Test("Adaptive text colors stay readable over light and dark window backdrops")
    func textContrast() throws {
        let colors = [
            "heading": DashboardTheme.heading, "detail": DashboardTheme.detail,
            "link": DashboardTheme.link,
            "warning": DashboardTheme.warning, "critical": DashboardTheme.critical,
            "cache": DashboardTheme.cache
        ]
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let appearance = try #require(NSAppearance(named: name))
            appearance.performAsCurrentDrawingAppearance {
                #expect(NSColor(DashboardTheme.positive).usingColorSpace(.sRGB)?.alphaComponent == 1)
                for backdrop in [NSColor.black, .white] {
                    let panel = composite(DashboardTheme.panel, over: backdrop)
                    let card = composite(DashboardTheme.card, over: panel)
                    for background in [panel, card] {
                        for (role, color) in colors {
                            let ratio = contrast(color, over: background)
                            #expect(ratio >= 4.5, "\(name.rawValue): \(role) on \(background)")
                        }
                    }
                    // Use the least favorable selection tint in each appearance.
                    var environment = EnvironmentValues()
                    environment.colorScheme = name == .darkAqua ? .dark : .light
                    let tint = DashboardTheme.SelectionTint(color: name == .darkAqua ? .white : .black)
                    let selectedBase = composite(DashboardTheme.selectedCard, over: panel)
                    let selectedCard = composite(tint.resolve(in: environment), over: selectedBase)
                    #expect(contrast(DashboardTheme.positive, over: card) >= 4.5)
                    #expect(contrast(DashboardTheme.positive, over: selectedCard) >= 4.5)
                    let badge = composite(Color.purple.opacity(0.15), over: card)
                    #expect(contrast(DashboardTheme.cache, over: badge) >= 4.5)
                }
            }
        }
    }

    private func contrast(_ color: Color, over background: NSColor) -> CGFloat {
        let text = luminance(composite(color, over: background))
        let base = luminance(background)
        return (max(text, base) + 0.05) / (min(text, base) + 0.05)
    }

    private func composite(_ color: Color, over background: NSColor) -> NSColor {
        let foreground = NSColor(color).usingColorSpace(.sRGB)!
        let base = background.usingColorSpace(.sRGB)!
        let alpha = foreground.alphaComponent
        return NSColor(
            srgbRed: foreground.redComponent * alpha + base.redComponent * (1 - alpha),
            green: foreground.greenComponent * alpha + base.greenComponent * (1 - alpha),
            blue: foreground.blueComponent * alpha + base.blueComponent * (1 - alpha),
            alpha: 1
        )
    }

    private func luminance(_ color: NSColor) -> CGFloat {
        func linear(_ value: CGFloat) -> CGFloat {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(color.redComponent) + 0.7152 * linear(color.greenComponent)
            + 0.0722 * linear(color.blueComponent)
    }
}

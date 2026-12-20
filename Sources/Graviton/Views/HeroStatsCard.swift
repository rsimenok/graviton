import SwiftUI

public struct HeroStatsCard: View {
    let totalTokens: Int
    let totalCost: Double
    let periodName: String

    public init(totalTokens: Int, totalCost: Double, periodName: String) {
        self.totalTokens = totalTokens
        self.totalCost = totalCost
        self.periodName = periodName
    }

    public var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text(periodName.uppercased())
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(DashboardTheme.heading)
                    .tracking(1.0)
                Spacer()
                Text("ESTIMATED COST")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(DashboardTheme.heading)
                    .tracking(0.5)
            }

            HStack(alignment: .lastTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(TrackerViewModel.formatNumber(totalTokens))
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundStyle(
                            LinearGradient(
                                colors: [.primary, .primary.opacity(0.8)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Text("Total Processed Tokens")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(DashboardTheme.detail)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    Text(TrackerViewModel.formatCurrency(totalCost))
                        .font(.system(size: 22, weight: .semibold, design: .rounded))
                        .foregroundColor(DashboardTheme.positive)

                    Text("USD")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(DashboardTheme.detail)
                }
            }
        }
        .padding(14)
        .dashboardCard(cornerRadius: 12)
    }
}

public struct MetricCardView: View {
    let title: String
    let value: String
    let subtitle: String?
    let icon: String
    let iconColor: Color
    let badgeText: String?
    let badgeTextColor: Color

    public init(
        title: String,
        value: String,
        subtitle: String? = nil,
        icon: String,
        iconColor: Color = .blue,
        badgeText: String? = nil,
        badgeTextColor: Color? = nil
    ) {
        self.title = title
        self.value = value
        self.subtitle = subtitle
        self.icon = icon
        self.iconColor = iconColor
        self.badgeText = badgeText
        self.badgeTextColor = badgeTextColor ?? iconColor
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(iconColor)

                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(DashboardTheme.heading)

                Spacer()

                if let badge = badgeText {
                    Text(badge)
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(iconColor.opacity(0.15))
                        .foregroundColor(badgeTextColor)
                        .cornerRadius(4)
                }
            }

            Text(value)
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .foregroundColor(.primary)

            if let sub = subtitle {
                Text(sub)
                    .font(.system(size: 10))
                    .foregroundColor(DashboardTheme.detail)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dashboardCard(cornerRadius: 10)
    }
}

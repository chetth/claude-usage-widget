import SwiftUI

extension UsageSeverity {
    var color: Color {
        switch self {
        case .normal: return .accentColor
        case .warning: return .orange
        case .critical: return .red
        }
    }
}

struct UsageBar: View {
    let fraction: Double
    let severity: UsageSeverity
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                if fraction > 0 {
                    Capsule()
                        .fill(severity.color)
                        .frame(width: max(geometry.size.width * fraction, height))
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// One limit: title, percent, bar and time until reset. Used by the menu and the widget.
struct LimitRow: View {
    enum ResetPlacement {
        /// On its own line under the bar.
        case below
        /// On the title line, for layouts short on height.
        case inline
    }

    let limit: UsageLimit
    /// The moment being rendered. Widgets render entries ahead of time, so this is not always "now".
    let date: Date
    var resetPlacement = ResetPlacement.below

    var body: some View {
        let hasReset = limit.hasReset(at: date)
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(limit.title)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .layoutPriority(1)
                Spacer(minLength: 0)
                if resetPlacement == .inline, let resetsAt = limit.resetsAt, !hasReset {
                    // Relative dates take all offered width; trailing alignment keeps them by the percent.
                    Text("resets in \(Text(resetsAt, style: .relative))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .multilineTextAlignment(.trailing)
                }
                Text(hasReset ? "reset" : "\(Int(limit.percent.rounded()))%")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(hasReset || limit.severity == .normal ? AnyShapeStyle(.primary) : AnyShapeStyle(limit.severity.color))
                    .layoutPriority(2)
            }
            UsageBar(fraction: hasReset ? 0 : limit.clampedFraction, severity: limit.severity)
            if resetPlacement == .below, let resetsAt = limit.resetsAt {
                Group {
                    if hasReset {
                        Text("Window reset · waiting for new data")
                    } else {
                        Text("Resets in \(Text(resetsAt, style: .relative))")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

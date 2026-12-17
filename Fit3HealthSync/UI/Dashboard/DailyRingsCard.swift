import SwiftUI

public struct DailyRingsCard: View {
    public let summary: DailyHealthSummary

    public init(summary: DailyHealthSummary) {
        self.summary = summary
    }

    private var stepsProgress: Double {
        min(1.0, Double(summary.totalSteps) / Double(max(1, summary.stepGoal)))
    }

    private var activeMinutesProgress: Double {
        min(1.0, Double(summary.activeMinutes) / Double(max(1, summary.activeMinutesGoal)))
    }

    private var caloriesProgress: Double {
        min(1.0, summary.activeCalories / max(1.0, summary.calorieGoal))
    }

    public var body: some View {
        HStack(spacing: 20) {
            ZStack {
                RingTrack(progress: stepsProgress, color: SamsungHealthTheme.emerald, diameter: 126, lineWidth: 12)
                RingTrack(progress: activeMinutesProgress, color: SamsungHealthTheme.cobalt, diameter: 96, lineWidth: 11)
                RingTrack(progress: caloriesProgress, color: SamsungHealthTheme.coral, diameter: 68, lineWidth: 10)
                Image(systemName: "heart.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(SamsungHealthTheme.emerald)
            }
            .frame(width: 132, height: 132)

            VStack(alignment: .leading, spacing: 12) {
                RingStatRow(
                    icon: "figure.walk",
                    title: "Steps",
                    value: summary.totalSteps.formatted(),
                    goal: "/ \(summary.stepGoal.formatted())",
                    color: SamsungHealthTheme.emerald
                )
                RingStatRow(
                    icon: "clock.fill",
                    title: "Active time",
                    value: "\(summary.activeMinutes) min",
                    goal: "/ \(summary.activeMinutesGoal)m",
                    color: SamsungHealthTheme.cobalt
                )
                RingStatRow(
                    icon: "flame.fill",
                    title: "Active energy",
                    value: "\(Int(summary.activeCalories.rounded())) kcal",
                    goal: "/ \(Int(summary.calorieGoal))",
                    color: SamsungHealthTheme.coral
                )
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .samsungCard(padding: 18)
    }
}

private struct RingTrack: View {
    let progress: Double
    let color: Color
    let diameter: CGFloat
    let lineWidth: CGFloat

    var body: some View {
        ZStack {
            Circle()
                .stroke(color.opacity(0.16), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.02, progress))
                .stroke(
                    AngularGradient(
                        gradient: Gradient(colors: [color.opacity(0.8), color]),
                        center: .center
                    ),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(.spring(response: 0.6, dampingFraction: 0.8), value: progress)
        }
        .frame(width: diameter, height: diameter)
    }
}

private struct RingStatRow: View {
    let icon: String
    let title: String
    let value: String
    let goal: String
    let color: Color

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(color)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(value)
                        .font(.subheadline.weight(.bold))
                        .monospacedDigit()
                    Text(goal)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

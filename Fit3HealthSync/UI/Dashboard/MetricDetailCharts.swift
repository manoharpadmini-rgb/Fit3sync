import Charts
import SwiftUI

public enum DashboardTrendTab: String, CaseIterable, Identifiable {
    case steps = "Steps"
    case heartRate = "Heart Rate"
    case sleep = "Sleep"
    case calories = "Calories"
    case spo2 = "SpO2"

    public var id: String { rawValue }
}

public struct MetricTrendsCard: View {
    public let weeklySummaries: [DailyHealthSummary]
    public let todayHeartRates: [HeartRateSample]
    public let recentSpO2: [BloodOxygenSample]
    public let latestSleep: SleepSession?

    @State private var selectedTab: DashboardTrendTab = .steps

    public init(
        weeklySummaries: [DailyHealthSummary],
        todayHeartRates: [HeartRateSample],
        recentSpO2: [BloodOxygenSample],
        latestSleep: SleepSession?
    ) {
        self.weeklySummaries = weeklySummaries
        self.todayHeartRates = todayHeartRates
        self.recentSpO2 = recentSpO2
        self.latestSleep = latestSleep
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Trends")
                    .font(.headline)
                Spacer()
                Text("7 Days")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            Picker("Trend Metric", selection: $selectedTab) {
                ForEach(DashboardTrendTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)

            Group {
                switch selectedTab {
                case .steps:
                    stepsChart
                case .heartRate:
                    heartRateChart
                case .sleep:
                    sleepChart
                case .calories:
                    caloriesChart
                case .spo2:
                    spo2Chart
                }
            }
            .frame(height: 195)
        }
        .samsungCard()
    }

    private var stepsChart: some View {
        Group {
            if weeklySummaries.allSatisfy({ $0.totalSteps == 0 }) {
                emptyChartPlaceholder("No step history recorded yet.")
            } else {
                Chart {
                    ForEach(weeklySummaries) { day in
                        BarMark(
                            x: .value("Day", day.date, unit: .day),
                            y: .value("Steps", day.totalSteps)
                        )
                        .foregroundStyle(
                            day.totalSteps >= day.stepGoal
                                ? SamsungHealthTheme.emerald.gradient
                                : SamsungHealthTheme.mint.opacity(0.65).gradient
                        )
                        .cornerRadius(6)
                    }
                    RuleMark(y: .value("Goal", 10_000))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        .foregroundStyle(.secondary.opacity(0.6))
                        .annotation(position: .top, alignment: .trailing) {
                            Text("Goal 10k")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day)) { _ in
                        AxisValueLabel(format: .dateTime.weekday(.abbreviated))
                    }
                }
            }
        }
    }

    private var heartRateChart: some View {
        Group {
            if todayHeartRates.isEmpty {
                emptyChartPlaceholder("No heart rate samples today.")
            } else {
                Chart {
                    ForEach(todayHeartRates) { sample in
                        AreaMark(
                            x: .value("Time", sample.timestamp),
                            y: .value("BPM", sample.bpm)
                        )
                        .foregroundStyle(
                            LinearGradient(
                                colors: [SamsungHealthTheme.coral.opacity(0.32), .clear],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        LineMark(
                            x: .value("Time", sample.timestamp),
                            y: .value("BPM", sample.bpm)
                        )
                        .foregroundStyle(SamsungHealthTheme.coral)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        PointMark(
                            x: .value("Time", sample.timestamp),
                            y: .value("BPM", sample.bpm)
                        )
                        .foregroundStyle(SamsungHealthTheme.coral)
                        .symbolSize(24)
                    }
                }
                .chartYScale(domain: .automatic(includesZero: false))
            }
        }
    }

    private var sleepChart: some View {
        Group {
            if weeklySummaries.allSatisfy({ $0.sleepMinutes == 0 }) {
                emptyChartPlaceholder("No sleep sessions synced yet.")
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Chart {
                        ForEach(weeklySummaries) { day in
                            BarMark(
                                x: .value("Day", day.date, unit: .day),
                                y: .value("Hours", day.deepSleepMinutes / 60.0)
                            )
                            .foregroundStyle(SamsungHealthTheme.indigo)
                            BarMark(
                                x: .value("Day", day.date, unit: .day),
                                y: .value("Hours", day.remSleepMinutes / 60.0)
                            )
                            .foregroundStyle(SamsungHealthTheme.cyan)
                            BarMark(
                                x: .value("Day", day.date, unit: .day),
                                y: .value("Hours", day.lightSleepMinutes / 60.0)
                            )
                            .foregroundStyle(SamsungHealthTheme.indigo.opacity(0.45))
                        }
                    }
                    .chartXAxis {
                        AxisMarks(values: .stride(by: .day)) { _ in
                            AxisValueLabel(format: .dateTime.weekday(.abbreviated))
                        }
                    }

                    HStack(spacing: 14) {
                        LegendDot(color: SamsungHealthTheme.indigo, label: "Deep")
                        LegendDot(color: SamsungHealthTheme.cyan, label: "REM")
                        LegendDot(color: SamsungHealthTheme.indigo.opacity(0.45), label: "Light")
                        Spacer()
                        if let score = latestSleep?.sleepScore {
                            Text("Latest Score: \(score)")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(SamsungHealthTheme.indigo)
                        }
                    }
                }
            }
        }
    }

    private var caloriesChart: some View {
        Group {
            if weeklySummaries.allSatisfy({ $0.activeCalories == 0 }) {
                emptyChartPlaceholder("No active energy samples recorded yet.")
            } else {
                Chart {
                    ForEach(weeklySummaries) { day in
                        BarMark(
                            x: .value("Day", day.date, unit: .day),
                            y: .value("kcal", day.activeCalories)
                        )
                        .foregroundStyle(SamsungHealthTheme.amber.gradient)
                        .cornerRadius(6)
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day)) { _ in
                        AxisValueLabel(format: .dateTime.weekday(.abbreviated))
                    }
                }
            }
        }
    }

    private var spo2Chart: some View {
        Group {
            if recentSpO2.isEmpty {
                emptyChartPlaceholder("No blood oxygen readings recorded yet.")
            } else {
                Chart {
                    ForEach(recentSpO2) { sample in
                        LineMark(
                            x: .value("Date", sample.timestamp),
                            y: .value("SpO2", sample.percentage)
                        )
                        .foregroundStyle(SamsungHealthTheme.cyan)
                        .lineStyle(StrokeStyle(lineWidth: 2.5))
                        PointMark(
                            x: .value("Date", sample.timestamp),
                            y: .value("SpO2", sample.percentage)
                        )
                        .foregroundStyle(SamsungHealthTheme.cyan)
                    }
                    RuleMark(y: .value("Normal Threshold", 95.0))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        .foregroundStyle(.secondary.opacity(0.5))
                }
                .chartYScale(domain: 90...100)
            }
        }
    }

    private func emptyChartPlaceholder(_ message: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "chart.bar.xaxis")
                .font(.title2)
                .foregroundStyle(.secondary)
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct LegendDot: View {
    let color: Color
    let label: String

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}

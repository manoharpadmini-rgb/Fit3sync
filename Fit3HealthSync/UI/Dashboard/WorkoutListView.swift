import SwiftUI

public struct WorkoutListView: View {
    public let workouts: [WorkoutRecord]

    public init(workouts: [WorkoutRecord]) {
        self.workouts = workouts
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Recent Workouts")
                    .font(.headline)
                Spacer()
                Text("\(workouts.count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            if workouts.isEmpty {
                HStack(spacing: 12) {
                    Image(systemName: "figure.run.circle")
                        .font(.title2)
                        .foregroundStyle(SamsungHealthTheme.cobalt)
                    Text("Workouts synced from Galaxy Fit3 will appear here.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
            } else {
                ForEach(workouts) { workout in
                    HStack(spacing: 14) {
                        ZStack {
                            Circle()
                                .fill(SamsungHealthTheme.cobalt.opacity(0.14))
                                .frame(width: 42, height: 42)
                            Image(systemName: workout.kind.sfSymbol)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(SamsungHealthTheme.cobalt)
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            Text(workout.kind.displayName)
                                .font(.subheadline.weight(.semibold))
                            HStack(spacing: 8) {
                                Text(workout.startDate, style: .date)
                                Text("•")
                                Text("\(Int((workout.durationSeconds / 60).rounded())) min")
                                if let dist = workout.distanceMeters, dist > 0 {
                                    Text("•")
                                    Text(String(format: "%.2f km", dist / 1000.0))
                                }
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }

                        Spacer()

                        VStack(alignment: .trailing, spacing: 3) {
                            Text("\(Int(workout.activeCalories.rounded())) kcal")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(SamsungHealthTheme.amber)
                            if let avgHR = workout.averageHeartRate {
                                Text("\(avgHR) bpm avg")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 4)

                    if workout.id != workouts.last?.id {
                        Divider()
                    }
                }
            }
        }
        .samsungCard()
    }
}

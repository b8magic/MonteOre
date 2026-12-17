import ActivityKit
import SwiftUI
import WidgetKit

private typealias TimerState = MonteOreAttributes.ContentState

private struct ActiveDuration: View {
    let timer: TimerState

    var body: some View {
        Text(timer.startedAt, style: .timer)
            .monospacedDigit()
            .multilineTextAlignment(.trailing)
            .lineLimit(1)
            .minimumScaleFactor(0.55)
    }
}

private struct StopButton: View {
    let timer: TimerState
    let stale: Bool

    private var label: some View {
        Label("Ferma", systemImage: "stop.fill")
            .font(.subheadline.bold())
            .foregroundStyle(.black)
            .padding(.horizontal, 4)
            .padding(.vertical, 3)
    }

    var body: some View {
        Group {
            if stale || Date() >= timer.confirmAfter {
                Link(destination: timer.confirmationURL) { label }
            } else {
                Button(intent: StopMonteOreTimer(intervalID: timer.intervalID)) { label }
            }
        }
        .buttonStyle(.borderedProminent)
        .tint(.yellow)
        .accessibilityLabel("Ferma \(timer.projectName)")
    }
}

private struct TimerHeading: View {
    let timer: TimerState
    var showName: Bool = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "stopwatch.fill").foregroundStyle(.yellow)
            if showName {
                Text("MONTE ORE").font(.caption2.bold()).tracking(1.3).foregroundStyle(.white.opacity(0.8))
            }
            if timer.otherCount > 0 {
                Text("+\(timer.otherCount)")
                    .font(.caption.bold()).foregroundStyle(.yellow)
                    .accessibilityLabel(timer.otherCount == 1 ? "Un altro cronometro" : "Altri \(timer.otherCount) cronometri")
            }
        }
        .lineLimit(1).minimumScaleFactor(0.7)
    }
}

private struct TimerDetails: View {
    let timer: TimerState

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(timer.projectName).font(.headline).lineLimit(1)
            Text("Dalle \(timer.startedAt, format: .dateTime.hour().minute().locale(Locale(identifier: "it_IT")))")
                .font(.caption).foregroundStyle(.white.opacity(0.8))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

@main
struct MonteOreLive: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MonteOreAttributes.self) { context in
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 6) {
                    TimerHeading(timer: context.state, showName: true)
                    TimerDetails(timer: context.state)
                }
                VStack(alignment: .trailing, spacing: 6) {
                    ActiveDuration(timer: context.state).font(.title2.bold())
                    StopButton(timer: context.state, stale: context.isStale)
                }
                .frame(width: 128)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .foregroundStyle(.white)
            .activityBackgroundTint(Color(red: 0.035, green: 0.13, blue: 0.19))
            .activitySystemActionForegroundColor(.yellow)
            .widgetURL(MonteOreAttributes.timersURL)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    TimerHeading(timer: context.state).font(.title3)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    ActiveDuration(timer: context.state).font(.headline).frame(width: 108)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(spacing: 8) {
                        TimerDetails(timer: context.state)
                        StopButton(timer: context.state, stale: context.isStale)
                    }
                    .padding(.horizontal, 4)
                    .foregroundStyle(.white)
                }
            } compactLeading: {
                Image(systemName: "stopwatch.fill").foregroundStyle(.yellow)
            } compactTrailing: {
                ActiveDuration(timer: context.state)
                    .font(.caption.bold())
                    .frame(width: 55)
                    .foregroundStyle(.yellow)
            } minimal: {
                Image(systemName: "stopwatch.fill").foregroundStyle(.yellow)
            }
            .keylineTint(.yellow)
            .widgetURL(MonteOreAttributes.timersURL)
        }
    }
}

import ActivityKit
import SwiftUI
import WidgetKit

private let red = Color(red: 223 / 255, green: 74 / 255, blue: 78 / 255)
private let dark = Color(red: 21 / 255, green: 24 / 255, blue: 27 / 255)

@main
struct BoyzFitWidgets: WidgetBundle {
    var body: some Widget { RunLive() }
}

/// Kilit ekranındaki kart ve Dynamic Island.
struct RunLive: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RunAttributes.self) { context in
            LockCard(s: context.state)
                .activityBackgroundTint(dark)
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Cell(value: context.state.km, label: "km") }
                DynamicIslandExpandedRegion(.trailing) { Cell(value: context.state.pace, label: "Tempo") }
                DynamicIslandExpandedRegion(.bottom) { Clock(s: context.state).font(.system(size: 34, weight: .bold)) }
            } compactLeading: {
                Text(context.state.km).foregroundColor(red)
            } compactTrailing: {
                Clock(s: context.state).frame(maxWidth: 54)
            } minimal: {
                Image(systemName: "figure.run").foregroundColor(red)
            }
        }
    }
}

struct LockCard: View {
    let s: RunAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("BOYZFIT").font(.system(size: 14, weight: .heavy)).foregroundColor(red)
                Spacer()
                Text(s.running ? "Koşu sürüyor" : "Duraklatıldı").font(.system(size: 13)).foregroundColor(.white.opacity(0.7))
            }
            HStack(alignment: .firstTextBaseline) {
                Clock(s: s).font(.system(size: 40, weight: .bold)).foregroundColor(.white)
                Spacer()
                Text(s.km).font(.system(size: 40, weight: .bold)).foregroundColor(.white).layoutPriority(1)
                Text("km").font(.system(size: 16)).foregroundColor(.white.opacity(0.7))
            }
            HStack {
                Text("Tempo \(s.pace) /km")
                Spacer()
                Text("\(s.kcal) kcal")
            }
            .font(.system(size: 16, weight: .medium)).foregroundColor(.white.opacity(0.85))
        }
        .padding(16)
    }
}

/// Koşarken kendiliğinden sayar, duraklatınca durur.
struct Clock: View {
    let s: RunAttributes.ContentState

    var body: some View {
        if s.running {
            Text(s.start, style: .timer).monospacedDigit()
        } else {
            Text(fixed).monospacedDigit()
        }
    }

    private var fixed: String {
        let h = s.seconds / 3600, m = s.seconds / 60 % 60, x = s.seconds % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, x) : String(format: "%d:%02d", m, x)
    }
}

struct Cell: View {
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading) {
            Text(value).font(.system(size: 24, weight: .bold))
            Text(label).font(.system(size: 13)).foregroundColor(.secondary)
        }
    }
}

#if os(iOS)
import ActivityKit
import SwiftUI
import WidgetKit

struct TripLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TripActivityAttributes.self) { context in
            HStack {
                Label("Поездка", systemImage: "car.side.fill")
                if let cost = context.state.spending { Text(cost).font(.headline).privacySensitive() }
                Spacer()
                Text(context.state.started, style: .timer).monospacedDigit()
            }
            .padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.center) {
                    Label("Поездка", systemImage: "car.side.fill")
                    if let cost = context.state.spending { Text(cost).privacySensitive() }
                    Text(context.state.started, style: .timer).monospacedDigit()
                }
            } compactLeading: {
                Image(systemName: "car.side.fill")
            } compactTrailing: {
                Text(context.state.started, style: .timer).monospacedDigit().frame(maxWidth: 52)
            } minimal: {
                Image(systemName: "car.side.fill")
            }
        }
    }
}
#endif

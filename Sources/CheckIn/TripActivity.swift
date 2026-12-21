#if os(iOS)
import ActivityKit
import Foundation
import GarageCore

@MainActor
enum TripActivity {
    static func start(date: Date, carID: UUID) -> Bool {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return false }
        let previous = Set(Activity<TripActivityAttributes>.activities.map(\.id))
        do {
            _ = try Activity.request(attributes: TripActivityAttributes(carID: carID),
                                     content: ActivityContent(state: .init(started: date), staleDate: nil))
            end(ids: previous)
            return true
        } catch {
            return false
        }
    }

    private static var refreshTask: Task<Void, Never>?

    static func refresh(_ data: GarageData) {
        let prior = refreshTask
        refreshTask = Task {
            await prior?.value
            let defaults = UserDefaults.standard
            let show = defaults.bool(forKey: "trip.showCost") && !defaults.bool(forKey: "requireUnlock")
            for activity in Activity<TripActivityAttributes>.activities {
                let id = activity.attributes.carID
                guard data.cars.contains(where: { $0.id == id }) else {
                    await activity.end(nil, dismissalPolicy: .immediate)
                    continue
                }
                var state = activity.content.state
                var trip = TripState()
                trip.started[id] = state.started
                state.spending = show ? trip.costs(carID: id, entries: data.entries).formatted(.currency(code: "RUB")) : nil
                guard state != activity.content.state else { continue }
                await activity.update(ActivityContent(state: state, staleDate: nil))
            }
        }
    }

    static func end(started: Date) {
        let ids = Activity<TripActivityAttributes>.activities
            .filter { $0.content.state.started == started }
            .map(\.id)
        end(ids: Set(ids))
    }

    private static func end(ids: Set<String>) {
        guard !ids.isEmpty else { return }
        Task.detached {
            let activities = Activity<TripActivityAttributes>.activities.filter { ids.contains($0.id) }
            for activity in activities { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }
}
#endif

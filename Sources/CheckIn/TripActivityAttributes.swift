#if os(iOS)
import ActivityKit
import Foundation

struct TripActivityAttributes: ActivityAttributes {
    let carID: UUID

    struct ContentState: Codable, Hashable {
        let started: Date
        var spending: String?
    }
}
#endif

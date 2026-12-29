import ActivityKit
import Foundation

/// Kilit ekranındaki koşu kartının verisi. Uygulama yazar, Widget klasörü çizer.
@available(iOS 16.2, *)
struct RunAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var start: Date // süre buradan kendiliğinden sayar
        var running: Bool
        var seconds: Int
        var km: String
        var pace: String
        var kcal: Int
    }
}

@available(iOS 16.2, *)
enum LockScreen {
    static func show(_ s: RunAttributes.ContentState) {
        let content = ActivityContent(state: s, staleDate: nil)
        if let a = Activity<RunAttributes>.activities.first(where: { $0.activityState == .active }) {
            Task { await a.update(content) }
        } else if ActivityAuthorizationInfo().areActivitiesEnabled {
            _ = try? Activity<RunAttributes>.request(attributes: RunAttributes(), content: content, pushType: nil)
        }
    }

    static func end() {
        for a in Activity<RunAttributes>.activities {
            Task { await a.end(nil, dismissalPolicy: .immediate) }
        }
    }
}

import SwiftUI

@main
struct WeeklyAlarmApp: App {
    var body: some Scene {
        WindowGroup {
            WeeklyAlarmView()
                .preferredColorScheme(.dark)
        }
    }
}

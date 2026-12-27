import AlarmKit
import Foundation
import Observation

struct AlarmTone: Codable, Equatable, Sendable {
    let title: String
    var fileName: String? = nil

    static let system = AlarmTone(title: "System Alarm")
}

struct AlarmDay: Codable, Equatable, Identifiable, Sendable {
    let id: Int
    var hour: Int
    var minute: Int
    var isEnabled: Bool
    var tone: AlarmTone = .system

    var name: String { Self.weekdayNames[id - 1] }
    var shortName: String { String(name.prefix(3)) }
    var formattedTime: String { String(format: "%02d:%02d", hour, minute) }

    private static let weekdayNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
}

struct NextAlarm {
    let day: AlarmDay
    let date: Date
}

@MainActor
@Observable
final class AlarmStore {
    struct RingingAlarm {
        let id: UUID
        let day: AlarmDay
        var isSimulatorPreview = false

        @MainActor var isTest: Bool { id == AlarmEngine.testID }
    }

    private struct Plan: Codable {
        var days: [AlarmDay]
        var isArmed: Bool

        static let initial = Plan(days: [
            AlarmDay(id: 1, hour: 8, minute: 0, isEnabled: false),
            AlarmDay(id: 2, hour: 6, minute: 30, isEnabled: true),
            AlarmDay(id: 3, hour: 6, minute: 45, isEnabled: true),
            AlarmDay(id: 4, hour: 7, minute: 0, isEnabled: true),
            AlarmDay(id: 5, hour: 6, minute: 45, isEnabled: true),
            AlarmDay(id: 6, hour: 7, minute: 15, isEnabled: true),
            AlarmDay(id: 7, hour: 8, minute: 30, isEnabled: false),
        ], isArmed: false)
    }

    private enum ChangeError: LocalizedError {
        case busy
        case noEnabledDay
        case missingDay

        var errorDescription: String? {
            switch self {
            case .busy: "Wait for the current alarm change to finish."
            case .noEnabledDay: "Enable at least one day in Weekly Alarms first."
            case .missingDay: "This weekday could not be found."
            }
        }
    }

    private static let planKey = "weeklyAlarm.plan"
    private let engine = AlarmEngine()
    private var plan: Plan

    @ObservationIgnored private var previewTask: Task<Void, Never>?
    #if targetEnvironment(simulator)
    @ObservationIgnored private let simulatorSound = SimulatorAlarmSound()
    @ObservationIgnored private var simulatorTask: Task<Void, Never>?
    private var simulatorDate: Date?
    private var simulatorRinging: RingingAlarm?
    #endif
    private(set) var previewingDayID: Int?
    private(set) var isUpdating = false
    private var systemRinging: RingingAlarm?
    private var systemTestDate: Date?
    var errorMessage: String?

    var days: [AlarmDay] { plan.days }
    var isArmed: Bool { plan.isArmed }
    var alarmPermissionDenied: Bool { engine.authorizationState == .denied }
    var ringingAlarm: RingingAlarm? {
        #if targetEnvironment(simulator)
        return systemRinging ?? simulatorRinging
        #else
        return systemRinging
        #endif
    }
    var testDate: Date? {
        #if targetEnvironment(simulator)
        return systemTestDate ?? simulatorDate
        #else
        return systemTestDate
        #endif
    }
    var isSimulatorCountdown: Bool {
        #if targetEnvironment(simulator)
        return systemTestDate == nil && simulatorDate != nil
        #else
        return false
        #endif
    }

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.planKey),
           let saved = try? JSONDecoder().decode(Plan.self, from: data),
           saved.days.map(\.id) == Array(1...7),
           saved.days.allSatisfy({ (0..<24).contains($0.hour) && (0..<60).contains($0.minute) }) {
            plan = saved
        } else {
            plan = .initial
        }
    }

    func nextAlarm(after now: Date) -> NextAlarm? {
        guard isArmed else { return nil }
        let calendar = Calendar.autoupdatingCurrent
        return days.lazy.filter(\.isEnabled).compactMap { day -> NextAlarm? in
            let components = DateComponents(hour: day.hour, minute: day.minute, second: 0, weekday: day.id)
            guard let date = calendar.nextDate(after: now, matching: components, matchingPolicy: .nextTime) else {
                return nil
            }
            return NextAlarm(day: day, date: date)
        }.min { $0.date < $1.date }
    }

    func setArmed(_ armed: Bool) async {
        do {
            guard armed != plan.isArmed else { return }
            guard !armed || plan.days.contains(where: \.isEnabled) else { throw ChangeError.noEnabledDay }
            var next = plan
            next.isArmed = armed
            try await apply(next)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func save(_ day: AlarmDay) async throws {
        guard let index = plan.days.firstIndex(where: { $0.id == day.id }) else { throw ChangeError.missingDay }
        var next = plan
        next.days[index] = day
        if !next.days.contains(where: \.isEnabled) {
            next.isArmed = false
        }
        try await apply(next)
    }

    func importTone(from url: URL) async throws -> AlarmTone {
        try await engine.importTone(from: url)
    }

    func previewSound(for dayID: Int) {
        if previewingDayID == dayID {
            stopPreview()
            return
        }
        guard let day = days.first(where: { $0.id == dayID }) else { return }
        stopPreview()
        do {
            let duration = try engine.preview(day.tone)
            previewingDayID = dayID
            previewTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(duration))
                guard !Task.isCancelled else { return }
                self?.stopPreview()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func stopPreview() {
        previewTask?.cancel()
        previewTask = nil
        previewingDayID = nil
        engine.stopPreview()
    }

    func scheduleTest() async -> Bool {
        guard !isUpdating else { return false }
        isUpdating = true
        defer { isUpdating = false }
        #if targetEnvironment(simulator)
        cancelSimulatorTest()
        #endif
        stopPreview()
        do {
            try await engine.scheduleTest(after: 10, tone: .system)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func stopRinging() async {
        guard let ringingAlarm, !isUpdating else { return }
        #if targetEnvironment(simulator)
        if ringingAlarm.isSimulatorPreview {
            cancelSimulatorTest()
            return
        }
        #endif
        do {
            try engine.stop(id: ringingAlarm.id)
            systemRinging = nil
            if !ringingAlarm.isTest {
                await setArmed(false)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func observeAlarms() async {
        await engine.collectUpdates { [weak self] alarms in
            self?.readAlarms(alarms)
        }
    }

    #if targetEnvironment(simulator)
    func scheduleSimulatorTest() {
        guard systemRinging == nil, systemTestDate == nil else { return }
        cancelSimulatorTest()
        stopPreview()
        let date = Date.now.addingTimeInterval(10)
        simulatorDate = date
        simulatorTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(10))
                guard let self, !Task.isCancelled else { return }
                self.simulatorDate = nil
                try self.simulatorSound.play()
                let calendar = Calendar.autoupdatingCurrent
                let alarm = AlarmDay(
                    id: calendar.component(.weekday, from: date),
                    hour: calendar.component(.hour, from: date),
                    minute: calendar.component(.minute, from: date),
                    isEnabled: true,
                    tone: AlarmTone(title: "Preview Tone")
                )
                self.simulatorRinging = RingingAlarm(id: UUID(), day: alarm, isSimulatorPreview: true)
            } catch is CancellationError {
                return
            } catch {
                self?.errorMessage = "The simulator preview sound could not be played."
            }
        }
    }

    func cancelSimulatorTest() {
        simulatorTask?.cancel()
        simulatorTask = nil
        simulatorDate = nil
        simulatorRinging = nil
        simulatorSound.stop()
    }
    #endif

    func repairSchedule() async {
        guard !isUpdating, ringingAlarm == nil else { return }
        if engine.authorizationState != .authorized {
            if plan.isArmed {
                var off = plan
                off.isArmed = false
                persist(off)
                errorMessage = "Allow alarms for Weekly Alarm in Settings, then turn Alarm Switch on again."
            }
            return
        }

        isUpdating = true
        defer { isUpdating = false }
        do {
            try await engine.reconcile(days: plan.days, armed: plan.isArmed)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func apply(_ next: Plan) async throws {
        guard !isUpdating else { throw ChangeError.busy }
        isUpdating = true
        defer { isUpdating = false }
        if next.isArmed || plan.isArmed {
            stopPreview()
            try await engine.reconcile(days: next.days, armed: next.isArmed)
        }
        persist(next)
    }

    private func persist(_ next: Plan) {
        plan = next
        if let data = try? JSONEncoder().encode(next) {
            UserDefaults.standard.set(data, forKey: Self.planKey)
        }
    }

    private func readAlarms(_ alarms: [Alarm]) {
        let test = alarms.first { $0.id == AlarmEngine.testID }
        if let test, test.state == .scheduled, case .fixed(let date) = test.schedule {
            systemTestDate = date
        } else {
            systemTestDate = nil
        }
        systemRinging = alarms.lazy.filter { $0.state == .alerting }.compactMap { alarm -> RingingAlarm? in
            if alarm.id == AlarmEngine.testID {
                let date: Date
                if case .fixed(let scheduled) = alarm.schedule { date = scheduled } else { date = .now }
                let calendar = Calendar.autoupdatingCurrent
                let day = AlarmDay(
                    id: calendar.component(.weekday, from: date),
                    hour: calendar.component(.hour, from: date),
                    minute: calendar.component(.minute, from: date),
                    isEnabled: true,
                    tone: self.engine.testTone
                )
                return RingingAlarm(id: alarm.id, day: day)
            }
            guard let weekday = AlarmEngine.weekday(for: alarm.id),
                  let day = self.days.first(where: { $0.id == weekday }) else { return nil }
            return RingingAlarm(id: alarm.id, day: day)
        }.first
        if systemRinging != nil {
            #if targetEnvironment(simulator)
            cancelSimulatorTest()
            #endif
            stopPreview()
        }
    }
}

import ActivityKit
import AlarmKit
import AVFoundation
import Foundation
import Observation
import SwiftUI

@MainActor
@Observable
final class AlarmEngine {
    private struct Metadata: AlarmMetadata {}

    private struct Registration: Codable, Equatable {
        let title: String
        let schedule: Alarm.Schedule
        let tone: AlarmTone
    }

    private struct Change {
        let id: UUID
        let before: Registration?
        let after: Registration?
    }

    enum EngineError: LocalizedError {
        case accessDenied
        case changesInProgress
        case missingAudio
        case unreadableAudio
        case systemPreviewUnavailable
        case inconsistentSchedule

        var errorDescription: String? {
            switch self {
            case .accessDenied:
                "Allow alarms for Weekly Alarm in Settings."
            case .changesInProgress:
                "An alarm change is already in progress. Try again in a moment."
            case .missingAudio:
                "This alarm sound is no longer on this device. Choose another sound."
            case .unreadableAudio:
                "This file couldn’t be read as an audio clip. Choose another audio file."
            case .systemPreviewUnavailable:
                "Use Test Alarm in Settings to hear the system alarm sound."
            case .inconsistentSchedule:
                "The alarm changes could not be restored. Toggle Alarm Switch or save the alarm again to retry."
            }
        }
    }

    static let testID = UUID(uuid: (0xBD, 0x72, 0xA2, 0x50, 0x88, 0x70, 0x48, 0x71, 0xB4, 0xAB, 0, 0, 0, 0, 0, 255))
    private static let registrationKey = "alarmKitRegistrations"

    @ObservationIgnored private let manager = AlarmManager.shared
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var previewPlayer: AVAudioPlayer?
    @ObservationIgnored private var isChangingAlarms = false
    private var registrations: [UUID: Registration]

    var authorizationState: AlarmManager.AuthorizationState { manager.authorizationState }
    var testTone: AlarmTone { registrations[Self.testID]?.tone ?? .system }

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.registrationKey),
           let saved = try? JSONDecoder().decode([UUID: Registration].self, from: data) {
            registrations = saved
        } else {
            registrations = [:]
        }
    }

    private static func id(for weekday: Int) -> UUID {
        UUID(uuid: (0xBD, 0x72, 0xA2, 0x50, 0x88, 0x70, 0x48, 0x71, 0xB4, 0xAB, 0, 0, 0, 0, 0, UInt8(weekday)))
    }

    static func weekday(for id: UUID) -> Int? {
        (1...7).first { Self.id(for: $0) == id }
    }

    func reconcile(days: [AlarmDay], armed: Bool) async throws {
        guard !isChangingAlarms else { throw EngineError.changesInProgress }
        isChangingAlarms = true
        defer { isChangingAlarms = false }

        let enabledDays = armed ? days.filter(\.isEnabled) : []
        if enabledDays.isEmpty && manager.authorizationState != .authorized { return }
        try await authorize()

        let alarms = try manager.alarms
        let weekdays: [Locale.Weekday] = [.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday]
        let changes = (1...7).compactMap { weekday -> Change? in
            let id = Self.id(for: weekday)
            let before = alarms.first(where: { $0.id == id })?.schedule.map { schedule in
                Registration(
                    title: registrations[id]?.title ?? "Weekly Alarm",
                    schedule: schedule,
                    tone: registrations[id]?.tone ?? .system
                )
            }
            let after = enabledDays.first(where: { $0.id == weekday }).map { day in
                Registration(
                    title: "Weekly Alarm",
                    schedule: .relative(.init(
                        time: .init(hour: day.hour, minute: day.minute),
                        repeats: .weekly([weekdays[weekday - 1]])
                    )),
                    tone: day.tone
                )
            }
            return before == after ? nil : Change(id: id, before: before, after: after)
        }

        // Validate new sounds before changing any alarms already registered with the system.
        for change in changes {
            if let tone = change.after?.tone { _ = try sound(for: tone) }
        }

        var attempted: [Change] = []
        do {
            for change in changes {
                attempted.append(change)
                try await apply(change.after, id: change.id)
            }
        } catch {
            var restoredAll = true
            for change in attempted.reversed() {
                do {
                    try await apply(change.before, id: change.id)
                } catch {
                    restoredAll = false
                }
            }
            if !restoredAll { throw EngineError.inconsistentSchedule }
            throw error
        }
    }

    func scheduleTest(after seconds: TimeInterval, tone: AlarmTone) async throws {
        guard !isChangingAlarms else { throw EngineError.changesInProgress }
        isChangingAlarms = true
        defer { isChangingAlarms = false }
        try await authorize()
        _ = try sound(for: tone)
        let registration = Registration(
            title: "Weekly Alarm Test",
            schedule: .fixed(Date().addingTimeInterval(seconds)),
            tone: tone
        )
        try await apply(registration, id: Self.testID)
    }

    func stop(id: UUID) throws {
        guard try manager.alarms.first(where: { $0.id == id })?.state == .alerting else { return }
        do {
            try manager.stop(id: id)
        } catch {
            // The daemon can complete an operation even if the client receives an error.
            guard let alarms = try? manager.alarms,
                  !alarms.contains(where: { $0.id == id && $0.state == .alerting }) else { throw error }
        }
    }

    func collectUpdates(_ update: @escaping @MainActor ([Alarm]) -> Void) async {
        if let alarms = try? manager.alarms { update(alarms) }
        for await alarms in manager.alarmUpdates { update(alarms) }
    }

    private func authorize() async throws {
        switch manager.authorizationState {
        case .authorized:
            return
        case .notDetermined:
            guard try await AlarmManager.shared.requestAuthorization() == .authorized else { throw EngineError.accessDenied }
        case .denied:
            throw EngineError.accessDenied
        @unknown default:
            throw EngineError.accessDenied
        }
    }

    private func apply(_ registration: Registration?, id: UUID) async throws {
        let registered = try manager.alarms.first(where: { $0.id == id })
        if let registration, registered?.schedule == registration.schedule, registrations[id] == registration { return }
        if registered?.state == .alerting { try stop(id: id) }
        if try manager.alarms.contains(where: { $0.id == id }) {
            do {
                try manager.cancel(id: id)
            } catch {
                guard let alarms = try? manager.alarms,
                      !alarms.contains(where: { $0.id == id }) else { throw error }
            }
        }
        saveRegistration(nil, for: id)
        guard let registration else { return }

        let alertTitle = LocalizedStringResource(stringLiteral: registration.title)
        let alert: AlarmPresentation.Alert
        if #available(iOS 26.1, *) {
            alert = .init(title: alertTitle)
        } else {
            alert = .init(title: alertTitle, stopButton: .init(text: "Stop", textColor: .white, systemImageName: "stop.fill"))
        }
        let attributes = AlarmAttributes(
            presentation: AlarmPresentation(alert: alert),
            metadata: Metadata(),
            tintColor: Color(red: 0.97, green: 0.71, blue: 0.47)
        )
        let configuration = AlarmManager.AlarmConfiguration.alarm(
            schedule: registration.schedule,
            attributes: attributes,
            sound: try sound(for: registration.tone)
        )
        do {
            _ = try await AlarmManager.shared.schedule(id: id, configuration: configuration)
        } catch {
            guard let alarms = try? manager.alarms,
                  alarms.contains(where: { $0.id == id && $0.schedule == registration.schedule }) else { throw error }
        }
        saveRegistration(registration, for: id)
    }

    private func saveRegistration(_ registration: Registration?, for id: UUID) {
        registrations[id] = registration
        if let data = try? JSONEncoder().encode(registrations) {
            defaults.set(data, forKey: Self.registrationKey)
        }
    }

    private func sound(for tone: AlarmTone) throws -> AlertConfiguration.AlertSound {
        guard let name = tone.fileName else { return .default }
        _ = try Self.soundURL(fileName: name)
        return .named(name)
    }

    func importTone(from url: URL) async throws -> AlarmTone {
        let title = url.deletingPathExtension().lastPathComponent
        let fileName = try await Task.detached(priority: .userInitiated) {
            try Self.createClip(from: url)
        }.value
        return AlarmTone(title: title.isEmpty ? "Imported Audio" : title, fileName: fileName)
    }

    @discardableResult
    func preview(_ tone: AlarmTone) throws -> TimeInterval {
        stopPreview()
        guard let name = tone.fileName else { throw EngineError.systemPreviewUnavailable }
        let player = try AVAudioPlayer(contentsOf: Self.soundURL(fileName: name))
        let audioSession = AVAudioSession.sharedInstance()
        try audioSession.setCategory(.playback, options: .mixWithOthers)
        try audioSession.setActive(true)
        guard player.play() else {
            try? audioSession.setActive(false, options: .notifyOthersOnDeactivation)
            throw EngineError.unreadableAudio
        }
        previewPlayer = player
        return player.duration
    }

    func stopPreview() {
        guard let previewPlayer else { return }
        previewPlayer.stop()
        self.previewPlayer = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    nonisolated private static func soundDirectory() throws -> URL {
        try FileManager.default.url(for: .libraryDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("Sounds", isDirectory: true)
    }

    nonisolated private static func soundURL(fileName: String) throws -> URL {
        guard fileName == (fileName as NSString).lastPathComponent, fileName.hasSuffix(".caf") else {
            throw EngineError.missingAudio
        }
        let url = try soundDirectory().appendingPathComponent(fileName)
        guard FileManager.default.fileExists(atPath: url.path) else { throw EngineError.missingAudio }
        return url
    }

    nonisolated private static func createClip(from url: URL) throws -> String {
        guard url.isFileURL else { throw EngineError.unreadableAudio }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        let source: AVAudioFile
        do {
            source = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: true)
        } catch {
            throw EngineError.unreadableAudio
        }
        let format = source.processingFormat
        guard source.length > 0, format.channelCount <= 2, format.sampleRate > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_384) else {
            throw EngineError.unreadableAudio
        }

        let directory = try soundDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileName = UUID().uuidString + ".caf"
        let destination = directory.appendingPathComponent(fileName)
        do {
            // Alarm sounds must be short. Leave headroom under the system sound duration limit.
            let frames = min(source.length, AVAudioFramePosition(format.sampleRate * 29.5))
            let clip = try AVAudioFile(
                forWriting: destination,
                settings: format.settings,
                commonFormat: .pcmFormatInt16,
                interleaved: true
            )
            while source.framePosition < frames {
                let remaining = AVAudioFrameCount(min(frames - source.framePosition, AVAudioFramePosition(buffer.frameCapacity)))
                try source.read(into: buffer, frameCount: remaining)
                guard buffer.frameLength > 0 else { break }
                try clip.write(from: buffer)
            }
            guard clip.framePosition > 0 else { throw EngineError.unreadableAudio }
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: destination.path)
            return fileName
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }
}

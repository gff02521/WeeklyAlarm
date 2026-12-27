import SwiftUI

struct WeeklyAlarmView: View {
    private enum Screen {
        case clock
        case week
        case settings
    }

    private struct EditRequest: Identifiable {
        let day: AlarmDay
        let opensSound: Bool
        var id: Int { day.id }
    }

    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var store = AlarmStore()
    @State private var screen = Screen.clock
    @State private var editor: EditRequest?

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                let layout = Layout(geometry: geometry, regularWidth: widthClass == .regular)
                TimelineView(.periodic(from: .now, by: store.testDate == nil ? 15 : 1)) { context in
                    VStack(spacing: 0) {
                        if let date = store.testDate, store.ringingAlarm == nil {
                            let seconds = max(0, Int(ceil(date.timeIntervalSince(context.date))))
                            let label = store.isSimulatorCountdown ? "Ringing preview" : "Test alarm"
                            Text(seconds > 0 ? "\(label) in \(seconds)s" : "\(label) starting")
                                .font(.footnote.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(homeAccent)
                                .padding(.vertical, 5)
                                .accessibilityIdentifier("test-alarm-countdown")
                        }
                        screenContent(layout: layout, now: context.date)
                    }
                }
                .toolbar {
                    if store.ringingAlarm == nil {
                        if screen == .settings || screen == .week && !layout.hasSpread {
                            ToolbarItem(placement: .topBarLeading) {
                                Button {
                                    if screen == .week { store.stopPreview() }
                                    screen = .clock
                                } label: {
                                    Label("Clock", systemImage: "chevron.left")
                                }
                                .accessibilityIdentifier("back-to-clock")
                            }
                        } else {
                            ToolbarItem(placement: .topBarLeading) {
                                Button {
                                    store.stopPreview()
                                    screen = .settings
                                } label: {
                                    Label("Settings", systemImage: "gearshape")
                                }
                                .accessibilityIdentifier("settings")
                            }
                            if !layout.hasSpread {
                                ToolbarItem(placement: .topBarTrailing) {
                                    Button {
                                        screen = .week
                                    } label: {
                                        Label("Weekly Alarms", systemImage: "list.bullet")
                                    }
                                    .accessibilityIdentifier("weekly-alarms")
                                }
                            }
                        }
                    }
                }
            }
            .background(Color(white: 0.032).ignoresSafeArea())
            .navigationTitle(navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(store.ringingAlarm == nil ? .visible : .hidden, for: .navigationBar)
            .tint(homeAccent)
        }
        .sheet(item: $editor) { request in
            AlarmEditorView(
                day: request.day,
                showsSoundPickerFirst: request.opensSound,
                onImport: { try await store.importTone(from: $0) },
                onSave: { try await store.save($0) }
            )
            .tint(homeAccent)
        }
        .alert("Weekly Alarm", isPresented: errorIsPresented) {
            if store.alarmPermissionDenied {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            }
            Button("OK", role: .cancel) { store.errorMessage = nil }
        } message: {
            Text(store.errorMessage ?? "")
        }
        .task { await store.observeAlarms() }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active {
                Task { await store.repairSchedule() }
            } else if phase == .background {
                store.stopPreview()
                #if targetEnvironment(simulator)
                store.cancelSimulatorTest()
                #endif
            }
        }
        .onChange(of: store.ringingAlarm?.id) { _, id in
            if id != nil { editor = nil }
        }
    }

    @ViewBuilder
    private func screenContent(layout: Layout, now: Date) -> some View {
        if let ringing = store.ringingAlarm {
            RingingPane(
                alarm: ringing.day,
                onStop: { Task { await store.stopRinging() } },
                wide: layout.isLandscape,
                isPreview: ringing.isSimulatorPreview
            )
        } else if screen == .settings {
            settings(layout: layout)
        } else {
            let next = store.nextAlarm(after: now)
            if let split = layout.columns {
                HStack(spacing: split.clearance) {
                    clock(layout: layout, next: next)
                        .frame(width: split.leading)
                    week(next: next)
                        .frame(maxHeight: .infinity, alignment: .center)
                }
            } else if let split = layout.rows {
                VStack(spacing: split.clearance) {
                    clock(layout: layout, next: next)
                        .frame(height: split.leading)
                    week(next: next, compact: true)
                }
            } else if screen == .week {
                week(next: next)
            } else {
                clock(layout: layout, next: next)
            }
        }
    }

    private func clock(layout: Layout, next: NextAlarm?) -> some View {
        ClockPane(
            isArmed: store.isArmed,
            next: next,
            onToggle: { armed in Task { await store.setArmed(armed) } },
            onEdit: { openEditor(dayID: $0, showsSound: false) },
            onChooseSound: { openEditor(dayID: $0, showsSound: true) },
            compact: layout.isShort || layout.rows != nil,
            flipClock: layout.isLandscape && !layout.hasSpread
        )
        .disabled(store.isUpdating)
    }

    private func week(next: NextAlarm?, compact: Bool = false) -> some View {
        WeeklyPane(
            days: store.days,
            nextDayID: next?.day.id,
            onEdit: { openEditor(dayID: $0, showsSound: false) },
            onChooseSound: { openEditor(dayID: $0, showsSound: true) },
            onPreview: { store.previewSound(for: $0) },
            previewingDayID: store.previewingDayID,
            compact: compact
        )
        .padding(.horizontal, 20)
    }

    private func settings(layout: Layout) -> some View {
        Form {
            Section {
                Button {
                    Task {
                        if await store.scheduleTest() { screen = .clock }
                    }
                } label: {
                    Label("Test Alarm", systemImage: "bell.badge")
                }
                .accessibilityIdentifier("test-alarm")
                .disabled(store.isUpdating)
            } footer: {
                Text("Schedules a one-time alarm with the system sound in 10 seconds.")
            }
            #if targetEnvironment(simulator)
            Section {
                Button {
                    store.scheduleSimulatorTest()
                    screen = .clock
                } label: {
                    Label("Preview Ringing", systemImage: "speaker.wave.2")
                }
                .accessibilityIdentifier("preview-ringing")
                .disabled(store.isUpdating || store.testDate != nil)
            } footer: {
                Text("Plays a preview tone in 10 seconds while the simulator app stays open.")
            }
            #endif
        }
        .scrollContentBackground(.hidden)
        .padding(.leading, layout.columns.map { $0.leading + $0.clearance } ?? 0)
    }

    private var errorIsPresented: Binding<Bool> {
        Binding(
            get: { store.errorMessage != nil },
            set: { if !$0 { store.errorMessage = nil } }
        )
    }

    private var navigationTitle: String {
        if store.ringingAlarm != nil { return "" }
        switch screen {
        case .clock: return "Weekly Alarm"
        case .week: return ""
        case .settings: return "Settings"
        }
    }

    private func openEditor(dayID: Int, showsSound: Bool) {
        guard let day = store.days.first(where: { $0.id == dayID }) else { return }
        store.stopPreview()
        editor = EditRequest(day: day, opensSound: showsSound)
    }
}

private let homeAccent = Color(red: 1, green: 0.81, blue: 0.53)

private struct Layout {
    struct Split {
        let leading: CGFloat
        let clearance: CGFloat
    }

    let isLandscape: Bool
    let isShort: Bool
    let columns: Split?
    let rows: Split?

    var hasSpread: Bool { columns != nil || rows != nil }

    init(geometry: GeometryProxy, regularWidth: Bool) {
        let size = geometry.size
        let fold = Self.fold(in: geometry)
        isLandscape = size.width > size.height * 1.14
        isShort = size.height < 620

        if size.width >= 620 && isLandscape && (regularWidth || fold != nil) {
            let verticalFold = fold.flatMap { $0.height > $0.width ? $0 : nil }
            let center = verticalFold?.midX ?? size.width / 2
            let clearance = max(20, (verticalFold?.width ?? 0) / 2 + 12)
            let leading = max(240, min(center - clearance, size.width - 240 - 2 * clearance))
            columns = Split(leading: leading, clearance: 2 * clearance)
            rows = nil
        } else if size.width >= 540 && size.height >= 650 && (regularWidth || fold != nil) {
            let horizontalFold = fold.flatMap { $0.width > $0.height ? $0 : nil }
            let top = horizontalFold.map { $0.midY - max(15, $0.height / 2 + 12) } ?? size.height * 0.42
            let clearance = max(14, (horizontalFold?.height ?? 0) + 24)
            columns = nil
            rows = Split(leading: max(200, min(top, size.height - clearance - 245)), clearance: clearance)
        } else {
            columns = nil
            rows = nil
        }
    }

    private static func fold(in geometry: GeometryProxy) -> CGRect? {
        if #available(iOS 27.1, *) {
            return geometry.reservedRegions(kind: .division, options: .includeInactive).first?.frame
        }
        return nil
    }
}

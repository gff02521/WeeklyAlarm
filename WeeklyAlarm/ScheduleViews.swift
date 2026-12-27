import SwiftUI
import UniformTypeIdentifiers

private let scheduleAccent = Color(red: 1, green: 0.82, blue: 0.53)

struct WeeklyPane: View {
    let days: [AlarmDay]
    let nextDayID: Int?
    let onEdit: (Int) -> Void
    let onChooseSound: (Int) -> Void
    let onPreview: (Int) -> Void
    let previewingDayID: Int?
    var compact = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: compact ? 8 : 12) {
                Text("Weekly Alarms")
                    .font((compact ? Font.title2 : .largeTitle).weight(.bold))
                    .accessibilityAddTraits(.isHeader)

                VStack(spacing: 0) {
                    Divider()
                    ForEach(days) { day in
                        WeeklyAlarmRow(
                            day: day,
                            isNext: day.id == nextDayID,
                            isPreviewing: day.id == previewingDayID,
                            onEdit: { onEdit(day.id) },
                            onChooseSound: { onChooseSound(day.id) },
                            onPreview: { onPreview(day.id) },
                            compact: compact
                        )
                        Divider()
                    }
                }
            }
            .padding(.vertical, compact ? 8 : 12)
        }
        .scrollIndicators(.hidden)
    }
}

private struct WeeklyAlarmRow: View {
    let day: AlarmDay
    let isNext: Bool
    let isPreviewing: Bool
    let onEdit: () -> Void
    let onChooseSound: () -> Void
    let onPreview: () -> Void
    let compact: Bool

    @ScaledMetric(relativeTo: .subheadline) private var dayWidth = 38.0

    var body: some View {
        HStack(spacing: 4) {
            Button(action: onEdit) {
                HStack(spacing: 8) {
                    Text(day.shortName.uppercased())
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isNext ? scheduleAccent : .secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .frame(width: dayWidth, alignment: .leading)

                    if day.isEnabled {
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                time
                                soundTitle.fixedSize()
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                time
                                soundTitle
                            }
                        }
                    } else {
                        Text("Off")
                            .font(.headline)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.leading, 8)
                .frame(maxWidth: .infinity, minHeight: compact ? 51 : 60, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("\(day.name) alarm"))
            .accessibilityValue(accessibilityValue)
            .accessibilityHint("Edit time and sound")
            .accessibilityIdentifier("weekly.edit.\(day.id)")

            Button(action: onChooseSound) {
                ToneBadge(tone: day.tone)
                    .padding(4)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Choose \(day.name) sound"))
            .accessibilityValue(day.tone.title)
            .accessibilityIdentifier("weekly.sound.\(day.id)")

            Button(action: onPreview) {
                Image(systemName: isPreviewing ? "pause.fill" : "play.fill")
                    .font(.system(.subheadline, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(day.tone.fileName == nil ? 0.3 : 1)
            .disabled(day.tone.fileName == nil)
            .accessibilityLabel(previewLabel)
            .accessibilityValue(day.name)
            .accessibilityIdentifier("weekly.preview.\(day.id)")
        }
        .background(isNext ? scheduleAccent.opacity(0.07) : .clear)
    }

    private var time: some View {
        Text(day.formattedTime)
            .font(.title2.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(isNext ? scheduleAccent : .primary)
            .lineLimit(1)
            .minimumScaleFactor(0.65)
    }

    private var soundTitle: some View {
        Text(day.tone.title)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }

    private var accessibilityValue: Text {
        guard day.isEnabled else { return Text("Off") }
        if isNext {
            return Text("\(day.formattedTime), \(day.tone.title), next alarm")
        }
        return Text("\(day.formattedTime), \(day.tone.title)")
    }

    private var previewLabel: Text {
        if day.tone.fileName == nil { return Text("System sound preview unavailable") }
        return isPreviewing ? Text("Stop sound preview") : Text("Play sound preview")
    }
}

private struct ToneBadge: View {
    let tone: AlarmTone

    var body: some View {
        Image(systemName: tone.fileName == nil ? "bell.fill" : "music.note")
            .font(.system(.subheadline, weight: .medium))
            .foregroundStyle(tone.fileName == nil ? Color.secondary : scheduleAccent)
            .frame(width: 34, height: 34)
            .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(.white.opacity(0.12))
            }
            .accessibilityHidden(true)
    }
}

struct AlarmEditorView: View {
    let showsSoundPickerFirst: Bool
    let onImport: @MainActor (URL) async throws -> AlarmTone
    let onSave: @MainActor (AlarmDay) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draft: AlarmDay
    @State private var importedTones: [AlarmTone]
    @State private var isPickingFile = false
    @State private var isImporting = false
    @State private var isSaving = false
    @State private var presentedError: EditorError?

    init(
        day: AlarmDay,
        showsSoundPickerFirst: Bool,
        onImport: @escaping @MainActor (URL) async throws -> AlarmTone,
        onSave: @escaping @MainActor (AlarmDay) async throws -> Void
    ) {
        self.showsSoundPickerFirst = showsSoundPickerFirst
        self.onImport = onImport
        self.onSave = onSave
        _draft = State(initialValue: day)
        _importedTones = State(initialValue: day.tone == .system ? [] : [day.tone])
    }

    var body: some View {
        NavigationStack {
            if showsSoundPickerFirst {
                soundForm
                    .toolbar { editorToolbar }
            } else {
                alarmForm
                    .toolbar { editorToolbar }
            }
        }
        .tint(scheduleAccent)
        .fileImporter(isPresented: $isPickingFile, allowedContentTypes: [.audio], onCompletion: importSound)
        .interactiveDismissDisabled(isSaving || isImporting)
        .alert(item: $presentedError) { error in
            Alert(title: Text(error.title), message: Text(error.message), dismissButton: .default(Text("OK")))
        }
    }

    private var alarmForm: some View {
        Form {
            Section {
                DatePicker("Alarm time", selection: time, displayedComponents: .hourAndMinute)
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .environment(\.locale, Locale(identifier: "en_GB"))
                    .environment(\.calendar, Self.editorCalendar)
                    .environment(\.timeZone, .gmt)
                    .accessibilityLabel("Alarm time")
                    .accessibilityIdentifier("alarm.time")
                    .frame(maxWidth: .infinity)
            }
            Section {
                Toggle("Alarm", isOn: $draft.isEnabled)
                    .accessibilityIdentifier("alarm.enabled")

                NavigationLink {
                    soundForm
                } label: {
                    LabeledContent("Sound", value: draft.tone.title)
                }
                .accessibilityIdentifier("alarm.chooseSound")
            }
        }
        .navigationTitle("\(draft.name) Alarm")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(isSaving || isImporting)
    }

    private var soundForm: some View {
        Form {
            Section {
                toneChoice(.system)
                ForEach(importedTones.indices, id: \.self) { index in
                    toneChoice(importedTones[index])
                }
            }
            Section {
                Button {
                    isPickingFile = true
                } label: {
                    Label("Import Audio File", systemImage: "folder")
                }
                .accessibilityIdentifier("alarm.importSound")
                if isImporting {
                    ProgressView("Importing Audio…")
                }
            }
        }
        .navigationTitle("\(draft.name) Sound")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(isSaving || isImporting)
    }

    private func toneChoice(_ tone: AlarmTone) -> some View {
        let isSelected = draft.tone == tone
        return Button {
            draft.tone = tone
        } label: {
            HStack(spacing: 12) {
                ToneBadge(tone: tone)
                Text(tone.title)
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                if isSelected {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(scheduleAccent)
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(tone == .system ? "alarm.systemTone" : "alarm.importedTone")
    }

    @ToolbarContentBuilder private var editorToolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Cancel", role: .cancel) { dismiss() }
                .disabled(isSaving || isImporting)
                .accessibilityIdentifier("alarm.cancel")
        }
        ToolbarItem(placement: .confirmationAction) {
            Button("Done", action: save)
                .fontWeight(.semibold)
                .disabled(isSaving || isImporting)
                .accessibilityIdentifier("alarm.done")
        }
    }

    private static var editorCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }

    private var time: Binding<Date> {
        let calendar = Self.editorCalendar
        let base = Date(timeIntervalSinceReferenceDate: 0)
        return Binding {
            calendar.date(bySettingHour: draft.hour, minute: draft.minute, second: 0, of: base) ?? base
        } set: { date in
            let parts = calendar.dateComponents([.hour, .minute], from: date)
            draft.hour = parts.hour ?? draft.hour
            draft.minute = parts.minute ?? draft.minute
        }
    }

    private func importSound(_ result: Result<URL, Error>) {
        isImporting = true
        Task {
            defer { isImporting = false }
            do {
                let tone = try await onImport(result.get())
                if !importedTones.contains(tone) {
                    importedTones.append(tone)
                }
                draft.tone = tone
            } catch {
                presentedError = EditorError(title: "Audio Import Failed", message: error.localizedDescription)
            }
        }
    }

    private func save() {
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                try await onSave(draft)
                dismiss()
            } catch {
                presentedError = EditorError(title: "Couldn’t Save Alarm", message: error.localizedDescription)
            }
        }
    }

    private struct EditorError: Identifiable {
        let title: String
        let message: String
        var id: String { title }
    }
}

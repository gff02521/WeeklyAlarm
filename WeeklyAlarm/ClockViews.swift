import SwiftUI

struct ClockPane: View {
    let isArmed: Bool
    let next: NextAlarm?
    let onToggle: @MainActor @Sendable (Bool) -> Void
    let onEdit: (Int) -> Void
    let onChooseSound: (Int) -> Void
    var compact = false
    var flipClock = false

    var body: some View {
        Group {
            if flipClock {
                HStack(spacing: 28) {
                    clockFace
                    controls
                        .frame(maxWidth: 282)
                }
            } else {
                VStack(spacing: 0) {
                    clockFace
                    controls
                }
            }
        }
        .padding(.horizontal, compact ? 16 : 24)
        .padding(.bottom, compact ? 8 : 20)
    }

    private var clockFace: some View {
        GeometryReader { geometry in
            let dialWidth = min(geometry.size.width, geometry.size.height, compact ? 250 : 318)
            TimelineView(.periodic(from: .now, by: 1)) { context in
                if flipClock {
                    FlipClock(date: context.date)
                        .frame(maxWidth: 360)
                } else {
                    AnalogDial(date: context.date, alarmDate: isArmed ? next?.date : nil)
                        .frame(width: max(0, dialWidth), height: max(0, dialWidth))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var controls: some View {
        VStack(spacing: compact ? 8 : 12) {
            if isArmed, let next {
                nextAlarm(next)
            }

            Toggle(isOn: Binding(get: { isArmed }, set: onToggle)) {
                Text("Alarm Switch")
                    .font(.subheadline.weight(.semibold))
            }
            .tint(ClockPalette.accent)
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
            .glassEffect(.regular, in: .capsule)
            .frame(maxWidth: 212)
            .accessibilityIdentifier("alarm-master-switch")

            Text(status)
                .font(.caption.weight(.medium))
                .foregroundStyle(isArmed ? ClockPalette.accent : .secondary)
                .accessibilityHidden(true)
        }
        .padding(.top, 6)
        .frame(maxWidth: .infinity)
    }

    private var status: String {
        if !isArmed { return "OFF" }
        if next == nil { return "No alarms scheduled" }
        return "ON"
    }

    private func nextAlarm(_ next: NextAlarm) -> some View {
        HStack(spacing: 8) {
            Button {
                onEdit(next.day.id)
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text("NEXT ALARM")
                        .font(.caption2.weight(.semibold))
                        .tracking(0.65)
                        .foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(next.day.shortName.uppercased())
                            .font(.subheadline.weight(.semibold))
                        Text(next.day.formattedTime)
                            .font(.system(.title, design: .default, weight: .semibold))
                            .monospacedDigit()
                    }
                    .foregroundStyle(ClockPalette.accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity, minHeight: 51, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Next alarm, \(next.day.name), \(next.day.formattedTime)")
            .accessibilityHint("Edit the alarm time")
            .accessibilityIdentifier("next-alarm-time")

            Button {
                onChooseSound(next.day.id)
            } label: {
                AlarmSoundTile(tone: next.day.tone)
                    .frame(width: 40, height: 40)
                    .frame(width: 48, height: 48)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Sound for \(next.day.name), \(next.day.tone.title)")
            .accessibilityHint("Choose an alarm sound")
            .accessibilityIdentifier("next-alarm-sound")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, compact ? 4 : 8)
        .background(alignment: .top) { Rectangle().fill(.white.opacity(0.16)).frame(height: 1) }
        .background(alignment: .bottom) { Rectangle().fill(.white.opacity(0.16)).frame(height: 1) }
        .frame(maxWidth: 282)
    }
}

struct RingingPane: View {
    let alarm: AlarmDay
    let onStop: () -> Void
    var wide = false
    var isPreview = false

    var body: some View {
        GeometryReader { geometry in
            let artworkSize = max(0, min(318, geometry.size.width - 40, geometry.size.height - (wide ? 55 : 206)))

            Group {
                if wide {
                    HStack(spacing: 32) {
                        media(size: min(artworkSize, geometry.size.width * 0.4))
                        VStack(spacing: 23) {
                            heading
                            stopButton
                        }
                        .frame(maxWidth: .infinity)
                    }
                } else {
                    VStack(spacing: 16) {
                        heading
                        Spacer(minLength: 0)
                        media(size: artworkSize)
                        Spacer(minLength: 0)
                        stopButton
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .padding(.bottom, 20)
        }
    }

    private var heading: some View {
        VStack(spacing: 2) {
            Text(isPreview ? "Ringing Preview" : "Alarm")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(alarm.formattedTime)
                .font(.system(size: 48, weight: .semibold))
                .monospacedDigit()
                .tracking(-2)
                .foregroundStyle(ClockPalette.accent)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private func media(size: CGFloat) -> some View {
        VStack(spacing: 15) {
            Image("Dawn")
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(.rect(cornerRadius: 22))
                .accessibilityHidden(true)
            Text(alarm.tone.title)
                .font(.title2.weight(.semibold))
                .lineLimit(2)
                .multilineTextAlignment(.center)
        }
    }

    private var stopButton: some View {
        Button(action: onStop) {
            Label("Stop", systemImage: "stop.fill")
                .font(.body.weight(.semibold))
                .foregroundStyle(.black)
                .frame(maxWidth: 280, minHeight: 55)
                .background(ClockPalette.accent, in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("stop-ringing")
    }
}

private struct AlarmSoundTile: View {
    let tone: AlarmTone

    var body: some View {
        Image(systemName: tone.fileName == nil ? "bell.fill" : "waveform")
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(ClockPalette.accent)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.white.opacity(0.1), in: .rect(cornerRadius: 9))
            .overlay {
                RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(.white.opacity(0.14), lineWidth: 1)
            }
            .accessibilityHidden(true)
    }
}

private struct AnalogDial: View {
    let date: Date
    let alarmDate: Date?

    var body: some View {
        Canvas { context, size in
            let diameter = min(size.width, size.height)
            guard diameter > 0 else { return }

            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let white = Color(white: 0.98)
            let rimWidth = diameter * 0.0269
            let rimRadius = diameter * 0.4865 - rimWidth / 2
            let rim = CGRect(
                x: center.x - rimRadius, y: center.y - rimRadius,
                width: rimRadius * 2, height: rimRadius * 2
            )
            context.stroke(Path(ellipseIn: rim), with: .color(white), lineWidth: rimWidth)

            for tick in 0..<60 {
                let major = tick.isMultiple(of: 5)
                let length = diameter * (major ? 0.0808 : 0.0558)
                let outerRadius = diameter * 0.4212
                let angle = Double(tick) * .pi / 30
                var mark = Path()
                mark.move(to: point(from: center, at: angle, radius: outerRadius - length))
                mark.addLine(to: point(from: center, at: angle, radius: outerRadius))
                context.stroke(mark, with: .color(white), lineWidth: diameter * (major ? 0.0154 : 0.0058))
            }

            if let alarmDate {
                let time = clockComponents(from: alarmDate)
                hand(context, center, diameter, angle: hourAngle(time), length: 0.2788, width: 0.0192, color: ClockPalette.alarmHand)
            }

            let time = clockComponents(from: date)
            hand(context, center, diameter, angle: hourAngle(time), length: 0.2808, width: 0.0462, color: white)
            hand(context, center, diameter, angle: Double(time.minute) * .pi / 30, length: 0.4135, width: 0.0346, color: white)
            hand(context, center, diameter, angle: Double(time.second) * .pi / 30, length: 0.4135, width: 0.0077, color: white)

            let hubRadius = diameter * 0.0308
            let hub = CGRect(x: center.x - hubRadius, y: center.y - hubRadius, width: hubRadius * 2, height: hubRadius * 2)
            context.fill(Path(ellipseIn: hub), with: .color(white))
        }
        .accessibilityLabel("Analog clock")
        .accessibilityValue(date.formatted(date: .omitted, time: .shortened))
    }

    private func hand(_ context: GraphicsContext, _ center: CGPoint, _ diameter: CGFloat, angle: Double, length: CGFloat, width: CGFloat, color: Color) {
        var path = Path()
        path.move(to: center)
        path.addLine(to: point(from: center, at: angle, radius: diameter * length))
        context.stroke(path, with: .color(color), lineWidth: diameter * width)
    }

    private func point(from center: CGPoint, at angle: Double, radius: CGFloat) -> CGPoint {
        CGPoint(x: center.x + sin(angle) * radius, y: center.y - cos(angle) * radius)
    }

    private func hourAngle(_ time: ClockComponents) -> Double {
        (Double(time.hour % 12) + Double(time.minute) / 60) * .pi / 6
    }
}

private struct FlipClock: View {
    let date: Date

    var body: some View {
        GeometryReader { geometry in
            let scale = min(geometry.size.width / 300, geometry.size.height / 140, 1)
            let time = clockComponents(from: date)

            HStack(spacing: 9 * scale) {
                tile(time.hour, scale: scale)
                Text(":")
                    .font(.system(size: 50 * scale, weight: .semibold))
                    .foregroundStyle(.secondary)
                tile(time.minute, scale: scale)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Digital clock")
        .accessibilityValue(date.formatted(date: .omitted, time: .shortened))
    }

    private func tile(_ value: Int, scale: CGFloat) -> some View {
        Text(String(format: "%02d", value))
            .font(.system(size: 94 * scale, weight: .semibold))
            .monospacedDigit()
            .tracking(-5 * scale)
            .frame(width: 118 * scale, height: 139 * scale)
            .background {
                LinearGradient(
                    stops: [
                        .init(color: Color(white: 0.15), location: 0),
                        .init(color: Color(white: 0.15), location: 0.495),
                        .init(color: Color(white: 0.19), location: 0.505),
                        .init(color: Color(white: 0.19), location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .overlay { Rectangle().fill(.black.opacity(0.7)).frame(height: 1) }
            .clipShape(.rect(cornerRadius: 17 * scale))
    }
}

private struct ClockComponents {
    let hour: Int
    let minute: Int
    let second: Int
}

private func clockComponents(from date: Date) -> ClockComponents {
    let components = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
    return ClockComponents(hour: components.hour ?? 0, minute: components.minute ?? 0, second: components.second ?? 0)
}

private enum ClockPalette {
    static let accent = Color(red: 1, green: 0.81, blue: 0.53)
    static let alarmHand = Color(red: 1, green: 0.47, blue: 0)
}

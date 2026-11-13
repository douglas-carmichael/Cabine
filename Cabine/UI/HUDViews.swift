//
//  HUDViews.swift
//  Cabine
//
//  The heads-up layer over the cab view: next stop, optional driving aids, messages and a hint for the
//  control under the pointer. Everything sits on Liquid Glass so the scene stays visible behind it.
//

import SwiftUI

/// A line's roundel.
struct LineBadge: View {
    let line: LineSummary
    var size: CGFloat = 28

    var body: some View {
        Text(verbatim: line.designation)
            .font(.system(size: size * 0.5, weight: .bold, design: .rounded))
            .foregroundStyle(Color(hex: line.textColour))
            .frame(width: size, height: size)
            .background(Color(hex: line.colour), in: .circle)
            .accessibilityLabel("Line \(line.designation)")
    }
}

extension Color {
    /// An sRGB colour from 0xRRGGBB.
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// What each cab control is called and does, for hints, Help and VoiceOver.
struct ControlInfo {
    let title: LocalizedStringResource
    let detail: LocalizedStringResource
    let keys: String
}

extension CabControlID {
    var info: ControlInfo {
        switch self {
        case .manipulator:
            ControlInfo(title: "Traction and brake controller", detail: "Push forward for power (T1–T4), pull back to brake (F1–F5). Fully back is the emergency brake.", keys: "W S  or  ↑ ↓")
        case .reverser:
            ControlInfo(title: "Reverser", detail: "Direction of travel: reverse, neutral or forward. Traction needs a direction.", keys: "[  ]")
        case .horn:
            ControlInfo(title: "Horn", detail: "Sound a warning.", keys: "H")
        case .vigilance:
            ControlInfo(title: "Vigilance", detail: "Acknowledge the vigilance device when its lamp flashes.", keys: "Space")
        case .depart:
            ControlInfo(title: "Depart", detail: "PA: starts the run to the next station. CA: hands control back to the train after you have taken over.", keys: "D")
        case .modeSelector:
            ControlInfo(title: "Driving mode", detail: "CM: you drive. PA: the train drives itself between stations and you work the doors. CA: it runs the whole service by itself.", keys: "P")
        case .doorOpenLeft:
            ControlInfo(title: "Open left doors", detail: "Only when stopped. Every platform on this line is on the right.", keys: "Q  or  ←")
        case .doorClose:
            ControlInfo(title: "Close doors", detail: "Sounds the buzzer, then closes and locks the doors.", keys: "C")
        case .doorOpenRight:
            ControlInfo(title: "Open right doors", detail: "Opens the platform-side doors once the train is stopped at the marker.", keys: "E  or  →")
        case .headlights:
            ControlInfo(title: "Headlights", detail: "Switch the headlights on or off.", keys: "L")
        case .cabLight:
            ControlInfo(title: "Cab light", detail: "Switch the ceiling lamp on or off.", keys: "K")
        case .panelLight:
            ControlInfo(title: "Instrument lighting", detail: "Off, dim or bright.", keys: "I")
        case .emergency:
            ControlInfo(title: "Emergency stop", detail: "Latches the emergency brake. Press again to release.", keys: "B  or  ⌫")
        case .technicalPrevious:
            ControlInfo(title: "Technical display: previous page", detail: "Doors, the train at a glance, traction, braking, air, supply, running gear and passengers.", keys: "⇧T")
        case .technicalNext:
            ControlInfo(title: "Technical display: next page", detail: "Doors, the train at a glance, traction, braking, air, supply, running gear and passengers.", keys: "T")
        case .servicePrevious:
            ControlInfo(title: "Service display: previous page", detail: "Next stop and timetable, energy, and the journal of events.", keys: "⇧Y")
        case .serviceNext:
            ControlInfo(title: "Service display: next page", detail: "Next stop and timetable, energy, and the journal of events.", keys: "Y")
        case .technicalDisplay:
            ControlInfo(title: "Technical display", detail: "Click to look at it closely, and again to look ahead.", keys: "1")
        case .instrumentDisplay:
            ControlInfo(title: "Instruments", detail: "Speed and limit, brake pressures, traction current and line voltage. Click to look at them closely, and again to look ahead.", keys: "2")
        case .serviceDisplay:
            ControlInfo(title: "Service display", detail: "Click to look at it closely, and again to look ahead.", keys: "3")
        case .radioCall:
            ControlInfo(title: "Call the control centre", detail: "Calls the control centre by radio, or takes its call when the lamp flashes.", keys: "G")
        case .radioAcknowledge:
            ControlInfo(title: "Acknowledge", detail: "Acknowledges a written instruction from the control centre. The lamp flashes while one is waiting.", keys: "A")
        case .radioEmergency:
            ControlInfo(title: "Emergency call", detail: "Calls the control centre at once, ahead of every other call.", keys: "U")
        case .serviceSwitch:
            ControlInfo(title: "Service switch", detail: "Wakes a stabled train: its batteries, its computers and its displays.", keys: "M")
        case .breakers:
            ControlInfo(title: "Line breakers", detail: "Closes the line breakers of a train being put into service, so that its converters and compressors start.", keys: "J")
        case .loadShedding:
            ControlInfo(title: "Load shedding", detail: "On 1 it sheds the low-voltage load so that the batteries last: emergency lighting only, no ventilation. It stays on 0 in ordinary service.", keys: "X")
        }
    }
}

extension SignalAspect {
    var tint: Color {
        switch self {
        case .red: .red
        case .yellow: .yellow
        case .green: .green
        }
    }

    var name: LocalizedStringResource {
        switch self {
        case .red: "Stop"
        case .yellow: "Caution"
        case .green: "Clear"
        }
    }

    /// A shape as well as a colour, so the aspect does not rely on colour alone.
    var symbol: String {
        switch self {
        case .red: "octagon.fill"
        case .yellow: "triangle.fill"
        case .green: "circle.fill"
        }
    }
}

struct HUDOverlay: View {
    let hud: HUDModel
    let showAids: Bool
    let showHints: Bool

    var body: some View {
        GlassEffectContainer(spacing: 14) {
            VStack(spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    NextStopBadge(hud: hud)
                    Spacer(minLength: 12)
                    if showAids { DrivingAids(hud: hud) }
                }
                Spacer(minLength: 0)
                ToastStack(toasts: hud.toasts)
                HStack(alignment: .bottom) {
                    if showHints, let id = hud.hoveredControl {
                        ControlHint(id: id)
                            .transition(.opacity)
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 54, alignment: .bottom)
            }
            .padding(16)
            .animation(.snappy(duration: 0.2), value: hud.hoveredControl)
        }
        // The overlay only shows information; clicks belong to the controls in the cab.
        .allowsHitTesting(false)
    }
}

private struct NextStopBadge: View {
    @Environment(AppModel.self) private var model
    let hud: HUDModel

    private var distanceText: String {
        if hud.doorsServing { return String(localized: "At platform") }
        let d = hud.distance
        func metres(_ value: Double, digits: Int) -> String {
            Measurement(value: value, unit: UnitLength.meters)
                .formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(digits))))
        }
        if d < -0.25 { return String(localized: "\(metres(-d, digits: 1)) past") }
        if d < 20 { return metres(max(d, 0), digits: 1) }
        if d < 1000 { return metres(d, digits: 0) }
        return Measurement(value: d / 1000, unit: UnitLength.kilometers)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(1))))
    }

    private var deviationText: String {
        let seconds = abs(hud.deviation)
        let clock = String(format: "%d:%02d", seconds / 60, seconds % 60)
        if hud.atPlatform {
            return hud.deviation < 0 ? String(localized: "Departs in \(clock)") : String(localized: "Departure due")
        }
        if seconds < 10 { return String(localized: "On time") }
        return hud.deviation > 0 ? String(localized: "\(clock) late") : String(localized: "\(clock) early")
    }

    var body: some View {
        HStack(spacing: 10) {
            LineBadge(line: model.lineSummary, size: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(hud.atPlatform ? "Station" : "Next stop")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(hud.nextStation)
                    .font(.headline)
                    .lineLimit(1)
            }
            Divider()
                .frame(height: 28)
            VStack(alignment: .trailing, spacing: 1) {
                Text(distanceText)
                    .font(.headline)
                    .monospacedDigit()
                Text(deviationText)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(hud.deviation > 20 && !hud.atPlatform ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            }
        }
        .padding(.leading, 9)
        .padding(.trailing, 16)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .capsule)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(hud.atPlatform ? "Station" : "Next stop")
        .accessibilityValue("\(hud.nextStation), \(distanceText), \(deviationText)")
    }
}

private struct DrivingAids: View {
    let hud: HUDModel

    var body: some View {
        HStack(spacing: 14) {
            // Speed
            VStack(spacing: -2) {
                Text(hud.speed, format: .number)
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(hud.speed)))
                Text("km/h")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(minWidth: 52)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Speed")
            .accessibilityValue("\(hud.speed) kilometres per hour")

            // Limit, drawn like a speed board
            Text(hud.limit, format: .number)
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.black)
                .frame(width: 40, height: 40)
                .background(.white, in: .circle)
                .overlay(Circle().strokeBorder(hud.speed > hud.limit + 5 ? Color.red : Color.red.opacity(0.85), lineWidth: 4))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Speed limit")
                .accessibilityValue("\(hud.limit) kilometres per hour")

            if let authority = hud.authority {
                // Under CBTC: how far the movement authority reaches.
                Divider().frame(height: 32)
                VStack(spacing: 2) {
                    Image(systemName: "arrow.right.to.line")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(authority >= 0 && authority < 150 ? Color.orange : Color.cyan)
                    Text(authority < 0 ? String(localized: "Clear") : Measurement(value: Double(authority), unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .asProvided)))
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .frame(minWidth: 44)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("End of movement authority")
                .accessibilityValue(authority < 0 ? String(localized: "Clear") : String(localized: "\(authority) metres"))
            } else if let signal = hud.signal {
                Divider().frame(height: 32)
                VStack(spacing: 2) {
                    Image(systemName: signal.symbol)
                        .font(.system(size: 18))
                        .foregroundStyle(signal.tint)
                        .shadow(color: signal.tint.opacity(0.7), radius: 6)
                    Text(Measurement(value: Double(hud.signalDistance < 100 ? max(hud.signalDistance, 0) / 5 * 5 : hud.signalDistance / 10 * 10), unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .asProvided)))
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .frame(minWidth: 44)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Next signal")
                .accessibilityValue("\(String(localized: signal.name)), \(hud.signalDistance) metres")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .capsule)
    }
}

private struct ToastStack: View {
    let toasts: [Toast]

    private func symbol(_ style: MessageStyle) -> String {
        switch style {
        case .info: "info.circle.fill"
        case .success: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .failure: "xmark.octagon.fill"
        }
    }

    private func tint(_ style: MessageStyle) -> Color {
        switch style {
        case .info: .blue
        case .success: .green
        case .warning: .orange
        case .failure: .red
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            ForEach(toasts) { toast in
                Label {
                    Text(verbatim: toast.text)
                        .font(.callout.weight(.medium))
                } icon: {
                    Image(systemName: symbol(toast.style))
                        .foregroundStyle(tint(toast.style))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .glassEffect(.regular.tint(tint(toast.style).opacity(0.18)), in: .capsule)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.3), value: toasts)
        .onChange(of: toasts.last?.id) { _, _ in
            if let latest = toasts.last {
                AccessibilityNotification.Announcement(latest.text).post()
            }
        }
    }
}

private struct ControlHint: View {
    let id: CabControlID

    var body: some View {
        let info = id.info
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(info.title)
                    .font(.headline)
                Text(info.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(verbatim: info.keys)
                .font(.callout.monospaced().weight(.medium))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.quaternary, in: .rect(cornerRadius: 6))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: 520, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }
}

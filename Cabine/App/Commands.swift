//
//  Commands.swift
//  Cabine
//
//  Menu bar commands. Every driving action is available here with its keyboard shortcut, so the whole
//  game can be played from the keyboard and the keys are easy to discover.
//

import SwiftUI

struct CabineCommands: Commands {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow
    @AppStorage(SettingsKey.showAids) private var showAids = true

    private var driving: Bool { model.phase == .driving }

    private func drive(_ title: LocalizedStringKey, systemImage: String, _ action: GameAction, _ key: KeyEquivalent,
                       modifiers: EventModifiers = []) -> some View {
        Button(title, systemImage: systemImage) {
            model.perform(action)
        }
        .keyboardShortcut(key, modifiers: modifiers)
        .disabled(!driving)
    }

    /// A coded report to the control centre.
    private func report(_ title: LocalizedStringKey, systemImage: String, _ report: PCCLink.Report) -> some View {
        Button(title, systemImage: systemImage) {
            model.send(report)
        }
        .disabled(!driving)
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Service…", systemImage: "plus") {
                if model.isServiceActive {
                    model.confirmEndService = true
                } else if model.phase == .summary {
                    model.endService()
                }
            }
            .keyboardShortcut("n", modifiers: .command)
        }

        CommandGroup(after: .toolbar) {
            Toggle("Driving Aids", isOn: $showAids)
                .keyboardShortcut("d", modifiers: .command)
            Toggle("Timetable", isOn: Binding(get: { model.showInspector }, set: { model.showInspector = $0 }))
                .keyboardShortcut("i", modifiers: [.command, .option])
            Button("Train Systems", systemImage: "train.side.front.car") {
                openWindow(id: WindowID.systems)
            }
            .keyboardShortcut("t", modifiers: .command)
            Divider()
            Button("Face Forward", systemImage: "scope") {
                model.resetView()
            }
            .keyboardShortcut("r", modifiers: [])
            drive("Look at Technical Display", systemImage: "rectangle.lefthalf.inset.filled", .viewTechnical, "1")
            drive("Look at Instruments", systemImage: "gauge.with.dots.needle.50percent", .viewInstruments, "2")
            drive("Look at Service Display", systemImage: "rectangle.righthalf.inset.filled", .viewService, "3")
            Button("Zoom In", systemImage: "plus.magnifyingglass") {
                model.zoom(1)
            }
            .keyboardShortcut("+", modifiers: .command)
            Button("Zoom Out", systemImage: "minus.magnifyingglass") {
                model.zoom(-1)
            }
            .keyboardShortcut("-", modifiers: .command)
            Divider()
        }

        CommandMenu("Service") {
            Button(model.phase == .paused ? "Resume" : "Pause", systemImage: model.phase == .paused ? "play.fill" : "pause.fill") {
                model.togglePause()
            }
            .keyboardShortcut(.escape, modifiers: [])
            .disabled(!model.isServiceActive)
            Divider()
            Button("Restart Service", systemImage: "arrow.counterclockwise") {
                model.restartService()
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(!model.isServiceActive && model.phase != .summary)
            Button("End Service…", systemImage: "xmark") {
                model.confirmEndService = true
            }
            .disabled(!model.isServiceActive)
        }

        CommandMenu("Drive") {
            Section("Controller") {
                drive("Controller Forward", systemImage: "arrow.up", .notchUp, "w")
                drive("Controller Back", systemImage: "arrow.down", .notchDown, "s")
                drive("Neutral", systemImage: "circle", .neutral, "n")
                drive("Emergency Brake", systemImage: "exclamationmark.octagon", .emergencyBrake, "b")
            }
            Section("Doors") {
                drive("Open Right Doors", systemImage: "door.sliding.right.hand.open", .openDoorsRight, "e")
                drive("Open Left Doors", systemImage: "door.sliding.left.hand.open", .openDoorsLeft, "q")
                drive("Close Doors", systemImage: "door.sliding.right.hand.closed", .closeDoors, "c")
            }
            Section("Operation") {
                drive("Depart", systemImage: "play.circle", .depart, "d")
                drive("Acknowledge Vigilance", systemImage: "hand.raised", .vigilance, .space)
                drive("Sound Horn", systemImage: "horn", .horn, "h")
                drive("Change Driving Mode", systemImage: "cpu", .cycleMode, "p")
                drive("Reverser Forward", systemImage: "arrow.forward.to.line", .reverserForward, "]")
                drive("Reverser Back", systemImage: "arrow.backward.to.line", .reverserBackward, "[")
            }
            Section("Putting into Service") {
                drive("Service Switch", systemImage: "power", .serviceSwitch, "m")
                drive("Close Line Breakers", systemImage: "bolt.circle", .closeBreakers, "j")
                drive("Load Shedding", systemImage: "bolt.slash", .toggleLoadShedding, "x")
            }
            Section("Lighting") {
                drive("Headlights", systemImage: "headlight.high.beam", .toggleHeadlights, "l")
                drive("Cab Light", systemImage: "lightbulb", .toggleCabLight, "k")
                drive("Instrument Lighting", systemImage: "dial.low", .cyclePanelLight, "i")
            }
            Section("Displays") {
                drive("Next Technical Page", systemImage: "rectangle.stack", .technicalPageNext, "t")
                drive("Previous Technical Page", systemImage: "rectangle.stack", .technicalPagePrevious, "t", modifiers: .shift)
                drive("Next Service Page", systemImage: "rectangle.stack", .servicePageNext, "y")
                drive("Previous Service Page", systemImage: "rectangle.stack", .servicePagePrevious, "y", modifiers: .shift)
            }
        }

        CommandMenu("Radio") {
            drive("Call the Control Centre", systemImage: "phone", .radioCall, "g")
            drive("Acknowledge Message", systemImage: "checkmark.message", .radioAcknowledge, "a")
            drive("Emergency Call", systemImage: "phone.badge.waveform", .radioEmergency, "u")
            Section("Send a Report") {
                report("Link Test", systemImage: "antenna.radiowaves.left.and.right", .radioCheck)
                report("Ready to Depart", systemImage: "play.circle", .readyToDepart)
                report("Stopped at a Signal", systemImage: "light.beacon.max", .stoppedAtSignal)
                report("Passenger Taken Ill", systemImage: "cross.case", .passengerIll)
                report("Technical Fault", systemImage: "wrench.and.screwdriver", .technicalFault)
                report("End of Incident", systemImage: "checkmark.circle", .incidentOver)
                report("Ask for a Call", systemImage: "phone.arrow.down.left", .requestCall)
            }
        }

        CommandGroup(replacing: .help) {
            Button("Cabine Help", systemImage: "questionmark.circle") {
                openWindow(id: WindowID.help)
            }
            .keyboardShortcut("?", modifiers: .command)
        }
    }
}

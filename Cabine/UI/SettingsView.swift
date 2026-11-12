//
//  SettingsView.swift
//  Cabine
//
//  The app's Settings window (Cabine > Settings…).
//

import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") {
                GeneralSettings()
            }
            Tab("Graphics", systemImage: "sparkles.tv") {
                GraphicsSettings()
            }
            Tab("Sound", systemImage: "speaker.wave.2") {
                SoundSettings()
            }
            Tab("Controls", systemImage: "gamecontroller") {
                ControlSettings()
            }
        }
        .scenePadding()
        .frame(width: 500)
    }
}

private struct GeneralSettings: View {
    @AppStorage(SettingsKey.showAids) private var showAids = true
    @AppStorage(SettingsKey.showHints) private var showHints = true
    @AppStorage(SettingsKey.pauseInBackground) private var pauseInBackground = true
    @AppStorage(SettingsKey.cabSway) private var cabSway = true
    @AppStorage(SettingsKey.digitalInstruments) private var digitalInstruments = true
    @AppStorage(SettingsKey.networkIncidents) private var networkIncidents = PCCLink.Incidents.occasional.rawValue
    @AppStorage(SettingsKey.controlCentre) private var controlCentre = false
    @AppStorage(SettingsKey.controlCentreAddress) private var controlCentreAddress = "127.0.0.1:\(PCCWire.port)"

    var body: some View {
        Form {
            Section {
                Toggle("Show driving aids", isOn: $showAids)
                Toggle("Show control hints under the pointer", isOn: $showHints)
            } footer: {
                Text("Driving aids add a speed readout, the current limit and how far your movement authority reaches, or the next signal when the train is running on the signals, above the cab view. Everything they show is also on the desk.")
            }
            Section {
                Toggle("Digital instruments", isOn: $digitalInstruments)
            } footer: {
                Text("The middle of the desk shows the speed, the brake pressures, the traction current and the line voltage in figures on one display. Turn this off for the three dials with needles instead.")
            }
            Section {
                Picker("Network incidents", selection: $networkIncidents) {
                    Text("None").tag(PCCLink.Incidents.none.rawValue)
                    Text("Occasional").tag(PCCLink.Incidents.occasional.rawValue)
                    Text("Frequent").tag(PCCLink.Incidents.frequent.rawValue)
                }
            } footer: {
                Text("Now and then something goes wrong with the radio link to the control centre: an access point out of service, interference, a zone controller changing over. Most faults only raise an alert. If the train loses its movement authority it brakes to a stand (with Relaxed rules, only while it is driving itself: a driver is just told), and you carry on by hand on the lineside signals, which light again, until the link is back. This applies from the next service.")
            }
            Section {
                Toggle("Take the line and the other trains from a control centre (PCC mode)", isOn: $controlCentre)
                TextField("Address of the control centre", text: $controlCentreAddress, prompt: Text(verbatim: "127.0.0.1:\(PCCWire.port)"))
                    .disabled(!controlCentre)
            } footer: {
                Text("In PCC mode the line, the other trains on it and your movement authority come from a control centre on the network, cabinePCC, which keeps the lines, runs the automatic trains, keeps every train apart and supervises every Cabine connected to it. Give its host name or address, with its port if that is not 5289. Without a control centre the game runs its own. This applies from the next service.")
            }
            Section {
                Toggle("Pause when Cabine is in the background", isOn: $pauseInBackground)
                Toggle("Cab movement", isOn: $cabSway)
            } footer: {
                Text("Cab movement sways the view as the train accelerates, brakes and takes curves. It is always off when Reduce Motion is on in System Settings.")
            }
        }
        .formStyle(.grouped)
    }
}

private struct GraphicsSettings: View {
    @AppStorage(SettingsKey.renderScale) private var renderScale = 0
    @AppStorage(SettingsKey.motionBlur) private var motionBlur = true
    @AppStorage(SettingsKey.ambientOcclusion) private var ambientOcclusion = true
    @AppStorage(SettingsKey.bloom) private var bloom = 1.0
    @Environment(\.systemPrefersReducedResourceUsage) private var reducedResources
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Form {
            Section {
                Picker("Rendering resolution", selection: $renderScale) {
                    Text("Automatic").tag(0)
                    Divider()
                    Text("50%").tag(50)
                    Text("67%").tag(67)
                    Text("75%").tag(75)
                    Text("100%").tag(100)
                }
            } footer: {
                Text("Automatic picks a resolution that suits the window and display. Lower values run cooler and use less energy.")
            }
            Section {
                Toggle("Motion blur", isOn: $motionBlur)
                    .disabled(reduceMotion)
                Toggle("Ambient occlusion in the cab", isOn: $ambientOcclusion)
                LabeledContent("Light bloom") {
                    Slider(value: $bloom, in: 0...2) {
                        Text("Light bloom")
                    } minimumValueLabel: {
                        Image(systemName: "sun.min")
                    } maximumValueLabel: {
                        Image(systemName: "sun.max")
                    }
                    .labelsHidden()
                    .frame(width: 220)
                }
            } footer: {
                if reducedResources {
                    Label("The system is asking apps to use fewer resources, so Cabine is running with reduced effects.", systemImage: "leaf")
                } else if reduceMotion {
                    Text("Motion blur is off because Reduce Motion is on in System Settings.")
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct SoundSettings: View {
    @AppStorage(SettingsKey.volume) private var volume = 0.8
    @AppStorage(SettingsKey.announcements) private var announcements = true

    var body: some View {
        Form {
            Section {
                LabeledContent("Volume") {
                    Slider(value: $volume, in: 0...1) {
                        Text("Volume")
                    } minimumValueLabel: {
                        Image(systemName: "speaker.fill")
                    } maximumValueLabel: {
                        Image(systemName: "speaker.wave.3.fill")
                    }
                    .labelsHidden()
                    .frame(width: 240)
                }
            }
            Section {
                Toggle("Station announcements", isOn: $announcements)
            } footer: {
                Text("The next station is announced in French as the train leaves each platform.")
            }
        }
        .formStyle(.grouped)
    }
}

private struct ControlSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @AppStorage(SettingsKey.lookSensitivity) private var lookSensitivity = 1.0

    var body: some View {
        Form {
            Section {
                LabeledContent("Look sensitivity") {
                    Slider(value: $lookSensitivity, in: 0.3...2.5) {
                        Text("Look sensitivity")
                    }
                    .labelsHidden()
                    .frame(width: 240)
                }
            } footer: {
                Text("Drag anywhere outside a control to look around. Scroll or pinch to zoom.")
            }
            Section {
                LabeledContent("Game controller") {
                    if let name = model.controllerName {
                        Label(name, systemImage: "gamecontroller.fill")
                    } else {
                        Text("Not connected")
                            .foregroundStyle(.secondary)
                    }
                }
                Button("Show Controls Reference") {
                    openWindow(id: WindowID.help)
                }
            }
        }
        .formStyle(.grouped)
    }
}

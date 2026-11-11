//
//  RootView.swift
//  Cabine
//
//  Content of the main window: the cab view edge to edge, with the HUD, panels, toolbar and the
//  timetable inspector layered on top.
//

import SwiftUI

enum WindowID {
    static let main = "main"
    static let help = "help"
    static let systems = "systems"
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.systemPrefersReducedResourceUsage) private var reducedResources
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @AppStorage(SettingsKey.showAids) private var showAids = true
    @AppStorage(SettingsKey.showHints) private var showHints = true

    private var subtitle: String {
        if model.isServiceActive, let game = model.game {
            return String(localized: "Ligne \(model.lineSummary.designation) towards \(game.hud.terminus)")
        }
        return String(localized: "Ligne \(model.lineSummary.designation)")
    }

    var body: some View {
        @Bindable var model = model
        ZStack {
            GameSurface(model: model)
                .ignoresSafeArea()
                .accessibilityElement()
                .accessibilityLabel("Driver's cab")
                .accessibilityHint("Use the Drive menu or the keyboard to operate the train.")

            if let game = model.game {
                if model.phase == .driving {
                    HUDOverlay(hud: game.hud, showAids: showAids, showHints: showHints)
                        .transition(.opacity)
                }
                switch model.phase {
                case .title:
                    StartPanel()
                case .paused:
                    PausePanel()
                case .summary:
                    if let score = model.summary {
                        SummaryPanel(score: score, terminus: model.summaryTitle)
                    }
                case .loading, .driving:
                    EmptyView()
                }
            } else if let error = model.loadError {
                ContentUnavailableView("Cabine Can't Start", systemImage: "exclamationmark.triangle", description: Text(verbatim: error))
                    .background(.background)
            } else {
                ProgressView("Preparing the line…")
                    .controlSize(.large)
                    .padding(28)
                    .glassEffect(.regular, in: .rect(cornerRadius: 22))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: model.phase)
        .inspector(isPresented: $model.showInspector) {
            LineInspector()
                .inspectorColumnWidth(min: 260, ideal: 300, max: 380)
        }
        .toolbar { toolbarContent }
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .navigationTitle("Cabine")
        .navigationSubtitle(subtitle)
        // The cab is a dark place; the window keeps a dark appearance so the glass and text sit naturally on it.
        .preferredColorScheme(.dark)
        .confirmationDialog("End this service?", isPresented: $model.confirmEndService) {
            Button("End Service", role: .destructive) { model.endService() }
        } message: {
            Text("The run will stop here and its score will be discarded.")
        }
        .onChange(of: reduceMotion, initial: true) { _, value in
            model.reduceMotion = value
            model.applySettings()
        }
        .onChange(of: reducedResources, initial: true) { _, value in
            model.reducedResources = value
            model.applySettings()
        }
        .task {
            await UISnapshot.runIfRequested(model: model, openHelp: { openWindow(id: WindowID.help) }, openSettings: { openSettings() },
                                            openSystems: { openWindow(id: WindowID.systems) })
        }
    }

    @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
        @Bindable var model = model
        ToolbarItem(placement: .primaryAction) {
            Button(model.phase == .paused ? "Resume" : "Pause", systemImage: model.phase == .paused ? "play.fill" : "pause.fill") {
                model.togglePause()
            }
            .disabled(!model.isServiceActive)
            .help(model.phase == .paused ? "Resume the service" : "Pause the service")
        }
        // Pausing must stay reachable however narrow the window gets.
        .visibilityPriority(ToolbarItemVisibilityPriority(higherThan: .high))

        ToolbarSpacer(.fixed)

        ToolbarItemGroup(placement: .primaryAction) {
            Toggle("Driving Aids", systemImage: "gauge.with.dots.needle.67percent", isOn: $showAids)
                .help("Show or hide the speed, limit and movement authority readouts")
            Button("Face Forward", systemImage: "scope") {
                model.resetView()
            }
            .help("Look straight ahead")
        }

        ToolbarSpacer(.fixed)

        ToolbarItem(placement: .primaryAction) {
            Button("Train Systems", systemImage: "train.side.front.car") {
                openWindow(id: WindowID.systems)
            }
            .help("Show every system of the train in detail")
        }
        .visibilityPriority(.low)

        ToolbarItem(placement: .primaryAction) {
            Toggle("Timetable", systemImage: "sidebar.trailing", isOn: $model.showInspector)
                .help("Show or hide the timetable and score")
        }
        .visibilityPriority(.low)
    }
}

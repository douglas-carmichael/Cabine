//
//  Panels.swift
//  Cabine
//
//  The start screen, the pause panel and the end-of-service summary. Each is a glass card floating over
//  the live cab view.
//

import SwiftUI

/// Shared chrome for the cards: dims the scene and centres the content on glass.
private struct PanelCard<Content: View>: View {
    var width: CGFloat = 500
    @ViewBuilder var content: Content

    var body: some View {
        ZStack {
            Color.black.opacity(0.42)
                .ignoresSafeArea()
            content
                .padding(26)
                .frame(width: width)
                .glassEffect(.regular, in: .rect(cornerRadius: 28))
                .shadow(color: .black.opacity(0.35), radius: 30, y: 12)
        }
        .transition(.opacity)
    }
}

struct StartPanel: View {
    /// How the game stands with its control centre, in PCC mode, in a sentence.
    static func describe(_ centre: Centre.Summary, at address: String) -> String {
        let name = centre.name.isEmpty ? "PCC" : centre.name
        switch centre.stage {
        case .unreachable:
            return String(localized: "Looking for a control centre at \(address)…")
        case .connected:
            // The line is the control centre's: the game loads it, fetching it first if it does not hold it.
            guard let line = centre.otherLine ?? centre.line else {
                return String(localized: "\(name) is on no line yet: its operator has to choose one")
            }
            switch centre.lineTrouble {
            case .refused?: return String(localized: "\(name) would not hand over \(line)")
            case .unusable?: return String(localized: "The \(line) that \(name) handed over cannot be built")
            case .notBuiltIn?: return String(localized: "\(name) is running \(line), which this version of Cabine does not have")
            case .otherRevision?: return String(localized: "\(name) is running another revision of \(line) than this version of Cabine builds")
            case nil: break
            }
            return centre.fetchingLine ? String(localized: "\(name) is running \(line): fetching it…")
                                       : String(localized: "\(name) is running \(line): loading it…")
        case .onLine, .inService:
            return String(localized: "\(name): \(centre.rames) trains on the line, \(centre.cabs) of them driven from a cab")
        }
    }

    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var model = model
        PanelCard(width: 520) {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 14) {
                    LineBadge(line: model.lineSummary, size: 54)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Cabine")
                            .font(.largeTitle.bold())
                        Text(verbatim: "Ligne \(model.lineSummary.designation) · \(model.lineSummary.firstTerminus) – \(model.lineSummary.lastTerminus)")
                            .foregroundStyle(.secondary)
                    }
                }

                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 14) {
                    GridRow {
                        Text("Line")
                            .gridColumnAlignment(.trailing)
                        VStack(alignment: .leading, spacing: 8) {
                            let offered = LineCatalog.offered
                            Picker("Line", selection: Binding(get: { model.lineID }, set: { model.selectLine($0) })) {
                                ForEach(offered) { line in
                                    Text(verbatim: line.designation).tag(line.id)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            // In PCC mode the line is the control centre's, which may have handed over one
                            // the game did not have: the control is made again when the choices change.
                            .disabled(model.lineIsTheCentres)
                            .id(offered.map(\.id).joined(separator: " "))
                            Text(verbatim: model.lineSummary.blurb)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            if let credit = model.lineSummary.credit {
                                Text(verbatim: credit)
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if model.lineIsTheCentres {
                                Text("In PCC mode the line is the control centre's choice.")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    GridRow {
                        Text("Towards")
                        Picker("Towards", selection: $model.direction) {
                            ForEach(Direction.allCases) { direction in
                                Text(verbatim: model.line?.terminus(for: direction).name ?? "").tag(direction)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        // A segmented control keeps the titles it was made with, and the two directions are
                        // the same two choices on every line: a new line has to be given a new control.
                        .id(model.lineID)
                    }
                    GridRow {
                        Text("Start at")
                        Picker("Start at", selection: $model.startStation) {
                            ForEach(Array(model.startChoices.enumerated()), id: \.offset) { index, station in
                                Text(verbatim: station.name).tag(index)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: 260, alignment: .leading)
                    }
                    GridRow {
                        Text("Rules")
                        VStack(alignment: .leading, spacing: 8) {
                            Picker("Rules", selection: $model.difficulty) {
                                ForEach(Difficulty.allCases) { level in
                                    Text(level.title).tag(level)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            Text(model.difficulty.summary)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(minHeight: 34, alignment: .top)
                        }
                    }
                    GridRow {
                        Text("Train")
                        VStack(alignment: .leading, spacing: 6) {
                            Toggle("Put the train into service myself", isOn: $model.prepareTrain)
                            Text("The train is found stabled at the platform. You wake it, close its breakers, wait for its air, test its brakes and call the control centre, with each step told as you come to it.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    // In PCC mode: how the game stands with its control centre.
                    if let hud = model.game?.hud, let centre = hud.centre {
                        GridRow {
                            Text("PCC")
                            Label {
                                Text(StartPanel.describe(centre, at: hud.centreAddress))
                                    .font(.callout)
                                    .fixedSize(horizontal: false, vertical: true)
                            } icon: {
                                Image(systemName: centre.stage >= .onLine ? "antenna.radiowaves.left.and.right" : "antenna.radiowaves.left.and.right.slash")
                                    .foregroundStyle(centre.stage >= .onLine ? Color.green : Color.orange)
                            }
                        }
                    }
                }
                .onChange(of: model.direction) { _, _ in model.startStation = 0 }

                HStack {
                    Button("How to Drive", systemImage: "questionmark.circle") {
                        openWindow(id: WindowID.help)
                    }
                    .buttonStyle(.glass)
                    Spacer()
                    Button("Start Service", systemImage: "play.fill") {
                        model.startService()
                    }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                }
                .controlSize(.large)
            }
        }
    }
}

struct PausePanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        PanelCard(width: 360) {
            VStack(spacing: 18) {
                VStack(spacing: 4) {
                    Image(systemName: "pause.circle.fill")
                        .font(.system(size: 40))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.tint)
                    Text("Service Paused")
                        .font(.title2.bold())
                    if let game = model.game {
                        Text("Next stop: \(game.hud.nextStation)")
                            .foregroundStyle(.secondary)
                    }
                }
                VStack(spacing: 10) {
                    Button {
                        model.resume()
                    } label: {
                        Label("Resume", systemImage: "play.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)

                    Button {
                        model.restartService()
                    } label: {
                        Label("Restart Service", systemImage: "arrow.counterclockwise").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)

                    Button(role: .destructive) {
                        model.endService()
                    } label: {
                        Label("End Service", systemImage: "xmark").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)

                    HStack(spacing: 10) {
                        SettingsLink {
                            Label("Settings…", systemImage: "gearshape").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                        Button {
                            openWindow(id: WindowID.help)
                        } label: {
                            Label("Help", systemImage: "questionmark.circle").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                    }
                }
                .controlSize(.large)
            }
        }
    }
}

struct SummaryPanel: View {
    @Environment(AppModel.self) private var model
    let score: ScoreSheet
    let terminus: String

    private var fraction: Double {
        score.maximum > 0 ? max(0, Double(score.total)) / Double(score.maximum) : 0
    }

    private var rating: LocalizedStringResource {
        switch fraction {
        case 0.95...: "Exemplary driving"
        case 0.85..<0.95: "Very good"
        case 0.70..<0.85: "A solid service"
        case 0.50..<0.70: "Room to improve"
        default: "A difficult run"
        }
    }

    var body: some View {
        PanelCard(width: 680) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Terminus")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text(verbatim: terminus)
                            .font(.title.bold())
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(score.total, format: .number)
                            .font(.system(size: 40, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        Text("of \(score.maximum) · \(String(localized: rating))")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
                Gauge(value: fraction) { EmptyView() }
                    .gaugeStyle(.accessoryLinearCapacity)
                    .tint(fraction > 0.85 ? .green : (fraction > 0.6 ? .orange : .red))
                    .accessibilityHidden(true)

                Table(score.stops) {
                    TableColumn("Station") { stop in Text(verbatim: stop.station) }
                    TableColumn("Stop") { stop in
                        Text(Measurement(value: stop.stopError, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(1)).sign(strategy: .always()))))
                            .monospacedDigit()
                    }
                    .width(70)
                    TableColumn("Arrival") { stop in
                        Text(verbatim: Game.signedTime(stop.arrivalDelay)).monospacedDigit()
                    }
                    .width(64)
                    TableColumn("Accuracy") { stop in Text(stop.accuracyPoints, format: .number).monospacedDigit() }
                        .width(68)
                    TableColumn("Timing") { stop in Text(stop.punctualityPoints, format: .number).monospacedDigit() }
                        .width(60)
                    TableColumn("Comfort") { stop in Text(stop.comfortPoints, format: .number).monospacedDigit() }
                        .width(62)
                }
                .frame(height: min(CGFloat(score.stops.count) * 26 + 34, 300))
                .clipShape(.rect(cornerRadius: 10))

                if !score.penalties.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Penalties")
                            .font(.headline)
                        ForEach(score.penalties) { penalty in
                            HStack {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                Text(verbatim: penalty.reason)
                                Spacer()
                                Text(-penalty.points, format: .number)
                                    .monospacedDigit()
                                    .foregroundStyle(.red)
                            }
                            .font(.callout)
                        }
                    }
                }

                HStack {
                    Button("New Service…") {
                        model.endService()
                    }
                    .buttonStyle(.glass)
                    Spacer()
                    Button("Drive Again", systemImage: "arrow.counterclockwise") {
                        model.restartService()
                    }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                }
                .controlSize(.large)
            }
        }
    }
}

/// Timetable and running score in the trailing inspector.
struct LineInspector: View {
    @Environment(AppModel.self) private var model
    @State private var tab = Tab.timetable

    enum Tab: Hashable { case timetable, score }

    var body: some View {
        VStack(spacing: 0) {
            Picker("View", selection: $tab) {
                Text("Timetable").tag(Tab.timetable)
                Text("Score").tag(Tab.score)
            }
            .pickerStyle(.tabs)
            .labelsHidden()
            .padding(12)

            if let game = model.game {
                // Reading the clock keeps this view refreshing once a second while a service runs.
                let _ = game.hud.clock
                let session = game.session
                switch tab {
                case .timetable:
                    List {
                        ForEach(Array(session.stations.enumerated()), id: \.offset) { index, station in
                            let passed = index < session.stationIndex
                            let current = index == session.stationIndex
                            HStack(spacing: 10) {
                                Image(systemName: passed ? "checkmark.circle.fill" : (current ? "tram.fill" : "circle"))
                                    .foregroundStyle(passed ? AnyShapeStyle(.secondary) : (current ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary)))
                                    .frame(width: 20)
                                Text(verbatim: station.name)
                                    .fontWeight(current ? .semibold : .regular)
                                    .foregroundStyle(passed ? .secondary : .primary)
                                Spacer()
                                if index < session.timetable.count, model.isServiceActive {
                                    let time = index == session.stations.count - 1 ? session.timetable[index].arrival : session.timetable[index].departure
                                    Text(verbatim: String(Game.clockString(Session.startClock + time).prefix(5)))
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                case .score:
                    List {
                        Section {
                            LabeledContent("Total") {
                                Text(session.score.total, format: .number).monospacedDigit().fontWeight(.semibold)
                            }
                        }
                        Section("Stops") {
                            if session.score.stops.isEmpty {
                                Text("No station stops yet")
                                    .foregroundStyle(.secondary)
                            }
                            ForEach(session.score.stops) { stop in
                                LabeledContent {
                                    Text(stop.total, format: .number).monospacedDigit()
                                } label: {
                                    Text(verbatim: stop.station)
                                    Text(verbatim: String(format: "%+.1f m · %@", stop.stopError, Game.signedTime(stop.arrivalDelay)))
                                }
                            }
                        }
                        if !session.score.penalties.isEmpty {
                            Section("Penalties") {
                                ForEach(session.score.penalties) { penalty in
                                    LabeledContent {
                                        Text(-penalty.points, format: .number).monospacedDigit().foregroundStyle(.red)
                                    } label: {
                                        Text(verbatim: penalty.reason)
                                    }
                                }
                            }
                        }
                    }
                }
            } else {
                Spacer()
            }
        }
    }
}

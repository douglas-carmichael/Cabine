//
//  SystemsView.swift
//  Cabine
//
//  The Train Systems window (View > Train Systems): everything the technical model knows about the rame,
//  one pane a system. The synopsis shows the train at a glance; clicking a system there, or in the sidebar,
//  opens it in detail.
//

import SwiftUI
import Charts

/// The systems the window can show, in sidebar order.
enum SystemsSection: String, CaseIterable, Identifiable, Hashable {
    case overview, supply, traction, braking, air, doors, auxiliaries, running, passengers, energy, network, journal

    var id: SystemsSection { self }

    var title: LocalizedStringResource {
        switch self {
        case .overview: "Synopsis"
        case .supply: "750 V Supply"
        case .traction: "Traction"
        case .braking: "Braking"
        case .air: "Compressed Air"
        case .doors: "Doors"
        case .auxiliaries: "Auxiliaries"
        case .running: "Running Gear"
        case .passengers: "Passengers and Comfort"
        case .energy: "Energy and Statistics"
        case .network: "Network"
        case .journal: "Journal"
        }
    }

    var symbol: String {
        switch self {
        case .overview: "train.side.front.car"
        case .supply: "bolt.fill"
        case .traction: "gearshape.2.fill"
        case .braking: "brakesignal"
        case .air: "wind"
        case .doors: "door.sliding.right.hand.closed"
        case .auxiliaries: "battery.75percent"
        case .running: "circle.circle"
        case .passengers: "person.3.fill"
        case .energy: "chart.bar.xaxis"
        case .network: "antenna.radiowaves.left.and.right"
        case .journal: "list.bullet.rectangle"
        }
    }
}

// MARK: - Formatting

private func figure(_ value: Double, _ places: Int = 0) -> String {
    value.formatted(.number.precision(.fractionLength(places)))
}

private func signedFigure(_ value: Double, _ places: Int = 0) -> String {
    value.formatted(.number.precision(.fractionLength(places)).sign(strategy: .always(includingZero: false)))
}

private func kilowattHours(_ joules: Double) -> String { figure(joules / 3.6e6, 1) }

private func duration(_ seconds: Double) -> String {
    let t = Int(seconds.rounded())
    return String(format: "%d:%02d", t / 60, t % 60)
}

extension TrainSystems.Modulation {
    var title: LocalizedStringResource {
        switch self {
        case .blocked: "Blocked"
        case .asynchronous: "Asynchronous PWM"
        case .ninePulse: "Synchronous, 9 pulses"
        case .fivePulse: "Synchronous, 5 pulses"
        case .threePulse: "Synchronous, 3 pulses"
        case .fullWave: "Full wave"
        }
    }
}

extension TrainSystems.BrakeMode {
    var title: LocalizedStringResource {
        switch self {
        case .none: "—"
        case .regenerative: "Regenerative"
        case .mixed: "Mixed"
        case .rheostatic: "Rheostatic"
        }
    }
}

extension TrainSystems.EventKind {
    /// The event in the reader's language (the cab's own journal page is in French).
    var title: String {
        switch self {
        case let .inService(rame): String(localized: "Rame \(String(format: "%02d", rame)) put into service")
        case let .compressorStarted(car): String(localized: "Compressor \(Rame.cars[car].name) started")
        case let .compressorStopped(car): String(localized: "Compressor \(Rame.cars[car].name) stopped")
        case let .doorsOpened(side): side == .right ? String(localized: "Doors opened on the right") : String(localized: "Doors opened on the left")
        case .doorsLocked: String(localized: "Doors closed and locked")
        case .emergencyBrake: String(localized: "Emergency brake applied")
        case .emergencyReleased: String(localized: "Emergency brake released")
        case .rheostaticBraking: String(localized: "Line not receptive: rheostatic braking")
        case let .lowLineVoltage(volts): String(localized: "Line voltage low: \(volts) V")
        case let .mode(mode): String(localized: "CONDUITE selector on \(mode.code)")
        case let .automaticDriving(engaged): engaged ? String(localized: "Automatic driving engaged") : String(localized: "Driver took control")
        case let .departure(station): String(localized: "Departed \(station)")
        case let .arrival(station): String(localized: "Arrived at \(station)")
        case let .link(event): event.title
        case let .prepared(step): String(localized: step.done)
        case let .loadShedding(on): on ? String(localized: "Load shedding on") : String(localized: "Load shedding off")
        }
    }

    var tint: Color {
        switch self {
        case .emergencyBrake, .lowLineVoltage: .red
        case let .link(event) where event.isAlarm: .red
        case let .link(event) where event.isCaution: .orange
        case .rheostaticBraking, .loadShedding(on: true): .orange
        default: .primary
        }
    }
}

extension PCCLink.Event {
    /// The event in the reader's language.
    var title: String {
        switch self {
        case .scanning: String(localized: "Network: scanning the radio channels")
        case let .cellHeard(accessPoint): String(localized: "Network: access point \(accessPoint) heard, synchronising")
        case let .synchronised(slot): String(localized: "Network: radio synchronised, slot \(slot)")
        case .authenticating: String(localized: "Network: authenticating (802.1X)")
        case .authenticated: String(localized: "Network: authentication accepted")
        case let .admitted(network): String(localized: "Network: admission control passed, signalling network \(network)")
        case .addressed: String(localized: "Network: address given to the on-board router")
        case let .routed(paths): String(localized: "Network: on-board router ready, \(paths) radio paths")
        case let .clockSet(offset): String(localized: "Network: clock set by the time server, \(offset) ms out")
        case .tunnelOpened: String(localized: "Network: encrypted tunnel opened")
        case let .zoneSession(zone): String(localized: "Network: session opened with zone controller \(zone + 1)")
        case .databaseChecked: String(localized: "Network: track data match the zone controller's")
        case .registered: String(localized: "Network: train registered with the control centre")
        case let .discovered(rames): String(localized: "Network: traffic picture received, \(rames) other trains")
        case .localised: String(localized: "Network: train localised by the zone controller")
        case .authorityGranted: String(localized: "Network: first movement authority received, train under CBTC")
        case let .zoneTransfer(from, to): String(localized: "Network: handed from zone controller \(from + 1) to \(to + 1)")
        case .reauthenticated: String(localized: "Network: authentication renewed")
        case .keysRenewed: String(localized: "Network: tunnel keys renewed")
        case .lost: String(localized: "Network: radio link lost")
        case .restored: String(localized: "Network: radio link restored")
        case let .fault(fault):
            switch fault {
            case .accessPoint: String(localized: "Network: access point out of service, one radio only")
            case .interference: String(localized: "Network: interference, messages being lost")
            case .zoneController: String(localized: "Network: zone controller changing over to its standby")
            case .supervision: String(localized: "Network: supervision at the control centre not answering")
            case .tunnel: String(localized: "Network: tunnel keys not renewed, tunnel closed")
            case .cell: String(localized: "Network: radio cell silent")
            }
        case let .faultCleared(fault):
            switch fault {
            case .accessPoint: String(localized: "Network: both radios carrying again")
            case .interference: String(localized: "Network: interference over")
            case .zoneController: String(localized: "Network: standby zone controller has the train")
            case .supervision: String(localized: "Network: supervision answering again")
            case .tunnel: String(localized: "Network: encrypted tunnel reopened")
            case .cell: String(localized: "Network: radio cell heard again")
            }
        case .authorityExpired: String(localized: "Network: movement authority expired")
        case .authorityRenewed: String(localized: "Network: movement authority renewed")
        case .centreSilent: String(localized: "Network: the control centre is not answering")
        case .centreBack: String(localized: "Network: the control centre is answering again")
        case .ringing: String(localized: "Radio: the control centre is calling")
        case let .said(word, _): String(localized: word.gist)
        }
    }
}

// MARK: - Building blocks

/// A figure with its caption.
private struct Readout: View {
    let title: LocalizedStringResource
    let value: String
    var unit: String = ""
    var tint: Color = .primary

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(verbatim: value)
                    .font(.title2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                    .contentTransition(.numericText())
                if !unit.isEmpty {
                    Text(verbatim: unit)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A row of readouts that wraps to fit the pane.
private struct Tiles<Content: View>: View {
    var minimum: CGFloat = 130
    @ViewBuilder var content: Content

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: minimum), spacing: 18, alignment: .topLeading)], alignment: .leading, spacing: 14) {
            content
        }
    }
}

/// A titled group of readings.
private struct Panel<Content: View>: View {
    let title: LocalizedStringResource
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
    }
}

/// A bar filled in proportion to a value. The figure it shows is always written out beside it.
private struct Meter: View {
    let fraction: Double
    var tint: Color = .green
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                if fraction > 0.005 {
                    Capsule()
                        .fill(tint)
                        .frame(width: max(proxy.size.height, proxy.size.width * min(fraction, 1)))
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// A tyre: a ring filled to its pressure, with the figure inside.
private struct PressureRing: View {
    let pressure: Double
    let nominal: Double

    var body: some View {
        ZStack {
            Circle().stroke(.quaternary, lineWidth: 5)
            Circle()
                .trim(from: 0, to: min(max(pressure / (nominal + 3), 0), 1))
                .stroke(pressure < nominal - 1 ? Color.red : Color.green, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: -1) {
                Text(verbatim: figure(pressure, 1))
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
                Text(verbatim: "bar")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 60, height: 60)
    }
}

/// A small table of figures: one row a car, bogie, motor or door.
private struct Sheet: View {
    struct Cell {
        var text: String
        var tint: Color = .primary

        init(_ text: String, _ tint: Color = .primary) {
            self.text = text
            self.tint = tint
        }
    }

    let columns: [LocalizedStringResource]
    let rows: [[Cell]]

    var body: some View {
        Grid(alignment: .trailing, horizontalSpacing: 18, verticalSpacing: 7) {
            GridRow {
                ForEach(Array(columns.enumerated()), id: \.offset) { index, column in
                    Text(column)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(index == 0 ? .leading : .trailing)
                        .gridColumnAlignment(index == 0 ? .leading : .trailing)
                }
            }
            Divider()
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                GridRow {
                    ForEach(Array(row.enumerated()), id: \.offset) { index, cell in
                        Text(verbatim: cell.text)
                            .monospacedDigit()
                            .fontWeight(index == 0 ? .medium : .regular)
                            .foregroundStyle(cell.tint)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct StatusDot: View {
    let tint: Color

    var body: some View {
        Circle()
            .fill(tint)
            .frame(width: 9, height: 9)
            .accessibilityHidden(true)
    }
}

private extension TrainSystems {
    func unit(forCar car: Int) -> TractionUnit? { traction.first { $0.car == car } }

    var doorsOpen: Bool { leftDoors.contains { $0.position > 0.02 } || rightDoors.contains { $0.position > 0.02 } }

    var lowestTyrePressure: Double {
        bogies.flatMap(\.loadTyres).map(\.pressure).min() ?? 0
    }

    var hottestWinding: Double {
        traction.flatMap(\.motors).map(\.windingTemperature).max() ?? 0
    }
}

// MARK: - Window

struct SystemsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(SystemsSection.allCases, selection: $model.systemsSection) { section in
                Label {
                    Text(section.title)
                } icon: {
                    Image(systemName: section.symbol)
                }
                .tag(section)
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 280)
        } detail: {
            let section = model.systemsSection ?? .overview
            if let game = model.game, model.isServiceActive, let systems = game.systems.snapshot {
                ScrollView {
                    SystemsPane(section: section, systems: systems, link: game.systems.link) { model.systemsSection = $0 }
                        .padding(20)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .navigationTitle(Text(section.title))
                .navigationSubtitle(Text("Rame \(systems.rame.label) · \(Rame.designation)"))
            } else {
                ContentUnavailableView("No Train in Service", systemImage: "train.side.front.car",
                                       description: Text("Start a service to follow what the train's systems are doing."))
                    .navigationTitle(Text(section.title))
            }
        }
        .frame(minWidth: 900, minHeight: 580)
    }
}

private struct SystemsPane: View {
    let section: SystemsSection
    let systems: TrainSystems
    let link: PCCLink?
    let select: (SystemsSection) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch section {
            case .overview: OverviewPane(s: systems, link: link, select: select)
            case .supply: SupplyPane(s: systems)
            case .traction: TractionPane(s: systems)
            case .braking: BrakingPane(s: systems)
            case .air: AirPane(s: systems)
            case .doors: DoorsPane(s: systems)
            case .auxiliaries: AuxiliariesPane(s: systems)
            case .running: RunningPane(s: systems)
            case .passengers: PassengersPane(s: systems)
            case .energy: EnergyPane(s: systems)
            case .network: NetworkPane(s: systems, link: link)
            case .journal: JournalPane(s: systems)
            }
        }
    }
}

// MARK: - Synopsis

private struct OverviewPane: View {
    let s: TrainSystems
    let link: PCCLink?
    let select: (SystemsSection) -> Void

    var body: some View {
        TrainDiagram(s: s)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 12, alignment: .top)], spacing: 12) {
            ForEach(SystemsSection.allCases.filter { $0 != .overview }) { section in
                Button {
                    select(section)
                } label: {
                    SystemCard(section: section, summary: summary(for: section))
                }
                .buttonStyle(.plain)
                .accessibilityHint("Shows this system in detail")
            }
        }
    }

    /// Health of a system and the two figures that say most about it.
    private func summary(for section: SystemsSection) -> SystemCard.Summary {
        switch section {
        case .overview:
            return .init(tint: .green, lines: [])
        case .supply:
            let low = s.supply.voltage < 650
            return .init(tint: low ? .orange : .green, lines: [
                String(localized: "\(figure(s.supply.voltage)) V at the shoes"),
                String(localized: "\(signedFigure(s.supply.current)) A through them")
            ])
        case .traction:
            let hot = s.hottestWinding
            return .init(tint: hot > 140 ? .red : (hot > 115 ? .orange : .green), lines: [
                String(localized: "\(signedFigure(s.traction.reduce(0) { $0 + $1.effort } / 1000)) kN at the rail"),
                String(localized: "Windings up to \(figure(hot)) °C")
            ])
        case .braking:
            return .init(tint: .green, lines: [
                String(localized: "Electric \(figure(s.electricBrakeForce / 1000)) kN · discs \(figure(s.frictionBrakeForce / 1000)) kN"),
                String(localized: "Cylinders \(figure(s.cabCylinder, 1)) bar")
            ])
        case .air:
            return .init(tint: s.air.mainReservoir < Rame.compressorCutIn.lag ? .orange : .green, lines: [
                String(localized: "Main reservoir \(figure(s.air.mainReservoir, 2)) bar"),
                s.compressorRunning ? String(localized: "Compressor running") : String(localized: "Compressors at rest")
            ])
        case .doors:
            return .init(tint: s.doorsOpen ? .orange : .green, lines: [
                s.doorsOpen ? String(localized: "Doors open") : String(localized: "Closed and locked"),
                String(localized: "Cycles this service: \(s.statistics.doorCycles)")
            ])
        case .auxiliaries:
            return .init(tint: .green, lines: [
                String(localized: "\(figure(s.auxiliaryPower / 1000, 1)) kW from the line"),
                String(localized: "Batteries \(figure(s.batteries.map(\.voltage).min() ?? 0, 1)) V")
            ])
        case .running:
            let low = s.lowestTyrePressure
            return .init(tint: low < 8 ? .red : .green, lines: [
                String(localized: "Load tyres from \(figure(low, 1)) bar"),
                String(localized: "\(figure(s.odometer)) km on the set")
            ])
        case .passengers:
            let aboard = s.saloons.reduce(0) { $0 + $1.passengers }
            let warmest = s.saloons.map(\.temperature).max() ?? 0
            return .init(tint: warmest > 28 ? .orange : .green, lines: [
                String(localized: "\(figure(aboard)) aboard"),
                String(localized: "Saloons up to \(figure(warmest, 1)) °C")
            ])
        case .energy:
            return .init(tint: .green, lines: [
                String(localized: "\(figure(s.consumption, 2)) kWh/km net"),
                String(localized: "\(figure(s.regenerationRate * 100)) % returned to the line")
            ])
        case .network:
            guard let link else { return .init(tint: .secondary, lines: []) }
            let dropped = link.counters.dropped
            return .init(tint: link.state == .established ? .green : (link.state == .lost ? .red : .orange), lines: [
                link.state.title,
                link.isUp ? String(localized: "\(figure(link.counters.success * 100, 2)) % through, \(figure(Double(dropped))) lost") : ""
            ])
        case .journal:
            return .init(tint: .green, lines: [s.journal.last?.kind.title ?? "", String(localized: "Entries: \(s.journal.count)")])
        }
    }
}

private struct SystemCard: View {
    struct Summary {
        let tint: Color
        let lines: [String]
    }

    let section: SystemsSection
    let summary: Summary

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: section.symbol)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(section.title).font(.headline)
                    StatusDot(tint: summary.tint)
                }
                ForEach(Array(summary.lines.enumerated()), id: \.offset) { _, line in
                    Text(verbatim: line)
                        .font(.callout)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 78, alignment: .topLeading)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
        .contentShape(.rect(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }
}

/// The five cars, leading car on the right as on the desk displays.
private struct TrainDiagram: View {
    let s: TrainSystems

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Rame.cars.indices.reversed(), id: \.self) { car in
                CarCard(s: s, car: car)
            }
            Image(systemName: "arrowtriangle.right.fill")
                .foregroundStyle(.secondary)
                .accessibilityLabel("Direction of travel")
        }
    }
}

private struct CarCard: View {
    let s: TrainSystems
    let car: Int

    var body: some View {
        let spec = Rame.cars[car]
        let load = s.load(ofCar: car)
        let unit = s.unit(forCar: car)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(verbatim: spec.name).font(.title3.bold())
                Spacer()
                Text(spec.kind == .motor ? "Motor car" : "Driving trailer")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            // The number painted on the car: it changes with the set that works the service.
            Text(verbatim: s.rame.cars[car])
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityLabel("Car number \(s.rame.cars[car])")
            Meter(fraction: load, tint: load >= 1 ? .red : (load >= 0.75 ? .orange : .green))
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 3) {
                GridRow {
                    Text("Load").foregroundStyle(.secondary)
                    Text(verbatim: figure(load * 100) + " %").gridColumnAlignment(.trailing)
                }
                GridRow {
                    Text("Passengers").foregroundStyle(.secondary)
                    Text(verbatim: figure(s.saloons[car].passengers))
                }
                GridRow {
                    Text("Effort").foregroundStyle(.secondary)
                    Text(verbatim: unit.map { signedFigure($0.effort / 1000) + " kN" } ?? "—")
                }
                GridRow {
                    Text("Cylinders").foregroundStyle(.secondary)
                    Text(verbatim: figure(s.brakes[car].cylinder, 1) + " bar")
                }
                GridRow {
                    Text("Saloon").foregroundStyle(.secondary)
                    Text(verbatim: figure(s.saloons[car].temperature, 1) + " °C")
                }
            }
            .font(.callout)
            .monospacedDigit()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(spec.kind == .motor ? Color.accentColor.opacity(0.7) : Color.secondary.opacity(0.35)))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Supply

private struct SupplyPane: View {
    let s: TrainSystems

    var body: some View {
        let power = s.supply.power / 1000
        Panel(title: "Collection from the Guide Bars") {
            Tiles {
                Readout(title: "Line voltage", value: figure(s.supply.voltage), unit: "V", tint: s.supply.voltage < 650 ? .orange : .primary)
                Readout(title: "Line current", value: signedFigure(s.supply.current), unit: "A")
                Readout(title: "Power at the shoes", value: signedFigure(power), unit: "kW")
                Readout(title: "Line receptivity", value: figure(s.supply.receptivity * 100), unit: "%", tint: s.supply.receptivity < 0.5 ? .orange : .primary)
                Readout(title: "Nearest substation", value: figure(s.supply.substationDistance), unit: "m")
            }
        }
        Panel(title: "Line Voltage, Last Two Minutes") {
            HistoryChart(samples: s.history, unit: "V", domain: 600...920) { $0.voltage }
        }
        Panel(title: "Line Breakers") {
            Sheet(columns: ["Motor car", "Breaker", "Filter voltage (V)", "Current (A)", "Power (kW)"],
                  rows: s.traction.map { unit in
                      [.init(Rame.cars[unit.car].name),
                       .init(unit.breakerClosed ? String(localized: "Closed") : String(localized: "Open"), unit.breakerClosed ? .green : .red),
                       .init(figure(unit.filterVoltage)), .init(signedFigure(unit.current)), .init(signedFigure(unit.power / 1000))]
                  })
        }
        Panel(title: "Collector Shoes") {
            Sheet(columns: ["Bogie", "Wear strip left (mm)"],
                  rows: s.bogies.enumerated().map { index, bogie in
                      [.init("\(Rame.cars[bogie.car].name) · \(index % 2 + 1)"), .init(figure(bogie.shoeThickness, 1), bogie.shoeThickness < 8 ? .orange : .primary)]
                  })
        }
    }
}

/// One measurement over the two minutes the model remembers.
private struct HistoryChart: View {
    let samples: [TrainSystems.Sample]
    let unit: String
    let domain: ClosedRange<Double>
    let value: (TrainSystems.Sample) -> Double

    var body: some View {
        let end = samples.last?.time ?? 0
        Chart(samples) { sample in
            LineMark(x: .value("Seconds ago", sample.time - end), y: .value(unit, value(sample)))
                .interpolationMethod(.monotone)
        }
        .chartXScale(domain: -Double(TrainSystems.historyLength) * TrainSystems.sampleInterval...0)
        .chartYScale(domain: domain)
        .chartYAxisLabel(unit)
        .frame(height: 150)
        .clipped()
        .accessibilityLabel(Text(verbatim: unit))
    }
}

// MARK: - Traction

private struct TractionPane: View {
    let s: TrainSystems

    var body: some View {
        let effort = s.traction.reduce(0) { $0 + $1.effort }
        Panel(title: "Traction Chains") {
            Tiles {
                Readout(title: "Effort at the rail", value: signedFigure(effort / 1000, 1), unit: "kN")
                Readout(title: "Power at the DC links", value: signedFigure(s.tractionPower / 1000), unit: "kW")
                Readout(title: "Hottest winding", value: figure(s.hottestWinding), unit: "°C", tint: s.hottestWinding > 115 ? .orange : .primary)
            }
        }
        Panel(title: "Inverters") {
            Sheet(columns: ["Motor car", "Breaker", "Filter voltage (V)", "Line current (A)", "Effort (kN)", "Modulation", "Inverter (°C)", "Rheostat (°C)"],
                  rows: s.traction.map { unit in
                      [.init(Rame.cars[unit.car].name),
                       .init(unit.breakerClosed ? String(localized: "Closed") : String(localized: "Open"), unit.breakerClosed ? .green : .red),
                       .init(figure(unit.filterVoltage)), .init(signedFigure(unit.current)), .init(signedFigure(unit.effort / 1000, 1)),
                       .init(String(localized: unit.modulation.title), unit.modulation == .blocked ? .secondary : .primary),
                       .init(figure(unit.inverterTemperature), unit.inverterTemperature > 75 ? .orange : .primary),
                       .init(figure(unit.rheostatTemperature), unit.rheostatTemperature > 180 ? .orange : .primary)]
                  })
        }
        Panel(title: "Motors") {
            Sheet(columns: ["Motor", "Torque (N·m)", "Speed (rpm)", "Phase current (A)", "Voltage (V)", "Frequency (Hz)", "Slip (Hz)", "Shaft power (kW)",
                            "Winding (°C)", "Bearing (°C)"],
                  rows: s.traction.flatMap { unit in
                      unit.motors.enumerated().map { index, motor in
                          [Sheet.Cell("\(Rame.cars[unit.car].name) · \(index + 1)"), .init(signedFigure(motor.torque)), .init(figure(motor.speed)),
                           .init(figure(motor.current)), .init(figure(motor.voltage)), .init(figure(motor.frequency, 1)), .init(signedFigure(motor.slip, 2)),
                           .init(signedFigure(motor.power / 1000)),
                           .init(figure(motor.windingTemperature), motor.windingTemperature > 115 ? .orange : .primary), .init(figure(motor.bearingTemperature))]
                      }
                  })
        }
        Text("Each motor car has one GTO inverter feeding the asynchronous motor of each of its bogies. Below base speed the inverter chops with fewer and fewer pulses as the frequency rises; above it the motors run on a plain six-step wave with weakened flux.")
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Braking

private struct BrakingPane: View {
    let s: TrainSystems

    var body: some View {
        Panel(title: "Braking Effort") {
            Tiles {
                Readout(title: "Electric brake", value: figure(s.electricBrakeForce / 1000, 1), unit: "kN", tint: s.electricBrakeForce > 500 ? .cyan : .primary)
                Readout(title: "Disc brakes", value: figure(s.frictionBrakeForce / 1000, 1), unit: "kN", tint: s.frictionBrakeForce > 500 ? .orange : .primary)
                Readout(title: "In the rheostats", value: figure(s.rheostatPower / 1000), unit: "kW", tint: s.rheostatPower > 20_000 ? .orange : .primary)
                Readout(title: "Line receptivity", value: figure(s.supply.receptivity * 100), unit: "%")
            }
        }
        Panel(title: "By Car") {
            Sheet(columns: ["Car", "Cylinders (bar)", "Discs (kN)", "Motors (kN)", "Electric brake", "Rheostat (°C)", "Discs (°C)", "Linings (mm)"],
                  rows: Rame.cars.indices.map { car in
                      let brake = s.brakes[car]
                      let unit = s.unit(forCar: car)
                      return [.init(Rame.cars[car].name),
                              .init(figure(brake.cylinder, 1), brake.cylinder > 0.25 ? .orange : .primary),
                              .init(figure(brake.frictionForce / 1000, 1)),
                              .init(unit == nil ? "—" : figure(brake.electricForce / 1000, 1)),
                              .init(unit.map { String(localized: $0.brakeMode.title) } ?? "—"),
                              .init(unit.map { figure($0.rheostatTemperature) } ?? "—"),
                              .init(brake.discTemperature.map { figure($0) }.joined(separator: " / ")),
                              .init(brake.padThickness.map { figure($0, 1) }.joined(separator: " / "), (brake.padThickness.min() ?? 0) < 6 ? .orange : .primary)]
                  })
        }
        Panel(title: "Brake Cylinders, Last Two Minutes") {
            HistoryChart(samples: s.history, unit: "bar", domain: 0...4) { $0.cylinder }
        }
        Text("The motors do as much of the service braking as they can, returning the energy to the line when another train can use it and burning it in the rheostats when none can. The discs take over as the train comes to rest, hold it there, and do all the work in an emergency application.")
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Air

private struct AirPane: View {
    let s: TrainSystems

    var body: some View {
        Panel(title: "Main Reservoir Pipe") {
            HStack(alignment: .center, spacing: 20) {
                Readout(title: "Pressure", value: figure(s.air.mainReservoir, 2), unit: "bar", tint: s.air.mainReservoir < Rame.compressorCutIn.lag ? .orange : .primary)
                    .frame(width: 130)
                HStack(spacing: 8) {
                    Text(verbatim: "5").font(.caption).foregroundStyle(.secondary)
                    Meter(fraction: (s.air.mainReservoir - 5) / 5, tint: s.air.mainReservoir < Rame.compressorCutIn.lag ? .orange : .green, height: 10)
                    Text(verbatim: "10").font(.caption).foregroundStyle(.secondary)
                }
            }
            Text("The lead compressor starts at \(figure(Rame.compressorCutIn.lead, 1)) bar, the second joins it at \(figure(Rame.compressorCutIn.lag, 1)) bar, and both stop at \(figure(Rame.compressorCutOut, 1)) bar.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        Panel(title: "Compressors") {
            Sheet(columns: ["Car", "State", "Duty", "Delivery (°C)", "Run this service", "Hours", "Starts"],
                  rows: s.air.compressors.map { compressor in
                      [.init(Rame.cars[compressor.car].name),
                       .init(compressor.running ? String(localized: "Running") : String(localized: "Stopped"), compressor.running ? .green : .secondary),
                       .init(compressor.lead ? String(localized: "Lead") : String(localized: "Standby")),
                       .init(figure(compressor.temperature)), .init(duration(compressor.runTime)),
                       .init(figure(compressor.hours)), .init(figure(Double(compressor.starts)))]
                  })
        }
        Panel(title: "Main Reservoir, Last Two Minutes") {
            HistoryChart(samples: s.history, unit: "bar", domain: 6.5...9.5) { $0.reservoir }
        }
        Panel(title: "Suspension and Load Weighing") {
            Sheet(columns: ["Car", "Air springs, front (bar)", "Air springs, rear (bar)", "Weighed load (%)", "Cylinders (bar)"],
                  rows: Rame.cars.indices.map { car in
                      [.init(Rame.cars[car].name), .init(figure(s.air.suspension[car * 2], 2)), .init(figure(s.air.suspension[car * 2 + 1], 2)),
                       .init(figure(s.weighedLoad(ofCar: car) * 100)), .init(figure(s.brakes[car].cylinder, 1))]
                  })
        }
    }
}

// MARK: - Doors

private struct DoorsPane: View {
    let s: TrainSystems
    @State private var side = DoorSide.right

    var body: some View {
        Panel(title: "Door State") {
            VStack(alignment: .leading, spacing: 10) {
                DoorRow(title: "Left", doors: s.leftDoors)
                DoorRow(title: "Right", doors: s.rightDoors)
                HStack(spacing: 14) {
                    Label { Text("Closed and locked") } icon: { StatusDot(tint: .green) }
                    Label { Text("Moving") } icon: { StatusDot(tint: .red) }
                    Label { Text("Open") } icon: { StatusDot(tint: .orange) }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        Panel(title: "Door Operators") {
            Picker("Side", selection: $side) {
                Text("Left").tag(DoorSide.left)
                Text("Right").tag(DoorSide.right)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 200)
            let doors = side == .left ? s.leftDoors : s.rightDoors
            Sheet(columns: ["Door", "State", "Opening (%)", "Operator current (A)", "Cycles"],
                  rows: doors.enumerated().map { index, door in
                      let state: (String, Color) = door.position > 0.98 ? (String(localized: "Open"), .orange)
                          : (door.position > 0.02 ? (String(localized: "Moving"), .red)
                             : (door.locked ? (String(localized: "Locked"), .green) : (String(localized: "Closed"), .primary)))
                      return [.init("\(Rame.cars[index / Rame.doorsPerSide].name) · \(index % Rame.doorsPerSide + 1)"), .init(state.0, state.1),
                              .init(figure(door.position * 100)), .init(figure(door.current, 1)), .init(figure(Double(door.cycles)))]
                  })
        }
        Text("Every car has three double-leaf doors a side, \(figure(Rame.doorWidth, 2)) m wide, worked by electric screw-drive operators from the 72 V supply.")
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Fifteen doors as lamps, grouped by car with the leading car on the right.
private struct DoorRow: View {
    let title: LocalizedStringResource
    let doors: [TrainSystems.Door]

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
                .frame(width: 54, alignment: .leading)
                .foregroundStyle(.secondary)
            ForEach(Rame.cars.indices.reversed(), id: \.self) { car in
                HStack(spacing: 4) {
                    ForEach((0..<Rame.doorsPerSide).reversed(), id: \.self) { n in
                        let door = doors[car * Rame.doorsPerSide + n]
                        RoundedRectangle(cornerRadius: 3)
                            .fill(door.position > 0.98 ? Color.orange : (door.position > 0.02 ? Color.red : Color.green))
                            .frame(width: 22, height: 14)
                    }
                }
                .padding(5)
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 6))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: Rame.cars[car].name))
            }
            Image(systemName: "arrowtriangle.right.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Direction of travel")
        }
    }
}

// MARK: - Auxiliaries

private struct AuxiliariesPane: View {
    let s: TrainSystems

    var body: some View {
        Panel(title: "Auxiliary Supplies") {
            Tiles {
                Readout(title: "Taken from the line", value: figure(s.auxiliaryPower / 1000, 1), unit: "kW")
                Readout(title: "Cab temperature", value: figure(s.cabTemperature, 1), unit: "°C")
                Readout(title: "Cab air conditioning", value: s.cabCooling ? String(localized: "Running") : String(localized: "Stopped"))
                Readout(title: "Low-voltage load", value: s.shedding ? String(localized: "Shed") : String(localized: "Carried in full"))
            }
        }
        Panel(title: "Static Converters") {
            Sheet(columns: ["Car", "Input at 750 V (A)", "400 V three-phase (kW)", "72 V DC (kW)", "Temperature (°C)"],
                  rows: s.converters.map { converter in
                      [.init(Rame.cars[converter.car].name), .init(figure(converter.inputCurrent, 1)), .init(figure(converter.acLoad / 1000, 1)),
                       .init(figure(converter.dcLoad / 1000, 1)), .init(figure(converter.temperature))]
                  })
        }
        Panel(title: "Batteries") {
            Sheet(columns: ["Car", "Voltage (V)", "Current (A)", "Charge (%)", "Temperature (°C)"],
                  rows: s.batteries.map { battery in
                      [.init(Rame.cars[battery.car].name), .init(figure(battery.voltage, 1)), .init(signedFigure(battery.current, 1)),
                       .init(figure(battery.charge * 100), battery.charge < 0.5 ? .orange : .green), .init(figure(battery.temperature))]
                  })
        }
        Text("Each end car carries a static converter that turns 750 V into 400 V three-phase for the compressors and fans, and 72 V DC for lighting, control and the door operators. A battery floats on each one.")
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        Text("With the DÉLESTAGE switch on 1 the low-voltage load is shed so that the batteries last: the saloons keep only their emergency lighting, and their ventilation and the cab's air conditioning stop.")
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Running gear

private struct RunningPane: View {
    let s: TrainSystems
    @State private var selected = 0

    var body: some View {
        Panel(title: "Bogies") {
            Sheet(columns: ["Bogie", "Load tyres (bar)", "Hottest (°C)", "Guide tyres (bar)", "Hottest (°C)", "Bearings (°C)", "Gear oil (°C)"],
                  rows: s.bogies.enumerated().map { index, bogie in
                      let low = bogie.loadTyres.contains { $0.pressure < 8 }
                      return [.init("\(Rame.cars[bogie.car].name) · \(index % 2 + 1)", bogie.motored ? Color.accentColor : .primary),
                              .init(bogie.loadTyres.map { figure($0.pressure, 1) }.joined(separator: "  "), low ? .red : .primary),
                              .init(figure(bogie.loadTyres.map(\.temperature).max() ?? 0)),
                              .init(bogie.guideTyres.map { figure($0.pressure, 1) }.joined(separator: "  ")),
                              .init(figure(bogie.guideTyres.map(\.temperature).max() ?? 0)),
                              .init(figure(bogie.hubTemperature)),
                              .init(bogie.motored ? figure(bogie.gearTemperature) : "—")]
                  })
        }
        Panel(title: "Tyres of One Bogie") {
            Picker("Bogie", selection: $selected) {
                ForEach(s.bogies.indices, id: \.self) { index in
                    Text(verbatim: "\(Rame.cars[s.bogies[index].car].name) · \(index % 2 + 1)").tag(index)
                }
            }
            .frame(width: 220)
            let bogie = s.bogies[min(selected, s.bogies.count - 1)]
            VStack(alignment: .leading, spacing: 12) {
                TyreRow(title: "Load tyres", tyres: bogie.loadTyres, nominal: Rame.loadTyrePressure)
                TyreRow(title: "Guide tyres", tyres: bogie.guideTyres, nominal: Rame.guideTyrePressure)
            }
        }
        Text("Each bogie runs on four nitrogen-filled load tyres, each beside a steel safety wheel, and is steered by four horizontal guide tyres bearing on the guide bars. Pressures rise as the tyres warm up. The set has run \(figure(s.odometer)) km.")
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct TyreRow: View {
    let title: LocalizedStringResource
    let tyres: [TrainSystems.Tyre]
    let nominal: Double

    private static let positions: [LocalizedStringResource] = ["Front left", "Front right", "Rear left", "Rear right"]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.medium))
            HStack(spacing: 22) {
                ForEach(Array(tyres.enumerated()), id: \.offset) { index, tyre in
                    VStack(spacing: 4) {
                        PressureRing(pressure: tyre.pressure, nominal: nominal)
                        Text(TyreRow.positions[index % 4]).font(.caption)
                        Text(verbatim: "\(figure(tyre.temperature)) °C · \(figure(tyre.tread, 1)) mm")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

// MARK: - Passengers

private struct PassengersPane: View {
    let s: TrainSystems

    var body: some View {
        let aboard = s.saloons.reduce(0) { $0 + $1.passengers }
        let capacity = Rame.cars.reduce(0) { $0 + $1.capacity }
        Panel(title: "The Train") {
            Tiles {
                Readout(title: "Passengers aboard", value: figure(aboard))
                Readout(title: "Capacity", value: figure(Double(capacity)))
                Readout(title: "Mass of the train", value: figure(s.mass / 1000, 1), unit: "t")
                Readout(title: "Air around the train", value: figure(s.ambient, 1), unit: "°C")
            }
        }
        Panel(title: "By Car") {
            Sheet(columns: ["Car", "Number", "Passengers", "Places", "Load (%)", "Mass (t)", "Saloon (°C)", "Ventilation"],
                  rows: Rame.cars.indices.map { car in
                      let load = s.load(ofCar: car)
                      let saloon = s.saloons[car]
                      let fans = saloon.ventilation == 2 ? String(localized: "High") : (saloon.ventilation == 1 ? String(localized: "Low") : String(localized: "Stopped"))
                      return [.init(Rame.cars[car].name), .init(s.rame.cars[car], .secondary), .init(figure(saloon.passengers)),
                              .init(figure(Double(Rame.cars[car].capacity)), .secondary),
                              .init(figure(load * 100), load >= 1 ? .red : (load >= 0.75 ? .orange : .primary)),
                              .init(figure(s.mass(ofCar: car) / 1000, 1)),
                              .init(figure(saloon.temperature, 1), saloon.temperature > 28 ? .orange : .primary), .init(fans)]
                  })
        }
        Text("Passengers are counted car by car as they get in and out at each stop, and the load is that count over the car's places at four standing to the square metre. The saloons are ventilated, not refrigerated: every passenger adds about a hundred watts, and the fans go to full speed when a car is warm or busy.")
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Energy

private struct EnergyPane: View {
    let s: TrainSystems

    var body: some View {
        let e = s.energy, stats = s.statistics
        let km = stats.distance / 1000
        let elapsed = stats.moving + stats.standing
        Panel(title: "Energy Since the Start of the Service") {
            Tiles {
                Readout(title: "Drawn from the line", value: kilowattHours(e.drawn), unit: "kWh", tint: .orange)
                Readout(title: "Returned to the line", value: kilowattHours(e.returned), unit: "kWh", tint: .cyan)
                Readout(title: "Burnt in the rheostats", value: kilowattHours(e.rheostat), unit: "kWh")
                Readout(title: "Auxiliaries", value: kilowattHours(e.auxiliaries), unit: "kWh")
                Readout(title: "Heat in the discs", value: kilowattHours(e.friction), unit: "kWh")
                Readout(title: "Net consumption", value: figure(s.consumption, 2), unit: "kWh/km")
                Readout(title: "Returned", value: figure(s.regenerationRate * 100), unit: "%")
            }
        }
        Panel(title: "Power at the Shoes, Last Two Minutes") {
            PowerChart(samples: s.history)
        }
        Panel(title: "Speed, Last Two Minutes") {
            HistoryChart(samples: s.history, unit: "km/h", domain: 0...80) { $0.speed }
        }
        Panel(title: "This Service") {
            Tiles(minimum: 170) {
                Readout(title: "Distance", value: figure(km, 2), unit: "km")
                Readout(title: "Commercial speed", value: figure(elapsed > 1 ? km / (elapsed / 3600) : 0, 1), unit: "km/h")
                Readout(title: "Top speed", value: figure(stats.maxSpeed * 3.6), unit: "km/h")
                Readout(title: "Powering", value: duration(stats.powering))
                Readout(title: "Coasting", value: duration(stats.coasting))
                Readout(title: "Braking", value: duration(stats.braking))
                Readout(title: "Standing", value: duration(stats.standing))
                Readout(title: "Brake applications", value: figure(Double(stats.serviceBrakings)))
                Readout(title: "Emergency applications", value: figure(Double(stats.emergencyBrakings)))
                Readout(title: "Door cycles", value: figure(Double(stats.doorCycles)))
                Readout(title: "Compressor starts", value: figure(Double(stats.compressorStarts)))
                Readout(title: "Peak power", value: figure(stats.peakPower / 1000), unit: "kW")
                Readout(title: "Peak line current", value: figure(stats.peakCurrent), unit: "A")
                Readout(title: "Line voltage range", value: "\(figure(stats.minVoltage))–\(figure(stats.maxVoltage))", unit: "V")
                Readout(title: "Hottest winding", value: figure(stats.maxWinding), unit: "°C")
                Readout(title: "Hottest rheostat", value: figure(stats.maxRheostat), unit: "°C")
                Readout(title: "Hottest disc", value: figure(stats.maxDisc), unit: "°C")
                Readout(title: "Odometer", value: figure(s.odometer), unit: "km")
            }
        }
    }
}

/// Power through the shoes: drawn above the axis, returned below it.
private struct PowerChart: View {
    let samples: [TrainSystems.Sample]

    var body: some View {
        let end = samples.last?.time ?? 0
        Chart(samples) { sample in
            AreaMark(x: .value("Seconds ago", sample.time - end), y: .value("kW", max(sample.power, 0)), series: .value("Flow", "drawn"), stacking: .unstacked)
                .foregroundStyle(.orange)
            AreaMark(x: .value("Seconds ago", sample.time - end), y: .value("kW", min(sample.power, 0)), series: .value("Flow", "returned"), stacking: .unstacked)
                .foregroundStyle(.cyan)
        }
        .chartXScale(domain: -Double(TrainSystems.historyLength) * TrainSystems.sampleInterval...0)
        .chartYScale(domain: -1_800...2_400)
        .chartYAxisLabel("kW")
        .frame(height: 170)
        .clipped()
        .accessibilityLabel("Power at the shoes")
    }
}

// MARK: - Journal

private struct JournalPane: View {
    let s: TrainSystems

    var body: some View {
        Panel(title: "Events, Newest First") {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 6) {
                ForEach(s.journal.reversed()) { event in
                    GridRow {
                        Text(verbatim: Game.clockString(event.clock))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Text(verbatim: event.kind.title)
                            .foregroundStyle(event.kind.tint)
                    }
                }
            }
        }
    }
}

// MARK: - Network

extension PCCLink.State {
    var title: String {
        switch self {
        case .searching: String(localized: "Looking for a cell")
        case .signingIn: String(localized: "Signing in")
        case .established: String(localized: "Link established")
        case .degraded: String(localized: "Link degraded")
        case .lost: String(localized: "Link lost")
        }
    }
}

extension PCCLink.Step {
    /// The step of signing in, in the reader's language.
    var title: String {
        switch self {
        case .scan: String(localized: "Channel scan")
        case .radio: String(localized: "Radio synchronisation")
        case .authentication: String(localized: "Authentication (802.1X)")
        case .admission: String(localized: "Admission control")
        case .addressing: String(localized: "Router address")
        case .routing: String(localized: "Routing")
        case .time: String(localized: "Time synchronisation")
        case .tunnel: String(localized: "Encrypted tunnel")
        case .zone: String(localized: "Zone controller session")
        case .database: String(localized: "Track data")
        case .supervision: String(localized: "Registration with the control centre")
        case .discovery: String(localized: "Traffic picture")
        case .localisation: String(localized: "Localisation")
        }
    }
}

extension PCCLink.Equipment {
    func title(zone: Int) -> String {
        switch self {
        case .gateway: String(localized: "Security gateway")
        case .authentication: String(localized: "Authentication server")
        case .zoneController: String(localized: "Zone controller \(zone + 1)")
        case .supervision: String(localized: "Supervision at the control centre")
        case .time: String(localized: "Time server")
        case .maintenance: String(localized: "Maintenance server")
        }
    }
}

extension PCCLink.FlowKind {
    var title: String {
        switch self {
        case .location: String(localized: "Location report")
        case .status: String(localized: "Train status")
        case .authority: String(localized: "Movement authority")
        case .lineData: String(localized: "Line data")
        case .health: String(localized: "Health check")
        case .regulation: String(localized: "Regulation orders")
        }
    }
}

/// The train's link to the control centre: the radios, how the train stands with the network, what it
/// reaches at the wayside, and what has become of every message.
private extension PCCLink.CentreAlarm.Kind {
    /// What is wrong with the control centre, in the language the app runs in.
    var title: String {
        switch self {
        case let .unreachable(seconds): String(localized: "The control centre has not answered for \(PCCLink.span(seconds))")
        case .closing: String(localized: "The control centre is closing the line")
        case .emergencyStop: String(localized: "General emergency stop of the line")
        case .braked: String(localized: "Emergency brake ordered by the control centre")
        case .lineRefused: String(localized: "The control centre would not hand over its line")
        case .lineUnusable: String(localized: "The control centre's line cannot be built")
        case .lineUnknown: String(localized: "The control centre's line is unknown to this version of Cabine")
        case .lineOtherRevision: String(localized: "The control centre runs another revision of the line")
        case .authorityExpired: String(localized: "Movement authority expired")
        case .lineOutOfService: String(localized: "Line service is off at the control centre")
        case let .otherLine(name, fetching): fetching ? String(localized: "Fetching \(name) from the control centre")
                                                        : String(localized: "The control centre is running \(name)")
        case .noLine: String(localized: "The control centre is on no line")
        case .notRegistered: String(localized: "Train not in service with the control centre")
        case let .authorityStale(seconds): String(localized: "Movement authority not renewed for \(PCCLink.span(seconds))")
        case .pictureStale: String(localized: "The picture of the traffic is out of date")
        case let .slow(seconds): String(localized: "Slow answers: \(Int((seconds * 1000).rounded())) ms")
        case .held: String(localized: "Held at the platform by order of the control centre")
        case .call: String(localized: "The control centre is calling")
        case .message: String(localized: "A message from the control centre awaits acknowledgement")
        }
    }
}

private struct NetworkPane: View {
    let s: TrainSystems
    let link: PCCLink?

    var body: some View {
        if let link {
            content(link)
        } else {
            Text("The link to the control centre opens when a service starts.")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func content(_ l: PCCLink) -> some View {
        let lost = l.state == .lost
        Panel(title: "The Link") {
            Tiles {
                Readout(title: "State", value: l.state == .signingIn ? String(localized: "Signing in, step \(l.stepsDone + 1) of \(PCCLink.Step.allCases.count)") : l.state.title,
                        tint: l.state == .established ? .green : (lost ? .red : .orange))
                Readout(title: "Answers in", value: l.isUp ? figure(l.latency) : "—", unit: "ms", tint: l.latency > 150 ? .orange : .primary)
                Readout(title: "Messages lost", value: l.isUp ? figure(l.loss * 100, 1) : "—", unit: "%", tint: l.loss > 0.01 ? .orange : .primary)
                Readout(title: "Sent", value: figure(l.uplinkRate / 1000, 1), unit: "kbit/s")
                Readout(title: "Received", value: figure(l.downlinkRate / 1000, 1), unit: "kbit/s")
                // In PCC mode the wayside is a real control centre: which one, and whether it answers.
                Readout(title: "Control centre",
                        value: l.centre.map { $0.connected ? ($0.name.isEmpty ? "PCC" : $0.name) : String(localized: "Not answering") } ?? String(localized: "Simulated by the game"),
                        tint: l.centre.map { $0.connected ? .green : .red } ?? .secondary)
            }
        }
        // PCC mode: the connection to the real control centre as it stands, and what is wrong with it.
        if let centre = l.centre {
            Panel(title: "Control Centre") {
                Tiles {
                    Readout(title: "Name", value: centre.name.isEmpty ? "PCC" : centre.name, tint: centre.connected ? .primary : .secondary)
                    Readout(title: "Address", value: centre.address.isEmpty ? "—" : centre.address, tint: centre.connected ? .primary : .secondary)
                    Readout(title: "State", value: standing(centre), tint: !centre.connected ? .red : (centre.inService ? .green : .orange))
                    Readout(title: "Its line", value: centre.line ?? String(localized: "No line"), tint: centre.onLine ? .primary : .orange)
                    Readout(title: "Trains on it", value: centre.onLine ? figure(Double(centre.rames)) : "—")
                    Readout(title: "Of them cabs", value: centre.onLine ? figure(Double(centre.cabs)) : "—")
                    Readout(title: "Round trip", value: centre.roundTrip.map { figure($0 * 1000) } ?? "—", unit: "ms",
                            tint: (centre.roundTrip ?? 0) > 0.25 ? .orange : .primary)
                    Readout(title: "Last heard", value: figure(centre.silence, 1), unit: "s", tint: centre.connected ? .primary : .red)
                    Readout(title: "Messages sent", value: figure(Double(centre.sent)))
                    Readout(title: "Messages received", value: figure(Double(centre.received)))
                }
                let alarms = l.centreAlarms
                if alarms.isEmpty {
                    Label("Nothing is wrong with the connection.", systemImage: "checkmark.circle")
                        .foregroundStyle(.secondary)
                } else {
                    Sheet(columns: ["Alarm", "Weight"],
                          rows: alarms.map { [.init($0.kind.title, $0.alarm ? .red : .orange),
                                              .init($0.alarm ? String(localized: "Alarm") : String(localized: "Caution"), .secondary)] })
                }
            }
        }
        Panel(title: "Radios") {
            Sheet(columns: ["Radio", "Access point", "Level (dBm)", "Cell", "Channel (MHz)"],
                  rows: [(String(localized: "Front"), l.front), (String(localized: "Rear"), l.rear)].map { name, radio in
                      [.init(name), .init(radio.attached ? String(format: "%03d", radio.accessPoint) : "—"),
                       .init(radio.attached ? figure(radio.level) : "—", !radio.attached ? .red : (radio.level >= PCCLink.plannedLevel ? .primary : .orange)),
                       .init(String(format: "%02d", l.cell + 1)), .init(figure(l.channel, 1))]
                  })
        }
        Panel(title: "Signing In") {
            Sheet(columns: ["Step", "Done after (s)", "Result"], rows: startup(l))
        }
        Panel(title: "Access and Security") {
            Sheet(columns: ["Step", "State", "Detail"], rows: access(l))
        }
        Panel(title: "Wayside Equipment") {
            Sheet(columns: ["Equipment", "Address", "Answers in (ms)"],
                  rows: PCCLink.Equipment.allCases.map { equipment in
                      let answer = l.answer(of: equipment)
                      return [.init(equipment.title(zone: l.zone)), .init(l.address(of: equipment), .secondary),
                              .init(answer.map { figure($0) } ?? (lost ? String(localized: "Unreachable") : "—"), lost ? .red : .primary)]
                  })
        }
        Panel(title: "Messages Since Signing In") {
            let n = l.counters
            Tiles {
                Readout(title: "Sent", value: figure(Double(n.sent)))
                Readout(title: "Acknowledged", value: figure(Double(n.acknowledged)))
                Readout(title: "Received", value: figure(Double(n.received)))
                Readout(title: "Lost", value: figure(Double(n.sent - n.acknowledged + n.missed)), tint: n.sent - n.acknowledged + n.missed > 0 ? .orange : .primary)
                Readout(title: "Rejected", value: figure(Double(n.rejected)), tint: n.rejected > 0 ? .orange : .primary)
                Readout(title: "Delivered", value: n.sent + n.received > 0 ? figure(n.success * 100, 2) : "—", unit: "%", tint: n.success < 0.99 ? .orange : .green)
            }
            Tiles {
                Readout(title: "Cell changes", value: figure(Double(n.cellChanges)))
                Readout(title: "Zone transfers", value: figure(Double(n.zoneTransfers)))
                Readout(title: "Changes of radio", value: figure(Double(l.access.changes)))
                Readout(title: "Other trains known", value: l.isUp ? figure(Double(l.others.count)) : "—")
            }
        }
        Panel(title: "What Is Exchanged") {
            Sheet(columns: ["Flow", "Direction", "Every (ms)", "Messages"],
                  rows: l.flows.map { flow in
                      [.init(flow.kind.title), .init(flow.kind.isUplink ? String(localized: "Train to wayside") : String(localized: "Wayside to train"), .secondary),
                       .init(flow.kind.period.map { figure($0 * 1000) } ?? "—"), .init(figure(Double(flow.frames)))]
                  })
        }
        Text("The train reaches the control centre by the radio of its signalling system, in the 5.9 GHz band, and by a TETRA radio for voice. Before anything is exchanged it proves who it is, is admitted to the signalling network and opens an encrypted tunnel; every message it receives is then checked for its place in the sequence, its time and its safety code, and one that fails is rejected. The wayside is simulated, unless the game is in PCC mode, when it is a real control centre's. One thing that comes over this link decides how the train runs: its movement authority. If that stops being renewed, the train is braked to a stand (with Relaxed rules, only while it is driving itself: a driver is just told).")
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// How far the train has got with a real control centre.
    private func standing(_ centre: PCCLink.Reach) -> String {
        if !centre.connected { return String(localized: "Not answering") }
        if !centre.onLine { return centre.fetchingLine ? String(localized: "Fetching its line") : String(localized: "Connected, not on its line") }
        return centre.inService ? String(localized: "Train in service") : String(localized: "On its line")
    }

    /// One row for each step of signing in: how long after the radios began to listen it was done, and what
    /// it settled, as things stood then; and a last row for the first movement authority.
    private func startup(_ l: PCCLink) -> [[Sheet.Cell]] {
        let u = l.startup
        func result(_ step: PCCLink.Step) -> String {
            switch step {
            case .scan: String(localized: "Cell \(String(format: "%02d", u.cell + 1)), access point \(String(format: "%03d", u.accessPoint)), \(figure(u.level)) dBm")
            case .radio: String(localized: "\(figure(PCCLink.channels[u.cell % PCCLink.channels.count], 1)) MHz, slot \(u.slot) of \(PCCLink.slots)")
            case .authentication: String(localized: "EAP-TLS, certificate of rame \(s.rame.label)")
            case .admission: String(localized: "Signalling network \(PCCLink.signallingNetwork)")
            case .addressing: l.address + "/24"
            case .routing: u.byFront ? String(localized: "Radio paths: \(u.paths), sending by the front radio") : String(localized: "Radio paths: \(u.paths), sending by the rear radio")
            case .time: String(localized: "Clock corrected by \(u.offset) ms")
            case .tunnel: String(localized: "IKEv2, gateway \(l.address(of: .gateway))")
            case .zone: String(localized: "Zone controller \(u.zone + 1), \(l.zoneAddress)")
            case .database: String(localized: "Revision \(l.database.isEmpty ? "—" : l.database)")
            case .supervision: String(localized: "Mission received")
            case .discovery: String(localized: "Other trains: \(u.rames)")
            case .localisation: String(localized: "Chainage \(figure(u.chainage)) m, within \(figure(u.uncertainty, 1)) m")
            }
        }
        let done = l.stepsDone
        var rows: [[Sheet.Cell]] = PCCLink.Step.allCases.map { step in
            let finished = step.rawValue < done && step.rawValue < u.times.count
            let time: Sheet.Cell = finished ? .init(figure(u.times[step.rawValue], 2)) : (l.step == step ? .init(String(localized: "In progress"), .orange) : .init("—", .secondary))
            return [.init(step.title), time, .init(finished ? result(step) : "", .secondary)]
        }
        rows.append([.init(String(localized: "Movement authority")),
                     u.authority.map { .init(figure($0, 2)) } ?? (l.isUp ? .init(String(localized: "In progress"), .orange) : .init("—", .secondary)),
                     .init(u.authority != nil ? String(localized: "Received: the train is under CBTC") : "", .secondary)])
        return rows
    }

    /// One row for each thing the network grants the train: what it is, whether it has it, and the detail.
    private func access(_ l: PCCLink) -> [[Sheet.Cell]] {
        func state(_ granted: Bool, _ step: PCCLink.Step, _ done: String) -> Sheet.Cell {
            if l.state == .lost { return .init(String(localized: "Suspended"), .red) }
            if granted { return .init(done, .green) }
            return l.step == step ? .init(String(localized: "In progress"), .orange) : .init("—", .secondary)
        }
        let a = l.access, n = l.counters
        return [
            [.init(String(localized: "Authentication (802.1X)")), state(a.authenticated, .authentication, String(localized: "Accepted")),
             .init(a.authenticated ? String(localized: "Certificate of rame \(s.rame.label), to be renewed in \(duration(a.reauthentication))") : "", .secondary)],
            [.init(String(localized: "Admission control")), state(a.admitted, .admission, String(localized: "Admitted")),
             .init(a.admitted ? String(localized: "Signalling network \(PCCLink.signallingNetwork)") : "", .secondary)],
            [.init(String(localized: "On-board router")), state(a.routed, .routing, String(localized: "Ready")),
             .init(a.routed ? (a.byFront ? String(localized: "\(l.address), sending by the front radio") : String(localized: "\(l.address), sending by the rear radio")) : "", .secondary)],
            [.init(String(localized: "Encrypted tunnel")), state(a.tunnelled, .tunnel, String(localized: "Open")),
             .init(a.tunnelled ? String(localized: "Keys to be renewed in \(duration(a.keys))") : "", .secondary)],
            [.init(String(localized: "Message checks")), state(l.isUp, .zone, String(localized: "Active")),
             .init(l.isUp ? (n.rejected == 0 ? String(localized: "No message rejected") : String(localized: "\(figure(Double(n.rejected))) rejected")) : "", n.rejected > 0 ? .orange : .secondary)]
        ]
    }
}

// MARK: - Development aid

extension SystemsView {
    /// Renders every pane to a PNG file without opening a window, to check the layouts against real figures.
    /// Returns the number of files written.
    @MainActor
    static func writePanes(for systems: TrainSystems, link: PCCLink? = nil, to directory: URL, width: CGFloat = 940) -> Int {
        var written = 0
        for section in SystemsSection.allCases {
            let pane = SystemsPane(section: section, systems: systems, link: link) { _ in }
                .padding(20)
                .frame(width: width, alignment: .topLeading)
                .background(Color(nsColor: .windowBackgroundColor))
                .environment(\.colorScheme, .dark)
            let renderer = ImageRenderer(content: pane)
            renderer.scale = 2
            guard let image = renderer.cgImage,
                  let destination = CGImageDestinationCreateWithURL(directory.appendingPathComponent("pane-\(section.rawValue).png") as CFURL,
                                                                    "public.png" as CFString, 1, nil) else { continue }
            CGImageDestinationAddImage(destination, image, nil)
            if CGImageDestinationFinalize(destination) { written += 1 }
        }
        return written
    }
}

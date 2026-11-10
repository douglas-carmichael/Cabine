//
//  HelpView.swift
//  Cabine
//
//  A compact driving manual (Help > Cabine Help).
//

import SwiftUI

struct HelpView: View {
    enum Topic: Hashable, CaseIterable {
        case driving, stations, signals, systems, keys

        var title: LocalizedStringResource {
            switch self {
            case .driving: "Driving"
            case .stations: "Stations"
            case .signals: "Signals"
            case .systems: "Systems"
            case .keys: "Controls"
            }
        }
    }

    @State private var topic = Topic.driving

    var body: some View {
        VStack(spacing: 0) {
            Picker("Topic", selection: $topic) {
                ForEach(Topic.allCases, id: \.self) { topic in
                    Text(topic.title).tag(topic)
                }
            }
            .pickerStyle(.tabs)
            .labelsHidden()
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 10)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch topic {
                    case .driving: driving
                    case .stations: stations
                    case .signals: signals
                    case .systems: systems
                    case .keys: keys
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(24)
            }
        }
        .frame(minWidth: 560, minHeight: 520)
    }

    private func section(_ title: LocalizedStringResource, symbol: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(title).font(.title3.bold())
            } icon: {
                Image(systemName: symbol).foregroundStyle(.tint)
            }
            content()
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var driving: some View {
        section("The controller", symbol: "arrow.up.and.down") {
            Text("The lever on the left of the desk is the traction and brake controller. Push it forward through T1 to T4 for power; pull it back through F1 to F5 to brake. All the way back is FU, the emergency brake.")
            Text("Drag the lever, scroll over it, or use W and S (or the up and down arrow keys). N returns it to neutral.")
        }
        section("Power and coasting", symbol: "bolt.fill") {
            Text("The train will not take power until the doors are closed and locked and the reverser is set to AV. Accelerate to just under the limit, then coast at 0: on rubber tyres the train loses speed steadily, so add a notch of power now and then.")
        }
        section("Braking", symbol: "gauge.with.dots.needle.33percent") {
            Text("Brake early and gently. From 60 km/h, F3 needs about 170 m to stop. Ease off as the train slows so that it comes to rest smoothly at the marker: passengers notice a harsh stop, and so does your comfort score.")
        }
        section("Automatic driving", symbol: "cpu") {
            Text("The CONDUITE selector has two automatic positions. On PA, press DÉPART with the doors closed, the controller at 0 and the reverser on AV: the train runs to the next station on its own and stops at the marker. You still open and close the doors and give each departure, as drivers do on lines that keep one in the cab.")
            Text("On CA the train runs the whole service by itself, the way driverless lines do: it opens the doors at the marker, closes them when departure is due and sets off again, waiting at the platform while the starting signal is red.")
            Text("While the train drives itself, the controller moves on its own to the notch the automatic driver is asking for. In either mode, taking the controller or braking in an emergency hands control back to you, from the notch the lever was in. Under CA the DÉPART button flashes until you return the controller to 0 and press it to hand the train back.")
        }
        section("Looking around", symbol: "eye") {
            Text("Drag anywhere outside a control to turn your head. Scroll or pinch to zoom in on the instruments. Press R to face forward again.")
        }
    }

    @ViewBuilder private var stations: some View {
        section("Stopping", symbol: "mappin.and.ellipse") {
            Text("Each platform has a yellow stop marker near its far end and a painted bar on the platform edge. Stop with the marker beside your right-hand window. Within half a metre is a perfect stop.")
        }
        section("Doors", symbol: "door.sliding.right.hand.open") {
            Text("Once stopped, press OUVERTURE DROITE (E). Platforms on this line are always on the right. Boarding takes a few seconds; the door display on the left of the desk shows its progress.")
            Text("When the DÉPART lamp lights, press FERMETURE (C). The buzzer sounds, the doors close and lock, and the PORTES lamp goes out. Then you may take power.")
        }
        section("Timekeeping", symbol: "clock") {
            Text("The display on the right shows your next stop, the scheduled departure and how far ahead or behind you are. Leaving more than ten seconds early is penalised; arriving more than ten seconds late costs punctuality points.")
        }
        section("Scoring", symbol: "rosette") {
            Text("Every stop scores up to 100 points each for accuracy, punctuality and comfort. Penalties are deducted for passing a signal at danger, speeding, opening doors unsafely, shutting doors on boarding passengers and running through a station.")
        }
    }

    @ViewBuilder private var signals: some View {
        section("Aspects", symbol: "light.beacon.max") {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow {
                    Image(systemName: SignalAspect.green.symbol).foregroundStyle(.green)
                    Text("Clear. Proceed at line speed.")
                }
                GridRow {
                    Image(systemName: SignalAspect.yellow.symbol).foregroundStyle(.yellow)
                    Text("Caution. The next signal is at danger: be ready to stop at it.")
                }
                GridRow {
                    Image(systemName: SignalAspect.red.symbol).foregroundStyle(.red)
                    Text("Stop. A train is in the section ahead. Wait for the signal to clear.")
                }
            }
        }
        section("Where they are", symbol: "arrow.right.to.line") {
            Text("Signals are on the right-hand tunnel wall at eye level: one before each platform, one just beyond it, and others between stations. With Standard or Expert rules, passing a red signal applies the emergency brake.")
        }
        section("Speed limits", symbol: "speedometer") {
            Text("The line speed is 70 km/h. Square boards on the right show lower limits through curves; a board with a diagonal bar ends the restriction once the whole train is clear. The red band on the speedometer starts at the line speed.")
            Text("Exceed a limit by more than 5 km/h and the SURVITESSE lamp flashes; by more than 10 km/h and the brakes are applied for you.")
        }
        section("Vigilance", symbol: "hand.raised.fill") {
            Text("With Expert rules, the vigilance device expects some sign of life. If you have not touched a control for a while the VIGILANCE lamp flashes: press the VIGILANCE button (Space) or move the controller, or the train will stop.")
        }
    }

    @ViewBuilder private var systems: some View {
        section("What you are driving", symbol: "train.side.front.car") {
            Text("The train's systems are modelled on the RATP's MP 89 CC in the five-car formation of Ligne 6. Two driving trailers carry the compressors, static converters and batteries; three motor cars each have a GTO inverter and one asynchronous motor on each bogie, fed at 750 V from the guide bars.")
        }
        section("Where you are driving it", symbol: "point.topleft.down.to.point.bottomright.curvepath") {
            Text("Choose the line in the start panel. Ligne 21 is invented. Lignes 1, 4, 6, 11 and 14 are the rubber-tyred lines of the Paris Métro: their stations are where they really are along the track, and the curves between them are the real ones. The MP 89 CC has worked lignes 1, 4 and 6.")
            Text("Some things are not the real line's. Its gradients are an estimate made from the ground above, every station is drawn straight with a platform on each side, and stretches that are really in the open air, nearly half of ligne 6 among them, run in tunnel.")
        }
        section("Gradients and load", symbol: "mountain.2") {
            Text("The line is seldom level, and the train weighs from 119 tonnes empty to 158 tonnes full. Uphill the same notch gives less acceleration, and a train left to coast soon loses its speed; downhill it gathers speed with the controller at neutral and needs a longer distance to stop. Curves hold it back a little as well.")
            Text("The PROFIL page of the right display draws the line for 1,250 m ahead: the limits, the gradients in thousandths (‰), the curves with their radii, the signals and the platforms. The MARCHE page of the left display shows every force on the train and the distance it needs to stop from its present speed.")
        }
        section("Desk displays", symbol: "rectangle.on.rectangle") {
            Text("The left display is the technical one: doors, the train at a glance, the forces on it, traction, braking, compressed air, supply, running gear and passengers. The right display shows the service, the line ahead, the whole line with its timetable, the energy account, the figures of the service and the journal of events. Turn the pages with the two keys beside each display, or with T and Y (hold Shift to go back).")
        }
        section("Reading the instruments", symbol: "gauge.with.dots.needle.50percent") {
            Text("The ammeter shows the current of the leading motor car: to the right in traction, to the left while its motors brake. The duplex gauge shows the main reservoir pipe (CP) and the brake cylinders of the leading car (CF). In a normal stop the motors do the braking and CF stays near zero until the last few metres, when the discs take over and then hold the train.")
        }
        section("Train Systems window", symbol: "macwindow") {
            Text("View > Train Systems (⌘T) opens every system in detail in its own window: each motor and inverter, the blend of electric and disc braking, the compressors, all thirty doors, the eighty tyres, and the statistics of the service. Click a system in the synopsis to open it.")
        }
    }

    @ViewBuilder private var keys: some View {
        section("Keyboard", symbol: "keyboard") {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 18, verticalSpacing: 7) {
                ForEach(CabControlID.allCases, id: \.self) { id in
                    GridRow {
                        Text(verbatim: id.info.keys)
                            .font(.body.monospaced())
                            .gridColumnAlignment(.trailing)
                        Text(id.info.title)
                    }
                }
                GridRow { Text(verbatim: "N").font(.body.monospaced()); Text("Controller to neutral") }
                GridRow { Text(verbatim: "R").font(.body.monospaced()); Text("Face forward") }
                GridRow { Text(verbatim: "esc").font(.body.monospaced()); Text("Pause or resume") }
            }
        }
        section("Pointer and trackpad", symbol: "cursorarrow.motionlines") {
            Text("Click buttons, click either side of a selector to turn it, and drag or scroll over the controller to move it. Controls glow and show their name when the pointer is over them.")
        }
        section("Game controller", symbol: "gamecontroller") {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 18, verticalSpacing: 7) {
                GridRow { Text("Triggers").gridColumnAlignment(.trailing); Text("Controller forward (right) and back (left)") }
                GridRow { Text("A · X · B"); Text("Open right doors · open left doors · close doors") }
                GridRow { Text("Y"); Text("Horn") }
                GridRow { Text("Shoulders"); Text("Vigilance (left) · depart (right)") }
                GridRow { Text("Right stick"); Text("Look around; click to face forward") }
                GridRow { Text("Menu"); Text("Pause") }
            }
        }
    }
}

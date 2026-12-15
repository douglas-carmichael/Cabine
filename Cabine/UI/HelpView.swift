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
            Text("On CA the train runs the whole service by itself, the way driverless lines do: it opens the doors at the marker, closes them when departure is due and sets off again, waiting at the platform while the train ahead is still too close.")
            Text("While the train drives itself, the controller moves on its own to the notch the automatic driver is asking for. In either mode, taking the controller or braking in an emergency hands control back to you, from the notch the lever was in. Under CA the DÉPART button flashes until you return the controller to 0 and press it to hand the train back.")
        }
        section("Looking around", symbol: "eye") {
            Text("Drag anywhere outside a control to turn your head. Scroll or pinch to zoom in on the instruments. Press R to face forward again.")
            Text("Click one of the three displays, or press 1, 2 or 3, to turn to it and read it closely. Click it again, or press its key again, to look back where you were looking.")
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
            Text("Every stop scores up to 100 points each for accuracy, punctuality and comfort. Penalties are deducted for being braked by the train's equipment at the end of your movement authority, passing a signal at danger, speeding, opening doors unsafely, shutting doors on boarding passengers and running through a station.")
        }
    }

    @ViewBuilder private var signals: some View {
        section("Movement authority", symbol: "antenna.radiowaves.left.and.right") {
            Text("The trains are kept apart by CBTC. Each reports where it is by radio, and the zone controller gives each a movement authority: leave to run as far as a point a margin short of the train ahead, which moves forward as that train does. So you may come up close behind another train, where signals would hold you a whole section back.")
            Text("What you may do is shown in the cab, not at the trackside. The right display and the driving aids give how far your authority reaches and what ends it; the instrument display marks CBTC and that distance, and a blue pointer outside the speed scale comes down as the end nears: the speed above which the train's own equipment will brake it. Brake before that. The SURVITESSE lamp flashes and a warning sounds when you are above the curve you should be braking on; above the last one, with Standard or Expert rules, the emergency brake is applied, and that is charged.")
            Text("A train held at a platform under CBTC has too little authority ahead of it to leave: the train ahead is still close. The right display says RETENUE À QUAI, and the automatic driver waits.")
        }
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
            Text("Signals are on the right-hand tunnel wall at eye level: one before each platform, one just beyond it, and others between stations. They are what the train falls back on: while it runs under CBTC they are dark, each with a lit cross below it, and they light again if it loses its movement authority. Then, with Standard or Expert rules, passing a red signal applies the emergency brake.")
        }
        section("Speed limits", symbol: "speedometer") {
            Text("The line speed is 70 km/h. Square boards on the right show lower limits through curves; a board with a diagonal bar ends the restriction once the whole train is clear. The red band on the speedometer starts at the line speed.")
            Text("Exceed a limit by more than 5 km/h and the SURVITESSE lamp flashes; by more than 10 km/h and, with Standard or Expert rules, the brakes are applied for you.")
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
        section("Where the lines come from", symbol: "doc.text.magnifyingglass") {
            Text("The real lines are built from open data. Their stations, tracks and speed limits are © OpenStreetMap contributors, available under the Open Database License (ODbL 1.0); the track of lignes 4, 11 and 14 is Île-de-France Mobilités' (Tracés du réseau de transport ferré d'Île-de-France), and the ground levels are the IGN's (RGE ALTI), both under the Licence Ouverte 2.0. The start panel gives each line's sources and the date of its data. The game's data files of the real lines are a database derived from OpenStreetMap, and are available under the ODbL 1.0.")
            Text("Cabine is not an RATP product, and the RATP has not approved it: of the RATP's it uses only the names and numbers of its lines and stations. Ligne 21, the posters and the signage are invented.")
        }
        section("Gradients and load", symbol: "mountain.2") {
            Text("The line is seldom level, and the train weighs from 119 tonnes empty to 158 tonnes full. Uphill the same notch gives less acceleration, and a train left to coast soon loses its speed; downhill it gathers speed with the controller at neutral and needs a longer distance to stop. Curves hold it back a little as well.")
            Text("The PROFIL page of the right display draws the line for 1,250 m ahead: the limits, the gradients in thousandths (‰), the curves with their radii, the signals and the platforms. The MARCHE page of the left display shows every force on the train and the distance it needs to stop from its present speed.")
        }
        section("Desk displays", symbol: "rectangle.on.rectangle") {
            Text("The left display is the technical one: doors, the train at a glance, the forces on it, traction, braking, compressed air, supply, running gear and passengers. The right display shows the service, the line ahead, the whole line with its timetable, the energy account, the figures of the service, the journal of events, the radio link to the control centre and its diagnostics. Turn the pages with the two keys beside each display, or with T and Y (hold Shift to go back).")
            Text("The RÉSEAU page shows the train's link to the line's control centre, the PCC: its two radios and the access point each is on, the addresses at either end, and what is being exchanged, such as where the train is, its state and how far it is allowed to run. The DIAG page beside it gives the detail: whether the train has been authenticated and admitted to the network, the state of its router and of its encrypted tunnel, each piece of equipment it reaches at the wayside, and how many messages have got through or been dropped. Each step of signing in is entered in the journal, and while the train signs in the RÉSEAU page lists them, each with what it settled. The control centre is simulated, unless the game is in PCC mode (below). One thing on these pages decides how the train runs: the movement authority, which reaches the train over this link (see Signals).")
        }
        section("Radio and the control centre", symbol: "antenna.radiowaves.left.and.right") {
            Text("The control centre (PCC) and the driver talk by radio. Press APPEL on the desk (G) to call it, or to take its call when the button flashes: it calls when the train has been braked in emergency or has lost its signalling link. What is said appears on the MSG page of the right display and, in your language, at the top of the view.")
            Text("The Radio menu sends coded reports with one command: a link test, ready to depart, stopped at a signal, a passenger taken ill, a technical fault, the end of an incident, or a request to be called. The centre answers in writing. An instruction it wants acknowledged makes the ACQUIT button flash: press it (A). URGENCE (U) is the emergency call, answered at once.")
            Text("Now and then something goes wrong with the signalling's own radio link; how often is set in Settings ▸ General. Most faults only raise an alert across the foot of the right display. If the train loses its movement authority it brakes to a stand, whoever is driving. With Relaxed rules nothing brakes it for you: you are only told, and the automatic driver, if it has the train, stops it itself. Either way, carry on by hand (CM) on the lineside signals, which light again, and hand the train back to the automatic driver with DÉPART when the link has returned.")
            Text("In PCC mode (Settings ▸ General) the control centre is a real one on your network: cabinePCC. It chooses the line and hands it to the game, runs the other trains of that line, the automatic ones and those of any other Cabine connected to it, and gives your train its movement authority. Its operator can hold your train, brake it, write to you and call you. The RÉSEAU page then shows the connection to it and what is wrong with it, if anything is. If it stops answering, your train loses its movement authority, as it does when the radio fails.")
        }
        section("Putting the train into service", symbol: "power") {
            Text("Choose “Put the train into service myself” on the start panel to begin with the train stabled at the platform. Turn the service switch to 1 (M) and wait for the displays; close the line breakers with DISJONCTEURS (J); see that DÉLESTAGE is on 0; wait for the compressors to fill the main pipe to 7 bar; test the brakes by pulling the controller back to F5, holding it there until CF reads 2.5 bar, and returning it to 0; press VIGILANCE; call the control centre (G); then set the reverser to AV and open the right-hand doors. Each step is told as you come to it, and the left display keeps the list. Until the last one the doors stay shut and the train will not move. It stands on its parking brake meanwhile (STATIONNEMENT on the middle display), so the brake cylinders (CF) read nothing except while you test the brake.")
            Text("The DÉLESTAGE switch (X) sheds the low-voltage load when the batteries have to last, as they would if the train were long without its line voltage. On 1 the saloons keep only their emergency lighting, their ventilation and the cab's air conditioning stop, and the batteries give a little over half of what they otherwise would. It shows in the cab for as long as it is on 1: the DÉLESTAGE lamp is lit, the cab's own lamp and desk lighting are down to their emergency level, and the displays say DÉLESTAGE. It belongs on 0 in ordinary service, which is what the check-list has you see to.")
        }
        section("Reading the instruments", symbol: "gauge.with.dots.needle.50percent") {
            Text("The display in the middle of the desk gives the speed, with the limit marked on its scale, and four figures: the main reservoir pipe (CP), the brake cylinders of the leading car (CF), the traction current of the leading motor car (I) and the line voltage (U). Settings ▸ General puts three dials in its place.")
            Text("The current is positive in traction and negative while the motors brake. In a normal stop the motors do the braking and CF stays near zero until the last few metres, when the discs take over and then hold the train.")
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

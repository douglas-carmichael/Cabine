# The link to the control centre

A rame is in touch with its line's control centre, the PCC (*poste de commande centralisé*), by two radios.
The radio of its signalling system tells the wayside where the train is and brings back how far it may run; a
voice radio lets the driver and the centre talk. `PCCLink` ([`Sim/PCCLink.swift`](../Cabine/Sim/PCCLink.swift))
models both, and the wayside with them: `PCCLink.step` plays the train's end and the centre's from what the
session tells it, and nothing is sent over any real network. This page covers what is taken from published
fact and what is the game's own, the radios and the network the train signs in to, what is exchanged and how
it is counted, the movement authority and what losing it does, the faults, the radio between driver and
centre, where all of it is shown, the self-test, and how to change it.

What the train takes from the link is its movement authority (`authority`): the last that the zone
controller sent and that got through, for as long as it is being renewed. The train runs on that, in moving
block, and is braked to a stand if it loses it ([below](#the-movement-authority);
[operations.md](operations.md#signalling)). A train being put into service also passes its radio check when
the centre answers ([operations.md](operations.md#putting-a-train-into-service)). Everything else is shown,
not obeyed: the limits and the timetable the train runs to are the session's own, and so are the orders the
supervision is shown sending.

## What is published, and what is the game's own

The signalling radio follows ETSI TR 103 580 V1.1.1 (2019), a technical report on urban rail in the 5.9 GHz
band, which describes the radio of the CBTC systems "installed on the RATP lines". Taken from it:

- the train talks to the wayside by radio in the 5.9 GHz band, on one of six 5 MHz channels from 5 907.5 to
  5 932.5 MHz, with a radio at the front of the train and one at the rear;
- access points along the track are grouped in cells of about two inter-stations; all those of a cell
  transmit together, 50 ms in every 118 ms, and each train answers in a 6.5 ms slot of its own, which it is
  given when it signs in to the cell;
- a receiver hears down to −105 dBm, and a line is planned so that it never gets less than −77 dBm;
- at the wayside the train's partners are a zone controller, which gives it its movement authority, and the
  supervision at the PCC; a train passing from one zone to the next talks to both;
- what a train exchanges, how often and in how many bytes, from the report's Annex B, which is written for
  the other radio in use in Europe and is the nearest thing published: a location report every 200 ms, a
  functional status every 300 ms, the movement authority every 600 ms, line information every 400 ms and a
  health request every 500 ms, all as UDP packets over IP.

Everything else about that radio is an estimate or an invention, and none of it is the RATP's: where the
access points stand and where cells and zones change, the addresses, the latency and the losses, and the
wording of the messages. Ligne 6 is the line the MP 89 CC works: Alstom's announcement of 23 April 2018
says that 47 MP 89 trains and 28 stations of ligne 6 are to be equipped with its CBTC, to the RATP's OCTYS
standard, radio included. The other lines are given the same link here
([lines.md](lines.md#what-is-real-and-what-is-not)).

How the RATP's network lets a train on, and how it protects what is said, is not published. The steps the
link goes through are those that the standards for networks of this kind describe, in an order and with
timings that are the game's own:

- IEEE 802.1X, port-based network access control: before its equipment is let on the network the train
  proves who it is to an authentication server, here with a certificate, and is then admitted and put in the
  network kept for signalling (admission control, or NAC);
- an encrypted tunnel between the train's router and a gateway at the wayside, whose keys are renewed from
  time to time;
- EN 50159, on safety-related messages sent over a network that others can reach: each message carries a
  sequence number, a time stamp and a safety code, and one that comes late, out of turn or damaged is
  rejected; the session with a zone controller opens with each end identifying the other.

The servers the train is shown reaching (authentication, time, maintenance) are plausible company for a zone
controller and a supervision, no more.

What follows from a fault is what a published account of such systems says follows. A train runs on a
movement authority that the zone controller renews several times a second, and one that is not renewed
within a set time is no authority at all, so the train's own equipment brakes it to a stand. The account is
*Performance Evaluation of Train Moving-Block Control*, by G. Neglia, S. Alouf and others (INRIA research
report 8917, May 2016; also QEST 2016), whose abstract says: "On-board automatic protection mechanisms stop
the train if no message is received during a given time window." How long the RATP's systems wait is not
published: the three seconds here are the game's. The game keeps its lineside signals for this: they are
lit again for a train that has lost its authority, and its driver carries on by hand, on them
([operations.md](operations.md#real-world-basis) says where that way of keeping the signals is taken from).

Voice goes another way than the signalling, by the RATP's own TETRA network. That is not from the report:
it is from the network's supplier, which describes it as used for group calls, status and short data
messages (SDS) and emergency calls. That is what is played: a voice call either way, an emergency call,
coded reports that the driver sends with one press, as a status message is sent, and written instructions
from the centre that the driver acknowledges. There is no dialogue by data link of the kind aircraft have
(CPDLC). The words exchanged, the codes and what the centre answers are the game's own: the RATP's are not
published.

| In the code | Value | Published, or the game's own |
| --- | --- | --- |
| `PCCLink.channels` | 5 907.5, 5 912.5, 5 917.5, 5 922.5, 5 927.5 and 5 932.5 MHz | Published |
| `PCCLink.cycle` | 0.118 s, the cycle of a cell | Published |
| `PCCLink.sensitivity`, `PCCLink.plannedLevel` | −105 dBm, −77 dBm | Published |
| `FlowKind.period`, `FlowKind.size` | The five periodic flows of [What is exchanged](#what-is-exchanged) | Published, for the other radio |
| A cell | Two inter-stations | Published as "about two"; that it changes half-way between two stations is the game's |
| `PCCLink.slots` | 8 trains to a cell | The game's own |
| `PCCLink.spacing`, `PCCLink.firstAccessPoint` | An access point every 270 m, the first 60 m from the start of the line | The game's own |
| A zone | Five inter-stations | The game's own |
| `Step.duration` | 0.5 to 1.2 s a step, 6.2 s for the eight | The game's own |
| `PCCLink.signallingNetwork` | 110 | The game's own |
| `PCCLink.reauthenticationPeriod`, `PCCLink.keyPeriod` | 600 s, 900 s | The game's own |
| `PCCLink.authorityTimeout` | 3 s | The game's own |
| `Fault.duration`, `Fault.weight`, `Incidents.interval` | See [Faults](#faults) | The game's own |
| The addresses | A private plan, `10.<line>.…` | The game's own |
| The level received, the latency and the loss | See [The radios](#the-radios) and [Latency, loss and the count of messages](#latency-loss-and-the-count-of-messages) | Estimates |
| The regulation order, 120 bytes | Sent when it changes | The game's own |
| `PCCLink.logLength`, `PCCLink.messageLength` | The link keeps its last 12 log lines and its last 40 messages | The game's own |

## The radios

`step` looks at the two radios every 0.2 s. The front radio is on the first access point ahead of the nose
and the rear radio on the last one behind the tail (`accessPoint(from:ahead:)`); access points are numbered
from 1 at the start of the line. What a radio receives from its access point, in dBm, is
`level(distance:bend:at:)`:

```
30 + 10 − (47.9 + 20 log₁₀ distance) − min(28, 40 × bend) + fading
```

30 dBm sent, 10 dB gained in the train's antenna less its feeder, the loss of free space at 5.9 GHz over the
distance in metres (3 m at least), 40 dB for every radian the tunnel turns through on the way, up to 28 dB,
and the slow fading of a tunnel, two sines of the train's position worth 4.3 dB at most. The session works
the bend out from the alignment's heading at the radio and at the access point. A radio is `attached` while
it receives more than −105 dBm, and `Radio.bars` gives it five bars from −62 dBm, four from −70, three from
−77, two from −86 and one below that.

The better of the two levels decides the link's `State`:

| `State` | When |
| --- | --- |
| `searching` | No cell has been heard, or the cell was lost before the train was on the network |
| `signingIn` | A radio hears a cell: the steps of [Signing in](#signing-in) are in hand |
| `established` | Signed in, and the better radio receives −88 dBm or more |
| `degraded` | Signed in, but the better radio receives less than −88 dBm, or there is interference: messages are being lost |
| `lost` | Signed in, and neither radio hears anything. The train does not sign in again: the link is `established` or `degraded` as soon as a radio hears |

`isUp` is true in `established` and `degraded`: messages pass.

## Cells, zones and slots

A cell covers two inter-stations and a zone five; both change half-way between two stations (`cellEdges`,
`zoneEdges`, worked out in `init` from the stopping points the session hands over). Ligne 21, with eleven
stations, has six cells and three zones. A cell's channel is `channels[cell % 6]`, so the next cell is on
the next channel, and the train answers in slot `1 + (cell × 3 + rame) % 8` of the cell's cycle. Passing into
another cell goes in the link's own log; passing into another zone goes in the train's journal as well.

## Signing in

A train is not on the network because it hears it. `signIn` takes it through eight steps (`PCCLink.Step`),
each of which must be done before the next begins:

| `Step` | Takes | What happens | On the pages |
| --- | ---: | --- | --- |
| `radio` | 0.5 s | A cell is heard: the radio falls in with its cycle and is given a slot | SYNCHRONISATION RADIO |
| `authentication` | 1.2 s | The train proves who it is to the authentication server, with a certificate (IEEE 802.1X) | AUTHENTIFICATION |
| `admission` | 0.7 s | Its equipment is admitted to the network and put in the part kept for signalling, network 110 | ADMISSION RÉSEAU |
| `routing` | 0.5 s | The train's router takes its address and its routes, by whichever radios hear | ROUTAGE |
| `tunnel` | 0.9 s | An encrypted tunnel is opened to the gateway at the wayside | TUNNEL CHIFFRÉ |
| `zone` | 0.8 s | The zone controller and the train identify each other and open a session | SESSION CZ |
| `supervision` | 0.7 s | The supervision at the PCC registers the train and sends its mission | INSCRIPTION AU PCC |
| `discovery` | 0.9 s | The supervision sends the picture of the traffic: the other trains on the line | IMAGE DU TRAFIC |

That is 6.2 s from the first cell heard to `established`. Meanwhile `step` names the step in hand and
`stepsDone` counts those behind it; the cell heard and each step done raise an `Event`, which the session
enters in the train's journal. `Access` records what has been granted: `authenticated`, `admitted`,
`routed`, `tunnelled`. If the cell is lost before the last step, the link goes back to `searching` with
nothing granted.

Once the train is on the network, `keepAccess` keeps it there:

- the router sends by whichever radio hears better, and changes when the other is more than 6 dB stronger
  (`Access.byFront`; `Access.changes` counts the changes);
- the train proves who it is again every 600 s, and the tunnel's keys are renewed every 900 s
  (`Access.reauthentication` and `Access.keys` count down to each); both go in the journal;
- the picture of the traffic is brought up to date once a second.

That picture is `others`: a `Neighbour` for each of the other trains of the service, with the number of its
set, how far it is from this train's nose along this train's own way, and whether it is on the same track;
the nearest first. `ahead` is the nearest one ahead on the train's own track. The session supplies them in
`Session.updateLink`, and gives each a set of the fleet other than the driver's own
(`PCCLink.number(ofTrain:oncoming:own:)`).

## What is exchanged

Six flows (`FlowKind`), each with a `Flow` that counts its messages (`frames`) and bytes and keeps what the
last one said (`content`), in the words of the RÉSEAU page:

| `FlowKind` | Way | Every | Bytes | What it says |
| --- | --- | ---: | ---: | --- |
| `location` | Train to wayside | 200 ms | 200 | The chainage of the nose, the speed, and that the train is whole: `PK 2 176 m · 27,5 km/h · RAME INTÈGRE` |
| `status` | Train to wayside | 300 ms | 500 | Who drives (CM, PA or CA), the doors, the passengers aboard, and FU during an emergency brake application |
| `authority` | Wayside to train | 600 ms | 200 | The movement authority itself: how far off it ends and what ends it (`FIN À 215 m · RAME 03`), or `VOIE LIBRE AU-DELÀ DE 1 500 m` |
| `lineData` | Wayside to train | 400 ms | 500 | The limit the train is under, and the next lower one with its distance |
| `health` | Wayside to train | 500 ms | 50 | A request for the train's state, with the time the answer took |
| `regulation` | Wayside to train | When it changes | 120 | The supervision's order of the moment (below) |

`exchange` sends each periodic flow when it is due and counts every message due in a step, even when the
step is longer than the period. The supervision's order is when to leave a platform (`DÉPART À 08:47:49`),
that the train is held there to space the trains (`RETENUE À QUAI · ESPACEMENT`), or how to run to the next
station: `MARCHE NORMALE`, `MARCHE TENDUE` with the delay when the train is more than 20 s late,
`MARCHE DÉTENDUE` with the advance when it is more than 30 s early. It is sent once, when it changes
(`regulate`). None of it is obeyed: the session works out the departure, the hold and the delay itself, and
tells the link. Of the six flows the train acts on one, the movement authority.

`happenings` adds a line to the link's log when the train reports its arrival at a station or its departure,
when an order changes, and when the emergency brake goes on or comes off. The log (`log`, of `Entry`) keeps
the last 12 lines, each with the time, which way it went and a weight (routine, notable or alarm) that the
pages colour it by.

## Latency, loss and the count of messages

`latency` is the time from a message to its answer, in milliseconds, eased towards:

- 59, half a cycle, which a message waits on average for the train's slot, and 9 more;
- 1.8 for every dB the better radio is below the planned −77 dBm;
- 118, a whole cycle, for a moment after a change of access point (0.4 s), of cell (0.6 s) or of zone
  (0.8 s);
- 45 during interference;
- up to 14 at random.

`loss` is the share of messages lost on the air, eased towards 0.08 %, plus 0.06 % for the square of the dB
below the planned level, plus 1 % during one of those changes and 11 % during interference, and never more
than 30 %.

`count(_:uplink:unanswered:)` decides what becomes of every message, and `Counters` keeps the account since
the train signed in:

| `Counters` | Counts |
| --- | --- |
| `sent` | Every message the train sends |
| `acknowledged` | Those of them the wayside acknowledged: all but the ones lost on the air, and those sent to a zone controller that is changing over |
| `received` | Messages from the wayside that arrived sound |
| `missed` | Messages from the wayside lost on the air: the gaps in the sequence numbers |
| `rejected` | Messages that arrived but came late or damaged: up to 2 % of them while the radio hears less than the planned level, and 3 % more during interference |
| `cellChanges`, `zoneTransfers` | Changes of cell and of zone |
| `dropped` | `sent − acknowledged + missed + rejected` |
| `success` | The share of all of them that got through, `acknowledged + received` over the lot |

`uplinkRate` and `downlinkRate` are the bits that passed each way over the last three seconds, less the
share lost, as a rate: the pages show about 21.5 kbit/s from the train and 13.7 kbit/s to it, close to the
21.3 and 13.5 that the sizes and periods of the five periodic flows add up to. Three seconds hold a whole
number of nearly every flow's messages, so the figure does not waver with where the window falls.

## Wayside equipment and addresses

The addresses are a private plan of the game's own. A train's router is `10.<line>.<set>.1`: rame 21 on
Ligne 21 is 10.21.21.1. `address(of:)` gives the address of each piece of wayside equipment
(`PCCLink.Equipment`) and `answer(of:)` whether it answers, and in how many milliseconds:

| `Equipment` | Address | Reached | Answers in |
| --- | --- | --- | --- |
| `gateway`, the head of the tunnel | `10.<line>.240.1` | While the tunnel is open | 0.55 × the latency |
| `authentication` | `10.<line>.240.10` | Once the train is authenticated | The latency + 9 ms |
| `zoneController` | `10.<line>.200.<zone>` | Once its session is open | The latency |
| `supervision`, at the PCC | `10.<line>.250.10` | Once the train is registered | The latency + 6 ms |
| `time` | `10.<line>.250.20` | While the link is up | The latency + 4 ms |
| `maintenance` | `10.<line>.250.30` | While the link is up | The latency + 11 ms |

Nothing answers while the link is `searching` or `lost`, and a fault takes away what it cuts off
([Faults](#faults)). The line's control centre is named `PCC LIGNE <n>` (`pccName`).

## The movement authority

The trains are kept apart by CBTC in moving block, and the movement authority is what a train runs on:
leave to run as far as a point, which the zone controller names from where the train ahead is
([operations.md](operations.md#signalling) has the authority itself, the braking curves the train draws to
the end of it, and the lineside signals it falls back on). The link's part is to bring it to the train.

- `Session.updateLink` hands the link the authority the zone controller has for the train at that moment
  (`Input.authority`, a `MovementAuthority` from `Session.zoneAuthority`).
- An `authority` message that gets through brings it: `received` is the last authority to reach the train,
  and `authorityAge` the time since. What the train holds is therefore as old as the last message, 0.6 s at
  most while none is lost.
- The train holds an authority only while it is being renewed:

```swift
var hasAuthority: Bool { isUp && received != nil && authorityAge <= PCCLink.authorityTimeout }    // 3 s
var authority: MovementAuthority? { hasAuthority ? received : nil }
```

So the authority goes at once when the link is lost, and after 3 s when the link is up but nothing comes
from the zone controller. `watchAuthority` enters each loss (`Event.authorityExpired`) and each return
(`authorityRenewed`) in the journal. The session acts on it in three places:

- **Running.** While a train in service holds one it is under CBTC (`Session.underControl`): it runs on its
  authority, the signals ahead of it are cancelled, and its own equipment holds it to a braking curve that
  ends short of the end of the authority.
- **Taking the train.** `automaticDrivingObstacle` refuses the automatic driver until the train has signed
  in ("Automatic driving will be available once the train has signed in to the network") and while it has
  no authority. At the start of a service under CA the automatic driver therefore takes the train once it
  is on the network, a few seconds in.
- **Losing it.** In `updateSupervision`, a train that was under CBTC and has lost its authority, above
  0.5 m/s, is braked in emergency, whoever is driving (`EmergencyCause.communication`, "No movement authority
  from the zone controller: emergency brake"). The automatic driver lets go, as at any emergency brake
  application. It is charged to nobody: there is no penalty, and the next stop keeps its comfort points as
  long as nothing else, the driver included, has applied the emergency brake as well (`byLinkAlone` in
  `Session.step`). The brake releases itself 2.5 s after the train has come to rest. Under Relaxed rules
  the equipment brakes nothing, and a driver is only told; a train that the automatic driver has is
  stopped by the automatic driver itself, with the full service brake, and let go of once it is at a stand
  (`haltingForAuthority`, in `updateAutomaticDriving`): it is never left moving with nobody driving it.

The signals ahead are then lit for the train. The driver carries on in CM on them, and hands the train back
with DÉPART once the authority has returned ([operations.md](operations.md#losing-the-authority)).

## Faults

`Fault` lists what can go wrong. One thing goes wrong at a time, for a while; `happen` draws which by
`weight` and for how long within `duration`, `begin(_:for:clock:)` starts it and `clear` ends it, and each
goes in the journal.

| `Fault` | Weight | Lasts | What it does |
| --- | ---: | --- | --- |
| `accessPoint` | 30 | 12–22 s | The access point ahead is out of service: the front radio hears nothing, and the rear radio carries the link alone |
| `interference` | 22 | 8–18 s | Something else is transmitting in the band: the link is `degraded`, answers take 45 ms longer, 11 % more messages are lost and 3 % more arrive damaged |
| `supervision` | 18 | 15–40 s | The supervision at the PCC does not answer, nor the time and maintenance servers: no order comes. The movement authority is the zone controller's, and the train keeps it |
| `zoneController` | 12 | 2–7 s | The zone controller hands over to its standby: nothing comes from it and nothing sent is acknowledged until the standby has the train |
| `cell` | 10 | 6–16 s | The whole cell falls silent: neither radio hears anything, and the link is `lost` |
| `tunnel` | 8 | 0.8–1.1 s | The tunnel's keys could not be renewed: it is torn down and opened again, and nothing passes meanwhile |

A silent cell costs the movement authority at once, and a zone controller that is slow to hand over costs
it once 3 s have passed without one. The other four do not. The tunnel is open again before the authority
can run out: two authority messages are missed at most, where it takes five to reach the 3 s allowed. A
train that loses its authority on the move is braked to a stand and falls back on the lineside signals
([above](#the-movement-authority)).

How often something goes wrong is `incidents` (`PCCLink.Incidents`): `none`, `occasional` (150 to 450 s
from the end of one fault to the start of the next) or `frequent` (40 to 110 s). Nothing goes wrong before
the train is on the network. The player chooses in Settings ▸ General ▸ Network incidents
(`SettingsKey.networkIncidents`, Occasional unless changed); `AppModel.applySettings` hands it to
`Game.incidents`, and `Game.startRun` to `Session.init(… incidents:)`, so a change applies from the next
service. The headless tools run with none, and a capture can ask for one fault with `--fault`
([developer-tools.md](developer-tools.md#offscreen-capture)), which goes through `Session.debugFault`.

`alert` is what the cab must be told at once, with whether it is an alarm or a caution:

| `alert` | | When |
| --- | --- | --- |
| `LIAISON RADIO PERDUE · CONDUITE SUR SIGNAUX` | Alarm | The link is `lost` |
| `AUCUNE CELLULE ENTENDUE · RAME HORS RÉSEAU` | Alarm | Still `searching` after 6 s |
| `AUTORISATION DE MOUVEMENT EXPIRÉE · CONDUITE SUR SIGNAUX` | Alarm | Signed in, with no movement authority |
| `BORNE HORS SERVICE · LIAISON SUR UNE SEULE RADIO` | Caution | `accessPoint` |
| `BROUILLAGE · MESSAGES PERDUS` | Caution | `interference` |
| `CONTRÔLEUR DE ZONE : BASCULE SUR LE SECOURS` | Caution | `zoneController`, while the authority lasts |
| `SUPERVISION PCC INJOIGNABLE · RÉGULATION INDISPONIBLE` | Caution | `supervision` |
| `TUNNEL CHIFFRÉ : CLÉS NON RENOUVELÉES · RÉOUVERTURE` | Caution | `tunnel` |

`Session.announce` also tells the driver of each fault, of its end, and of the loss and return of the link
and of the authority, in the reader's language at the top of the view, with the warning beep.

## The radio between driver and centre

The voice radio is the TETRA side. `converse` runs it at every step whether the signalling link is up or
not: it is not the signalling's radio, and works without it. Both radios are off only in a stabled train
whose computers are not yet up (`asleep`, [operations.md](operations.md#putting-a-train-into-service)). The
voice radio listens on the group `CONDUITE L<n>` (`voiceGroup`).

**Voice** (`Voice`: `standby`, `calling`, `ringing`, `talking`).

- The driver calls with the call key (`Input.call`): the radio is `calling` for 2.8 s, then the centre
  answers and the two are `talking`. What is said is a short script (`talk`): the driver names the train,
  the centre says it is listening, the driver gives an account and the centre answers it, and the driver
  closes. Each line takes 1.1 s and 0.05 s a character to say.
- The account (`account`) is the most pressing thing the driver has to tell, in this order: an emergency
  brake application, with the chainage and its cause; no movement authority; standing between stations
  with the way shut ahead, at the end of the authority or at a closed signal; held at a platform; and with
  nothing to report, a radio check, which the centre answers `JE VOUS REÇOIS CINQ SUR CINQ.`
- The centre calls (`ring`) when the train has been braked in emergency for a reason it cannot know, to ask
  what has happened; when the train has been without a movement authority for 5 s, to tell the driver to
  carry on by hand on the signals; and when the driver has asked for a call. The radio is `ringing` until
  the driver takes the call with the same key. A call not taken within 20 s lapses, and the centre leaves
  word in writing: `APPEL SANS RÉPONSE · RAPPELEZ LE PCC`.
- The emergency call key (`Input.emergencyCall`) is answered at once, without the wait, and also takes a
  call that is ringing.

**Coded reports** (`Report`). The driver sends one with a single command, as data, and the centre answers
in writing 2 to 4.5 s later:

| `Report` | Sent as | The centre's answer (`Word`) |
| --- | --- | --- |
| `radioCheck` | ESSAI DE LIAISON | `dataGood`: the test is received and the link is good |
| `readyToDepart` | PRÊT AU DÉPART | At a platform, `departAt` with the scheduled time, or `heldForSpacing` if the train is kept there for the one ahead; elsewhere `received` |
| `stoppedAtSignal` | ARRÊT AU SIGNAL | `trackOccupiedWait` if the train does stand with the way shut ahead of it; otherwise `received` |
| `passengerIll` | MALAISE VOYAGEUR | `helpSent`: help is asked for at the station the train is at or runs to |
| `technicalFault` | AVARIE MATÉRIEL | `withdrawAtTerminus`: carry on, the train will be withdrawn at the terminus |
| `incidentOver` | FIN D'INCIDENT | `incidentClosed` |
| `requestCall` | DEMANDE D'APPEL PHONIE | The centre rings, 2.5 to 5 s later |

**Written messages.** `Word` is everything the centre says, by voice or in writing, with its French text.
Besides its answers the centre writes of its own accord when the train is held at a platform
(`heldForSpacing`) and when the movement authority is back after it has told the driver of its loss
(`linkBackNormalRunning`). Four of its messages are instructions that the driver must acknowledge
(`Word.needsAcknowledgement`): `linkBackNormalRunning`, `helpSent`, `withdrawAtTerminus` and `callBack`. The
acknowledge key (`Input.acknowledge`) acknowledges the oldest one waiting, and `unacknowledged` counts those
that wait. Being held at a platform is told, not acknowledged.

`messages` keeps the last 40 things said (`Message`: the time, who said it, whether spoken or written, the
words, and for an instruction whether it has been acknowledged). None of it changes how the train runs. The
help the centre sends and the withdrawal it announces are words only.

`Session.updateLink` supplies what the driver does with the radio (`DriverInput.radioCall`,
`radioAcknowledge`, `radioEmergency` and `report`) and what there would be to tell: `stoppedAt`, where the
train stands between stations with the way shut ahead of it (under CBTC with less than 45 m of authority
left, on the signals within 40 m of a closed one, which is named); `braked`, what has braked it in
emergency, in the cab's words; and `brakedByLink`, true when that was the loss of the movement authority
alone, which the centre knows of and does not ask about. The session shows the driver what the centre says,
spoken or written, in the reader's language (`Session.hear`, `PCCLink.Word.gist`).

## Where it is shown

**The service display** has three pages for it ([train-systems.md](train-systems.md#the-two-displays)).

RÉSEAU (`ServicePage.network`) is the link at a glance: the two radios, each with a lamp, the access point
it is on, its level and bars, the cell and its channel; the voice radio and its group; the addresses of the
train, of the zone controller that has it and of the PCC, each with a lamp for its session; the slot, the
latency and the loss; the six flows with their period, their count and their last message; and the last two
lines of the log. Its status names the step in hand while the train signs in.

![Service display, RÉSEAU page](images/display-reseau.png)

DIAG (`ServicePage.diagnostics`) is the detail: under ACCÈS ET SÉCURITÉ what the network has granted, with
the time each grant has left to run, the check on every message and the picture of the traffic; under
ÉQUIPEMENTS AU SOL each piece of wayside equipment with its address and how soon it answers; the account of
the messages since the train signed in, with the changes of cell, of zone and of radio; the other trains
known, with the nearest ahead and the nearest on the other track; and the last line of the log.

![Service display, DIAG page](images/display-diag.png)

MSG (`ServicePage.messages`) is what the driver and the centre have said, the newest first, eleven lines of
it: the time, who spoke (▲ the driver, ▼ the centre), PHONIE for speech and ÉCRIT for writing, the words,
and À ACQUITTER or ACQUITTÉ against an instruction. Its status is the state of the voice radio, or how many
instructions wait.

![Service display, MSG page](images/display-msg.png)

Whatever page is showing, `alertBand` draws the link's `alert` across its foot, in red for an alarm and in
amber for a caution. What the cab shows of the movement authority itself, on the instrument display, the
SERVICE and PROFIL pages and the HUD, is in [operations.md](operations.md#what-the-desk-shows).

**The journal.** `Session.updateLink` takes the link's events (`takeEvents`) and records each as
`TrainSystems.EventKind.link`, except what is said by voice. The JOURNAL page prints them in French
(`PCCLink.Event.line` in [`Cab/CabPages.swift`](../Cabine/Cab/CabPages.swift): `RÉSEAU : …` for the network,
`PHONIE : APPEL DU PCC` for a call, `PCC : …` for a written message), in red for the loss of the link or of
the authority, a silent cell and a zone controller changing over (`isAlarm`), in amber for the other faults
(`isCaution`). The Train Systems window's Journal pane has the same events in the reader's language
(`PCCLink.Event.title` in [`UI/SystemsView.swift`](../Cabine/UI/SystemsView.swift)).

**The desk.** Three push buttons on a RADIO PCC plate, before the driver: APPEL, ACQUIT and URGENCE
(`CabControlID.radioCall`, `.radioAcknowledge`, `.radioEmergency`; keys `G`, `A` and `U`). APPEL flashes
while the centre rings and stays lit through a call; ACQUIT flashes while an instruction waits
(`Game.syncCabFromSession`). The Radio menu has the three keys and the seven reports
([architecture.md](architecture.md#menus)).

**The Train Systems window** has a Network pane (`SystemsSection.network`, `NetworkPane`), fed from
`SystemsModel.link`: the state of the link, the radios, access and security, the wayside equipment, the
messages since signing in and what is exchanged. The Synopsis has a card for it.

![Train Systems window, Network pane](images/systems-network.png)

## Where it runs

The link belongs to the session (`Session.link`), which makes it from the stopping points, the line's
number, the number of the set and the seed, so that a service plays the same way each time it is run from
the same seed. `Session.updateLink` runs at the end of every step, after the stop at the station is dealt
with, and fills `PCCLink.Input` from what is true at that moment: the position of the nose and of the tail,
the speed and the chainage; how far the tunnel turns between each radio and its access point; who drives;
the doors, the passengers and the emergency brake; the limit and the next lower one within 1 250 m; the
movement authority; the station, the scheduled departure, the delay and whether the train is kept at its
platform; the other trains; and the radio. `Game.syncCabFromSession` copies the link to the cab for the
pages (`Cab.link`), and `Game.update` to `SystemsModel.link` four times a second for the window.

Two hooks are for the tools. `Session.debugFault(_:for:)` makes something go wrong for a given time. A tool
that has just put the train somewhere else calls `Session.debugRenewAuthority()`, which gives the train the
zone controller's authority for that place at once (`PCCLink.debugReceive(_:)`), where the next message
would bring it within 0.6 s.

## Self-test

The self-test holds the link to its rules in five places ([developer-tools.md](developer-tools.md#self-test)):

- every automatic service checks that the train signs in, step by step and in order, stays on the network
  from end to end, exchanges every flow at its rate, accounts for every message and reaches every piece of
  wayside equipment;
- `cbtcCheck` checks what the train does with the movement authority the link brings it;
- `incidentsCheck` checks what the faults do to a train under the automatic driver and to one driven by
  hand, that under Relaxed rules the automatic driver itself stops a train that has lost its authority, and
  that the reopening of the tunnel never costs the movement authority, whenever in the authority's period
  it falls;
- `radioCheck` checks the calls both ways, the reports and their answers, the acknowledgements, and that
  the radio works when the signalling link is lost;
- `deskCheck` checks the APPEL and ACQUIT buttons and their lamps.

## Changing it

- **A figure of the model.** The constants are `static let`s at the head of the wayside section of
  `PCCLink`; the periods and sizes are in `FlowKind`, the steps' durations in `Step.duration`, the faults'
  in `Fault`. Moving the access points (`spacing`, `firstAccessPoint`) or the edges of cells and zones
  (`edges(every:)` in `init`) changes what the self-test counts along the line, which it expects from the
  same figures.
- **A flow.** Add a case to `FlowKind` with its period and size, say what it carries in `exchange`, name it
  on the RÉSEAU page (`names` in `CabPages.network`) and in the Network pane (`FlowKind.title`).
- **A step of signing in.** Add a case to `Step` with its duration and what it grants in `signIn`, an
  `Event` for the journal, and its words in `Step.legend`, `Event.legend` and `Event.title`; the switches
  are exhaustive, so the compiler points at each. The self-test allows 9 s for signing in.
- **A fault.** Add a case to `Fault` with its duration and weight; give it its effect where the others have
  theirs (`step`, `exchange`, `count`, `answer(of:)`), its words in `begin`, `clear` and `alert`, its lines
  in `Event.legend` and `Event.title`, and what the driver is told in `Session.announce`. `--fault` takes
  the name of the case.
- **A report or an answer.** Add a case to `Report` with its text and its answer in `converse`, and an item
  to the Radio menu in [`App/Commands.swift`](../Cabine/App/Commands.swift). A new `Word` needs its French
  text, its `gist` in [`Sim/Session.swift`](../Cabine/Sim/Session.swift) and, if the driver must acknowledge
  it, a place in `needsAcknowledgement`.
- **Wording.** What the pages and the journal print is French and is not translated: it is in `PCCLink`
  (the log, the flows, the centre's words) and in `CabPages`. What the driver is told at the top of the view
  and what the Train Systems window shows is in `Session` and `SystemsView`, and goes in
  `Localizable.xcstrings` ([architecture.md](architecture.md#localisation)).

## File map

| File | What it holds |
| --- | --- |
| [`Sim/PCCLink.swift`](../Cabine/Sim/PCCLink.swift) | `PCCLink`: the radios, signing in, the flows and their count, the movement authority, the faults, the radio between driver and centre |
| [`Sim/CBTC.swift`](../Cabine/Sim/CBTC.swift) | `MovementAuthority`, which the link carries, and what the train does with it ([operations.md](operations.md#signalling)) |
| [`Sim/Session.swift`](../Cabine/Sim/Session.swift) | `Session.link`, `zoneAuthority`, `updateLink`, `announce`, `hear`, `PCCLink.Word.gist`; what the loss of the authority does (`automaticDrivingObstacle`, `updateSupervision`); `debugFault`, `debugRenewAuthority` |
| [`Sim/TrainSystems.swift`](../Cabine/Sim/TrainSystems.swift) | `EventKind.link`: the link's events in the train's journal |
| [`Cab/CabPages.swift`](../Cabine/Cab/CabPages.swift) | The RÉSEAU, DIAG and MSG pages, `alertBand`, and the French legends of steps, equipment and events |
| [`Cab/CabModel.swift`](../Cabine/Cab/CabModel.swift) | The RADIO PCC plate and its three buttons |
| [`Sim/Game.swift`](../Cabine/Sim/Game.swift) | `Game.incidents`, `Game.send(_:)`, the radio buttons' lamps, the `--fault` capture option |
| [`UI/SystemsView.swift`](../Cabine/UI/SystemsView.swift) | `NetworkPane`, the Synopsis card, and the titles of states, equipment, flows and events in the reader's language |
| [`App/Commands.swift`](../Cabine/App/Commands.swift) | The Radio menu |
| [`UI/SettingsView.swift`](../Cabine/UI/SettingsView.swift), [`App/AppModel.swift`](../Cabine/App/AppModel.swift) | The Network incidents setting and where it is applied |
| [`App/Headless.swift`](../Cabine/App/Headless.swift) | The link's checks in the self-test: `automaticService`, `cbtcCheck`, `incidentsCheck`, `radioCheck`, `deskCheck` |

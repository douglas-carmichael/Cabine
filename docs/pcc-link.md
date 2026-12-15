# The link to the control centre

A rame is in touch with its line's control centre, the PCC (*poste de commande centralisé*), by two radios.
The radio of its signalling system tells the wayside where the train is and brings back how far it may run; a
voice radio lets the driver and the centre talk. `PCCLink` ([`Sim/PCCLink.swift`](../Cabine/Sim/PCCLink.swift))
models both, and the wayside with them: `PCCLink.step` plays the train's end and the centre's from what the
session tells it, and nothing is sent over any real network. That is the game as it comes. In **PCC mode**
the centre is a real one, another program on the network, and the game takes its other trains and its
movement authority from it ([below](#pcc-mode-a-real-control-centre)). This page covers what is taken from
published fact and what is the game's own, the radios and the network the train signs in to, what is
exchanged and how it is counted, the movement authority and what losing it does, the faults, the radio
between driver and centre, PCC mode, where all of it is shown, the self-test, and how to change it.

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

Signing in is told in thirteen steps ([below](#signing-in)). Beyond those three mechanisms they are what
any network of this kind has to do before it can carry anything: scan the band and fall in with a cell,
give the train's router an address and its routes, set its clock (a message is judged by its time stamp, so
the two ends must agree on the time), check that the train and its zone controller hold the same revision
of the track data, register the train, send it the picture of the traffic and place it on the line. The
names the pages give, EAP-TLS for the exchange of certificates under 802.1X and IKEv2 for the tunnel's
keys, are those of the standard ways of doing these things: nothing published says they are the RATP's.
The revision shown for the track data is the game's own, eight figures drawn from the line's geometry
([lines.md](lines.md#a-line-in-a-control-centres-library)).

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
| `Step.duration` | 0.2 to 1.2 s a step, 6.2 s for the thirteen | The game's own |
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

A train is not on the network because it hears it. `signIn` takes it through thirteen steps
(`PCCLink.Step`), each of which must be done before the next begins:

| `Step` | Takes | What happens | On the pages, and what it settles |
| --- | ---: | --- | --- |
| `scan` | 0.25 s | The radios listen on each of the six channels in turn and choose the cell they hear best | BALAYAGE DES CANAUX: the cell, the access point heard and its level |
| `radio` | 0.25 s | The radio falls in with that cell's 118 ms cycle and is given a slot in it | SYNCHRONISATION RADIO: the channel and the slot |
| `authentication` | 1.2 s | The train proves who it is to the authentication server, with a certificate (IEEE 802.1X) | AUTHENTIFICATION 802.1X: EAP-TLS, the set's certificate |
| `admission` | 0.4 s | Its equipment is admitted to the network and put in the part kept for signalling, network 110 | ADMISSION RÉSEAU (NAC): VLAN 110 |
| `addressing` | 0.3 s | The train's router is given its address and its gateway | ADRESSAGE DU ROUTEUR: `10.<line>.<set>.1 / 24` |
| `routing` | 0.3 s | It learns its routes, by whichever radios hear, and chooses the one to send by | ROUTAGE: how many radio paths, and which radio sends |
| `time` | 0.2 s | Its clock is set by the time server: every message is stamped, and judged by its stamp | SYNCHRONISATION HORAIRE: what the clock was out by, 2 to 10 ms |
| `tunnel` | 0.9 s | An encrypted tunnel is opened to the gateway at the wayside | TUNNEL CHIFFRÉ: IKEv2, the gateway's address |
| `zone` | 0.45 s | The zone controller and the train identify each other and open a session | SESSION CZ: the zone controller and its address |
| `database` | 0.35 s | The two compare the track data each holds, which must be of one revision | DONNÉES DE VOIE: the revision |
| `supervision` | 0.7 s | The supervision at the PCC registers the train and sends its mission | INSCRIPTION AU PCC |
| `discovery` | 0.55 s | The supervision sends the picture of the traffic: the other trains on the line | IMAGE DU TRAFIC: how many |
| `localisation` | 0.35 s | The zone controller places the train on the line | LOCALISATION: its chainage, and what that may be out by |

That is 6.2 s from the first cell heard to `established`, which is what it took when the steps were eight.
The thirteen go in eight stages: the steps of a stage share its clock, each is done at its `mark` in the
stage, and the last of them ends it (`endsStage`), so that the train is on the network at the same instant
as before, and nothing that follows has moved. The first movement authority then comes with the first
authority message that gets through, within a moment: `watchAuthority` enters it (`Event.authorityGranted`),
and from there the train is under CBTC.

Meanwhile `step` names the step in hand and `stepsDone` counts those behind it. Each step done raises an
`Event`, which the session enters in the train's journal, and the longer ones say what passes in the link's
own log as it passes (`narrate`): the request and the two certificates of the authentication, the two
exchanges that open the tunnel, the requests to the zone controller and to the supervision. `Access` records
what has been granted: `authenticated`, `admitted`, `routed`, `tunnelled`. `startup` (`PCCLink.Startup`)
keeps the record: how long after the radios began to listen each step was done, and what it settled as
things stood then (the access point and its level, the slot, the paths, the correction to the clock, the
zone, the number of trains in the first picture, where the train was placed), and when the first movement
authority came. If the cell is lost before the last step, the link goes back to `searching` with nothing
granted and the record empty.

Until the train is on the network, and for four seconds after (`PCCLink.startupShown`), the RÉSEAU page is
that record: the thirteen steps and the movement authority, each with a lamp, what it settled and when
([Where it is shown](#where-it-is-shown)).

![Service display, RÉSEAU page while the train signs in](images/display-mise-en-reseau.png)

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
that the train is held there to space the trains (`RETENUE À QUAI · ESPACEMENT`) or, in PCC mode, by an
order of the control centre's operator (`RETENUE À QUAI · ORDRE DU PCC`), or how to run to the next station:
`MARCHE NORMALE`, `MARCHE TENDUE` with the delay when the train is more than 20 s late, `MARCHE DÉTENDUE`
with the advance when it is more than 30 s early. It is sent once, when it changes (`regulate`). None of it
is obeyed: the session works out the departure, the hold and the delay itself, and tells the link. Of the
six flows the train acts on one, the movement authority.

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
| `readyToDepart` | PRÊT AU DÉPART | At a platform, `departAt` with the scheduled time, or `heldForSpacing` if the train is kept there for the one ahead (`heldByOrder` if it is by an operator's order); elsewhere `received` |
| `stoppedAtSignal` | ARRÊT AU SIGNAL | `trackOccupiedWait` if the train does stand with the way shut ahead of it; otherwise `received` |
| `passengerIll` | MALAISE VOYAGEUR | `helpSent`: help is asked for at the station the train is at or runs to |
| `technicalFault` | AVARIE MATÉRIEL | `withdrawAtTerminus`: carry on, the train will be withdrawn at the terminus |
| `incidentOver` | FIN D'INCIDENT | `incidentClosed` |
| `requestCall` | DEMANDE D'APPEL PHONIE | The centre rings, 2.5 to 5 s later |

**Written messages.** `Word` is everything the centre says, by voice or in writing, with its French text.
Besides its answers the centre writes of its own accord when the train is held at a platform
(`heldForSpacing`, or `heldByOrder` when the hold is an order of a real control centre's operator) and when
the movement authority is back after it has told the driver of its loss (`linkBackNormalRunning`). Four of
its messages are instructions that the driver must acknowledge (`Word.needsAcknowledgement`):
`linkBackNormalRunning`, `helpSent`, `withdrawAtTerminus` and `callBack`. The acknowledge key
(`Input.acknowledge`) acknowledges the oldest one waiting, and `unacknowledged` counts those that wait.
Being held at a platform is told, not acknowledged.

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

## PCC mode: a real control centre

As it comes, the game is its own control centre. In PCC mode it is one cab among others on a line that a
real control centre runs: another program, on this Mac or on the network, which the game dials. That program
is cabinePCC, an app of its own in [its own repository](https://github.com/douglas-carmichael/cabinePCC): the retro control room and the DCL terminal of
metroSystem, turned to running and watching Cabine cabs, with a windowless form for a machine that has no
screen. Anything else that speaks the same wire would do. It is then the simulation behind every Cabine
connected to it:

- it keeps the lines, and hands the game the one it is running: in PCC mode the line is not the player's
  to choose;
- it drives the automatic rames of that line, about one every 150 s each way, whether one cab is connected
  or several: a driver alone on the line still has trains ahead and coming the other way;
- it keeps every train apart in moving block, the cabs' among its own, and sends each cab its movement
  authority;
- it tells each cab of every other train, automatic or driven from another cab;
- its operator supervises the cabs, and can hold a train, brake it, write to its driver and ring the driver.

PCC mode is a setting: Settings ▸ General ▸ "Take the line and the other trains from a control centre (PCC
mode)", with the address of the control centre (`SettingsKey.controlCentre` and `controlCentreAddress`: a
host name or an address, with `:port` when the port is not 5289). `AppModel.applySettings` hands them to
`Game.connect(to:)`, which keeps a `CentreClient` for as long as the mode is on: one, with one connection.
(The cab's identity is made and kept the first time it is wanted, and keeping a setting calls
`applySettings` again from inside `settleCentre`, so that function takes the identity before it looks for
the client it has; and a client that is let go of cancels its connection, `CentreClient`'s `deinit`.
Without the two a first launch in PCC mode left a second connection open to the control centre, which never
said who it was.) It applies to the services started from then on. The start panel then has a line that
says how the game stands with the control centre: looking for it, which line it is running and whether
that line is being fetched or loaded, how many trains it has on the line, or why its line cannot be had
(`StartPanel.describe(_:at:)`); and its line control is disabled, under a sentence that says the line is
the control centre's choice. The first time the address is that of another Mac, macOS asks whether Cabine
may reach the local network, and says why in the words of `InfoPlist.xcstrings`.

### The wire

The wire is the PCC's, which is its server: it is specified in [`docs/cabine-link.md`](https://github.com/douglas-carmichael/cabinePCC/blob/main/docs/cabine-link.md) of cabinePCC's
repository, protocol version 1. The PCC listens on TCP port 5289 and each cab dials it; every message is
one JSON object on a line, with a `type`. [`Sim/PCCWire.swift`](../Cabine/Sim/PCCWire.swift) has the
messages as the cab sends and reads them, and [`Sim/CentreClient.swift`](../Cabine/Sim/CentreClient.swift)
the connection.

| Message | Way | When | What it carries |
| --- | --- | --- | --- |
| `hello` | Both, the cab first | On connecting, and again whenever the game has loaded another line | The cab: its lasting identifier and its name, and the line it holds, by `id` and `rev`. The PCC: its name, the line it is on, and whether that is the cab's |
| `lineRequest` | Cab to PCC | When the game does not hold the PCC's line | Asks for it |
| `line` | PCC to cab | In answer | The line as a package ([lines.md](lines.md#a-line-in-a-control-centres-library)): the description the PCC runs it on, and its source, which is the data of one of the game's own line files |
| `traffic` | PCC to cab | Five times a second | Every other train of the line: its number, whether the PCC drives it or another cab does, its track, where its nose is, its speed, its doors, what it is doing |
| `info` | PCC to cab | Every 0.4 s | The line's clock, how many trains the PCC has and how many are cabs, the numbers in use |
| `ping`, `pong` | Each way, and back | The PCC's every 0.5 s, the cab's own every 2 s | A health request and its answer. The cab's own gives it the round trip |
| `join`, `leave` | Cab to PCC | When a service starts, and ends | The track, where the train stands, the station, the number it would like |
| `position` | Cab to PCC | Every 0.2 s | The track, the nose, the speed and the acceleration |
| `status` | Cab to PCC | Every 0.3 s, and when it changes | The CONDUITE selector, whether the automatic driver has the train, the doors, the emergency brake and its cause, the passengers, the station, the deviation, whether the train is held, whether the game is paused, whether the train is under CBTC |
| `authority` | PCC to a cab in service | Every 0.6 s | Leave to run as far as a point on the cab's track, and what ends it: the train ahead, the end of the track, the reach of an authority, or an order |
| `command` | PCC to cab | When its operator gives one | `emergencyBrake`, `hold`, `message`, `call` |
| `event` | Both | As it happens | From the cab: a coded report, a call, an acknowledgement, the emergency brake going on and off. From the PCC: the line it is now on, or that it is on none; that it is closing |

A position on the wire is `uM`, the metres the nose has travelled along its track: the travel distance of
`Session`, on track 1 for a forward service and track 2 for one in reverse (`Line.track(for:)`).

### The line is the control centre's

The control centre keeps a library of lines, and its operator puts it on one of them. The game follows,
between services: a line is never changed under a train.

- **Which line.** `Centre.line` is the line the control centre is on, as its `hello` and its `event` `line`
  name it: an `id`, a `rev` and a name. The `rev` is the revision of the line's description
  ([lines.md](lines.md#a-line-in-a-control-centres-library)): two ends with the same `id` and `rev` mean the
  same line to the metre.
- **Following.** While the start panel is up, `AppModel.followCentre` asks the client each frame which line
  the game must load (`CentreClient.lineToLoad`), loads it (`Game.load(line:again:)`), and the game says
  `hello` again on the same connection, naming it (`CentreClient.use`): the control centre then has the cab
  on its line. The line control of the start panel is disabled meanwhile (`AppModel.lineIsTheCentres`).
- **A line the game holds** is loaded as it is: one of its own, when the game builds it to the control
  centre's `rev`; or one that a control centre handed it before (`LineCatalog.holds`).
- **A line the game does not hold** is fetched: the client sends `lineRequest`, every five seconds until
  it comes, and the control centre answers with the package. `LineCatalog.adopt` builds the line from the
  package's source, with the very code that builds the game's own real lines (`Line.real`), and works out
  its description. If that has the package's `rev` the line is taken into the catalogue under its `id`,
  where it stands in for the game's own of the same `id`, and is offered on the start panel
  (`LineCatalog.offered`). The message it came in is kept in `~/Library/Application Support/Cabine/Lines`
  (`LineCatalog.cache`), so that a line is fetched once.
- **A line that cannot be had** is said to be so, on the start panel and on the RÉSEAU page, and is not
  asked for again until the control centre changes line (`Centre.LineTrouble`): the control centre would
  not hand it over (`refused`), what it handed over cannot be made a line of (`unusable`), the package has
  no source and the game has no line of its own under that `id` (`notBuiltIn`), or the game builds the line
  to another `rev` than the control centre runs (`otherRevision`), which means the control centre's copy
  was made by another version of the game.
- **Out of PCC mode** the lines that were handed over are given up (`LineCatalog.release`) and the game is
  back on the line the player last chose; what is kept on disk stays for another time.

### What changes in the game

`Centre` ([`Sim/Centre.swift`](../Cabine/Sim/Centre.swift)) is what the control centre has told the cab, as
a plain value: how far the cab has got with it (`Stage`: `unreachable`, `connected`, `onLine`,
`inService`), its name, the line it is on, the picture of the traffic and how old it is, the movement
authority and how old it is, its counts and the state of its line, and the connection itself: the address,
the messages each way, the round trip, how long since it was heard. `CentreClient` keeps it up to date
from the wire. Each frame `Game.update` copies it
into `Session.centre` and hands the operator's orders to `Session.receive(_:)`, steps the simulation, and
then has the client report the train (`CentreClient.update`). The session itself knows nothing of sockets.

A session started in PCC mode is `supervised`. It begins with no train but its own, and:

- **The other trains are the control centre's.** `Traffic.follow` takes them from the picture, those of
  the train's own track and those of the other, in place of driving its own. A picture comes five times a
  second, so each train is carried on between two of them at the speed it was said to have, and what it
  turns out to be out by when the next comes is made up over a moment; one that is suddenly more than 30 m
  from where it was has come out of the tail, or is new, and is put there. Its doors move at their own pace
  towards where they were said to be. A train in the tail, turning back beyond a terminus, is not shown.
  The numbers are the control centre's own. Everything that reads the traffic follows without knowing the
  difference: the trains drawn and the people in them, those who board them from the platforms, the LIGNE
  and PROFIL pages, the occupancy the lineside signals work from. The picture counts from the moment the
  train is in service with the control centre, and the first to count is one drawn since: until then it
  may still show the automatic rame that stands at the very platform the train starts from, which the
  control centre withdraws when the train takes its place.
- **The movement authority is the control centre's.** `Session.centreAuthority` stands in for
  `zoneAuthority`: the `authority` last sent for the train's track, while it is less than 1.5 s old
  (`Centre.fresh`; the control centre renews it every 0.6 s), ending no further than the terminus of the
  service. One whose reason is an order (`hold`, `service`, `emergency`) is `MovementAuthority.Limit.order`,
  which the SERVICE page words ORDRE DU PCC. It still reaches the train through the link of this page: the
  authority flow carries it every 600 ms, the radio loses some, the faults stop it, and one not renewed for
  3 s is no authority at all ([above](#the-movement-authority)).
- **Signing in waits for the control centre.** The session tells the link how things stand with it
  (`PCCLink.Input.centre`, a `Reach`), and four steps are then the control centre's own to answer: SESSION
  CZ needs it to have said hello, DONNÉES DE VOIE needs it to be on the line the game holds, INSCRIPTION AU
  PCC needs it to have the train in service, IMAGE DU TRAFIC needs a picture to have come since. A step
  that waits stays in hand, and after two seconds the RÉSEAU page shows the connection in place of the
  list of steps ([below](#where-it-is-shown)).
- **The operator's orders are obeyed.** `message` is a written instruction on the MSG page, for the driver
  to acknowledge (`PCCLink.Word.operatorSays`); `call` rings the driver (`ringFromOperator`);
  `emergencyBrake` applies it (`EmergencyCause.centre`) until the operator lets it off, where the train's
  own applications release themselves once it has stopped, and it is not counted against the driver's
  comfort. Under CA it is not the driver taking the train back either: the automatic driver lets go while
  the brake is on, and takes the train again when the operator lets it off, so that the release alone sets
  the train moving; a driver who had taken the train back, or whom PA was carrying, is told to press DÉPART
  ([operations.md](operations.md#emergency-braking)). `hold` keeps the train at the platform it is at, or
  at the next it reaches: the driver is told which, and it is the control centre that keeps it there, by
  ending the train's authority where it stands once it stands at a platform.
- **The cab reports.** Its position and its state (`Session.wirePosition`, `wireStatus`), and what its
  driver does with the radio: a coded report, a call, an acknowledgement, and the emergency brake going on
  and coming off (`Session.reports`, sent as `event`s).
- **The set's number** is drawn from the seed as ever, and again if another cab's train in the picture has
  it. The control centre gives an automatic rame that holds it another.

What the driver and the centre say by voice, and the centre's written answers to the coded reports, stay
the game's own ([above](#the-radio-between-driver-and-centre)): a control centre with nobody at its desk
still answers.

### When the control centre is not there

- **At the start of a service.** The train's radios come up and it signs in as far as SESSION CZ, where it
  waits; the RÉSEAU page shows it waiting. After two seconds the foot of the display says PCC INJOIGNABLE ·
  RAME SUR SIGNAUX. The train has no movement authority, so it is on the lineside signals, which are lit
  for it; no other train is known, so they show clear. The client dials again every two seconds, and the
  train finishes signing in when the control centre answers.
- **In mid-service.** A control centre that has said nothing for 3 s is taken to be gone (`Centre.timeout`).
  Its authority is no longer renewed, so the train loses it, three seconds after the last that reached it,
  and what follows is what follows any loss of the authority: the emergency brake under Standard and Expert
  rules, the automatic driver stopping its own train under Relaxed, the signals lit, the driver carrying on
  by hand ([above](#the-movement-authority)). The link says PCC INJOIGNABLE · CONDUITE SUR SIGNAUX and
  enters it in the journal (`Event.centreSilent`), and the driver is told. The trains of the picture go:
  nobody knows where they are any more. When the control centre is back the client dials it, says hello and
  puts the train back in service without being asked; the authority returns (`Event.centreBack`), and
  DÉPART hands the train back to the automatic driver. The control centre meanwhile keeps the train where
  it last saw it, at a stand, so that nothing runs into it, and takes it up again where the cab says it
  now is. After thirty seconds it gives the train up and drives it on as one of its own; a cab that speaks
  again later than that is told its train is not in service (`notInService`), and asks to enter service
  again where it stands.
- **A control centre that is on no line** leaves the cab connected and waiting: the start panel says that
  its operator has yet to choose one. A service started all the same waits at DONNÉES DE VOIE, under LE PCC
  N'EXPLOITE PAS CETTE LIGNE · RAME SUR SIGNAUX.
- **A control centre whose line the game cannot have** (above), or a service started in the moment before
  its line was loaded, does the same, and the foot of the display says which line the control centre is
  running (LE PCC EXPLOITE LIGNE 4 · RAME SUR SIGNAUX). Ending the service lets the game load the line.
- **A control centre that will not take the train in service**, as when another cab's train stands at the
  very platform the service starts from. Signing in waits at INSCRIPTION AU PCC, and after two seconds the
  display says LE PCC N'A PAS INSCRIT LA RAME · RAME SUR SIGNAUX. The client asks again every two seconds,
  and the train is in service once the other has left.

### What it does not do yet

- The control centre is found by its address, not by Bonjour.
- The line is followed between services only. A control centre does not change line while a cab is in
  service with it, so the case does not arise in mid-service.
- The clock is not shared: every service starts at 08:42:00 of its own, whatever the control centre's says.
- If two cabs ask for the same number the control centre gives the second another, and that cab goes on
  showing its own.
- A game that is paused leaves its train standing on the line the others are driving on; the control
  centre is told it is paused.
- A game that quits in mid-service does not say so. The control centre sees the connection close, holds the
  train where it was for thirty seconds and then drives it on as one of its own.
- Regulation is the game's own: the timetable, the departure times and the orders the RÉGULATION flow shows
  are worked out by the session. Of the control centre's doing there is the hold.
- The self-test and the other tools never use a control centre unless told to (`--pcc-test`): their
  services must be the same every time, which a live control centre's are not. A tool does not dial the
  control centre named in Settings even when PCC mode is on there.

## Where it is shown

**The service display** has three pages for it ([train-systems.md](train-systems.md#the-two-displays)).

RÉSEAU (`ServicePage.network`) is the link at a glance. While the train signs in, and for four seconds
after, it lists the thirteen steps and the first movement authority (`CabPages.startup`): a lamp for each,
green once done and amber while in hand, what the step settled, and how many seconds after the radios began
to listen it was done; its status counts the steps, then reads RAME SOUS CBTC; along its foot is the newest
line of the link's log, which is where the detail of the step in hand passes. From then on it shows the
link as it runs: the two radios, each with a lamp, the access point
it is on, its level and bars, the cell and its channel; the voice radio and its group; the addresses of the
train, of the zone controller that has it and of the PCC, each with a lamp for its session; the slot, the
latency and the loss; the six flows with their period, their count and their last message; and the last two
lines of the log. Its status names the step in hand while the train signs in.

![Service display, RÉSEAU page](images/display-reseau.png)

In PCC mode the six flows give way to the connection to the real control centre (`CabPages.control`), since
that is what the train then hangs on. On the left, the connection as it stands: which control centre it is
and the address the game dials, how far the train has got with it (INJOIGNABLE, CONNECTÉ · HORS LIGNE,
RÉCEPTION DE LA LIGNE, SUR LA LIGNE, RAME EN SERVICE), the line it is on with its trains and how many of
them are cabs, how that line is being worked (NORMALE, HORS SERVICE, ARRÊT GÉNÉRAL), the round trip of the
cab's last health request and how long ago the control centre was last heard; above them, the messages
sent and received. On the right, what is wrong at this moment (`PCCLink.centreAlarms`), the alarms in red
before the cautions in amber, or LIAISON NOMINALE:

| Alarm | When |
| --- | --- |
| PCC INJOIGNABLE DEPUIS 0:08 | The control centre has not answered for 3 s, or was never reached; with how long |
| LE PCC FERME LA LIGNE | It has said that it is closing |
| ARRÊT GÉNÉRAL DE LA LIGNE | Its operator has given the general emergency stop |
| FREINAGE D'URGENCE COMMANDÉ PAR LE PCC | Its operator has braked this train |
| LIGNE DU PCC NON TRANSMISE, INEXPLOITABLE, INCONNUE DE CETTE RAME; AUTRE RÉVISION DE LA LIGNE AU PCC | Its line cannot be had ([above](#the-line-is-the-control-centres)) |
| AUTORISATION DE MOUVEMENT EXPIRÉE | The train is on the network and holds no movement authority |

| Caution | When |
| --- | --- |
| LIGNE HORS SERVICE AU PCC | Line service is off |
| LE PCC EXPLOITE LIGNE 4, RÉCEPTION DE LIGNE 4 | It is on another line than the game holds, which is being loaded or fetched |
| LE PCC N'EXPLOITE AUCUNE LIGNE | It is on no line |
| RAME NON INSCRITE AU PCC | The cab is on its line, and its train is not in service with it |
| AUTORISATION NON RENOUVELÉE DEPUIS 0:02, IMAGE DU TRAFIC PÉRIMÉE | The last of either is more than 1.5 s old |
| ALLER-RETOUR ÉLEVÉ : 310 ms | An answer takes more than a quarter of a second |
| RETENUE À QUAI SUR ORDRE DU PCC | Its operator holds the train at its platform |
| APPEL DU PCC, MESSAGE DU PCC À ACQUITTER | The driver has a call to take, or a written instruction to acknowledge |

The status of the page reads PCC INJOIGNABLE, or PCC CONNECTÉ · HORS LIGNE, before anything the radio has
to say. A train whose signing in has waited more than two seconds on the control centre shows this page
in place of the list of steps, since the reason is here.

![Service display, RÉSEAU page in PCC mode](images/display-reseau-pcc.png)

![Service display, RÉSEAU page in PCC mode, the control centre gone](images/display-reseau-pcc-alarmes.png)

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
`SystemsModel.link`: the state of the link and who the control centre is (simulated by the game, or the
name of a real one in PCC mode, or that it is not answering), the radios, signing in (every step with the
time it was done and what it settled, from `startup`, which stays there for the whole service), access and
security, the wayside equipment, the messages since signing in and what is exchanged. The Synopsis has a
card for it.

![Train Systems window, Network pane](images/systems-network.png)

In PCC mode the pane has one panel more, Control Centre, under The Link: the same connection and the same
alarms as the RÉSEAU page shows, in the language the app runs in (`PCCLink.CentreAlarm.Kind.title`): the
control centre's name and address, how far the train has got with it, its line and the trains on it, the
round trip, how long since it was heard, the messages each way, and each thing that is wrong with its
weight, alarm or caution.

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

The self-test holds the link to its rules in six places ([developer-tools.md](developer-tools.md#self-test)):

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
- `deskCheck` checks the APPEL and ACQUIT buttons and their lamps;
- `centreCheck` checks PCC mode, first with a control centre that is only what the test tells the session,
  then over a socket of the same Mac against one the test plays: the trains and the authority are the
  control centre's, its silence brakes the train, its operator is obeyed, and the cab signs in, reports,
  takes up again after a silence, and follows the control centre's line, fetching and building one it does
  not hold; and last with the app's own model and game, which must load the control centre's line with the
  start panel up and give it back out of the mode.

`Cabine --pcc-test` runs a whole service against a real control centre
([developer-tools.md](developer-tools.md#a-service-against-a-control-centre)).

## Changing it

- **A figure of the model.** The constants are `static let`s at the head of the wayside section of
  `PCCLink`; the periods and sizes are in `FlowKind`, the steps' durations in `Step.duration`, the faults'
  in `Fault`. Moving the access points (`spacing`, `firstAccessPoint`) or the edges of cells and zones
  (`edges(every:)` in `init`) changes what the self-test counts along the line, which it expects from the
  same figures.
- **A flow.** Add a case to `FlowKind` with its period and size, say what it carries in `exchange`, name it
  on the RÉSEAU page (`names` in `CabPages.network`) and in the Network pane (`FlowKind.title`).
- **A step of signing in.** Add a case to `Step` with its `mark` in its stage (and `endsStage`, if it is
  the last of one) and what it grants in `signIn`, an `Event` for the journal, its words in `Step.legend`,
  `Step.title`, `Event.legend` and `Event.title`, and what it settled in the two places that show the
  record, `CabPages.startup` and `NetworkPane.startup`; the switches are exhaustive, so the compiler points
  at each. Keep what the eight stages take: the self-test allows 9 s for signing in, the captures give a
  train 8 s before they place it, and every figure the pages quote comes after it.
- **PCC mode.** A new message, or a new field: add it to `PCCWire`, read it in `CentreClient.handle`, keep
  what the session needs of it in `Centre`, and use it in `Session` where `supervised` is tested. A new
  order of the operator's is a case of `CentreOrder`, mapped from its `command` in `CentreClient.handle`
  and obeyed in `Session.receive(_:)`. A new thing wrong with the control centre is a line of
  `PCCLink.centreAlarms`, fed by a field of `PCCLink.Reach` that `Session.updateLink` fills from `Centre`.
  The wire is the control centre's to change: its specification is in cabinePCC's repository, and both
  ends must follow it.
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
| [`Sim/Centre.swift`](../Cabine/Sim/Centre.swift) | PCC mode: `Centre`, what a real control centre has told the cab and how the connection to it stands, and `CentreOrder` |
| [`Sim/CentreClient.swift`](../Cabine/Sim/CentreClient.swift) | The connection to that control centre: dialling, the hello and the line, entering and leaving service, the reports, what comes back |
| [`Sim/PCCWire.swift`](../Cabine/Sim/PCCWire.swift) | The messages of the wire, `LinePackage`, a line as the control centre hands it over, and `Line.described()`, the line as it runs it |
| [`World/LineCatalog.swift`](../Cabine/World/LineCatalog.swift) | The lines a control centre has handed over: `holds`, `adopt`, `offered`, `release`, `cache` |
| [`Sim/Traffic.swift`](../Cabine/Sim/Traffic.swift) | `Traffic.follow`: the other trains taken from the control centre's picture |
| [`Sim/Session.swift`](../Cabine/Sim/Session.swift) | `Session.link`, `zoneAuthority`, `updateLink`, `announce`, `hear`, `PCCLink.Word.gist`; what the loss of the authority does (`automaticDrivingObstacle`, `updateSupervision`); `debugFault`, `debugRenewAuthority` |
| [`Sim/TrainSystems.swift`](../Cabine/Sim/TrainSystems.swift) | `EventKind.link`: the link's events in the train's journal |
| [`Cab/CabPages.swift`](../Cabine/Cab/CabPages.swift) | The RÉSEAU, DIAG and MSG pages, `alertBand`, and the French legends of steps, equipment and events |
| [`Cab/CabModel.swift`](../Cabine/Cab/CabModel.swift) | The RADIO PCC plate and its three buttons |
| [`Sim/Game.swift`](../Cabine/Sim/Game.swift) | `Game.incidents`, `Game.send(_:)`, the radio buttons' lamps, the `--fault` capture option |
| [`UI/SystemsView.swift`](../Cabine/UI/SystemsView.swift) | `NetworkPane`, the Synopsis card, and the titles of states, equipment, flows and events in the reader's language |
| [`App/Commands.swift`](../Cabine/App/Commands.swift) | The Radio menu |
| [`UI/SettingsView.swift`](../Cabine/UI/SettingsView.swift), [`App/AppModel.swift`](../Cabine/App/AppModel.swift) | The Network incidents setting and where it is applied |
| [`App/Headless.swift`](../Cabine/App/Headless.swift) | The link's checks in the self-test: `automaticService`, `cbtcCheck`, `incidentsCheck`, `radioCheck`, `deskCheck` |
| [`App/HeadlessCentre.swift`](../Cabine/App/HeadlessCentre.swift) | PCC mode's checks: `centreCheck`, with the control centre the test plays, `--pcc-test`, and the control centre `--pages --centre` plays |

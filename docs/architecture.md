# Architecture

How Cabine is put together: what each folder holds and which way the dependencies run, what happens at
launch, the order of work in a frame, who owns which state, how input reaches the simulation, the windows,
the concurrency model, settings and localisation. Each part's internals have their own page:
[rendering](rendering.md), [the world](world.md), [train systems](train-systems.md),
[operations](operations.md) and [audio](audio.md). For what the player sees, see the
[README](../README.md#driving).

## Modules

Cabine is one Xcode target and one Swift module, so the folders under `Cabine/` are a convention, not a
boundary. The project uses a file-system-synchronised group: a file added under `Cabine/` is compiled without
editing the project.

| Folder | Role |
| --- | --- |
| `App/` | The process entry point (`Launcher`), the SwiftUI `App`, `AppModel`, the menu bar, and the command-line tools ([developer tools](developer-tools.md)) |
| `UI/` | SwiftUI views, and `GameMetalView`, the `MTKView` that hosts the Metal scene and reads input |
| `Sim/Game.swift` | `Game`, the hub: owns the world, the cab, the crowd and the current service, turns input into control movements, steps the simulation and assembles each frame's `RenderScene` |
| `Sim/` (the rest) | The simulation as value types: `Session` (one service run), `TrainBody`, `TrainSystems`, `CBTC` and `MovementAuthority`, `Signalling`, `Traffic`, `PCCLink`, `Rame`; and for PCC mode `Centre`, what a real control centre has told the cab, with `CentreClient`, the connection to it, and `PCCWire`, its messages |
| `World/` | `Line` (the line as data), the builders that turn it into geometry, lights and signage, the other trains (`RollingStock`), and the people on the platforms and in those trains (`Crowd`, `Riders`, `FigureKit`) |
| `Cab/` | The cab's model, controls, animation, artwork, instrument display and display pages |
| `Engine/` | The Metal renderer, shaders, mesh builder, texture factory and maths |
| `Audio/` | `SoundEngine` (the `AVAudioEngine` graph and speech) and `Synth` (the real-time synthesiser) |

The dependencies mostly run one way:

- `Engine/` uses nothing else in the app. [`Engine/ShaderTypes.h`](../Cabine/Engine/ShaderTypes.h) is
  included by the three `.metal` files and is also the Swift bridging header, so Swift and Metal share one
  definition of every buffer layout.
- The simulation types in `Sim/` import only Foundation. They use the line data in `World/Line.swift`
  (`Line`, `Station`, `Direction`) and `SeededRandom` from `Engine/Math.swift`, and nothing that draws. This is
  what lets the self-test and the page dump drive whole services without a window. `CentreClient` is not
  one of them: it is a main-actor class, the one file in `Sim/` that imports Network, and `Game` owns it.
- `World/` builds on `Engine/` and the line, and borrows three definitions from `Sim/`: `SignalAspect`,
  `SignalSpec` and `TrainSpec`. `Crowd` is the exception: every frame it reads the `Session` (who waits where,
  the trains at each platform, who is getting in and out) to move the people the driver sees. Nothing in the
  simulation reads it back.
- `Cab/` builds on `Engine/` and reads `TrainSystems`, `PCCLink` and a `RouteView` of the session for its
  display pages.
- `Game` uses all of the above. `AppModel` owns the `Game` and the `SoundEngine`, and the views reach the game
  through `AppModel`.

## Launch

1. `Launcher.main()` in [`App/CabineApp.swift`](../Cabine/App/CabineApp.swift) is the `@main` entry point.
   It line-buffers standard output and, if the arguments contain `--capture`, `--selftest`, `--pages`,
   `--panels`, `--lines`, `--adverts`, `--pcc-test` or `--make-icon`, runs `Headless.run` and exits with its
   status without starting the UI ([developer tools](developer-tools.md)). Otherwise it calls
   `CabineApp.main()`.
2. `CabineApp` creates the `AppModel` as `@State`. Its initialiser registers the default of every setting
   (`SettingsKey.registerDefaults()`), reads the line, rule set and direction last used, and observes
   `UserDefaults.didChangeNotification`, so a change made in Settings applies at once.
3. The main window shows `RootView`. Its bottom layer is `GameSurface`, an `NSViewRepresentable` that makes a
   `GameMetalView` on the system default Metal device, with a `bgra8Unorm` drawable, no depth buffer and an
   sRGB layer.
4. When the view joins its window it sets its frame rate to the screen's maximum, becomes first responder,
   subscribes to the window's occlusion and the app's deactivation, and, once, starts a main-actor task that
   yields first (so the window appears, showing "Preparing the line…") and then calls `load()`.
5. `load()` creates the `Renderer` (pipelines, render targets and the GPU bake of the procedural surface
   textures; see [rendering](rendering.md)) and then `Game(renderer:line:)` for the line last chosen, on the
   main actor: the `TextureFactory`, the `Line` ([lines](lines.md)), the `Cab`, the `RollingStock` meshes,
   the `Crowd` (the meshes of a figure's parts), the `World` (the line cut into chunks, with its signage;
   see [the world](world.md)) and an idle `Session`. The world's geometry is not built here: each frame the
   world builds what the train is coming to and lets go of what it has left, so a long line starts as fast
   as a short one.
6. `AppModel.attach(_:)` keeps the game, creates the `SoundEngine`, applies the settings and moves the phase
   from `.loading` to `.title`. If there is no Metal device or the renderer throws, `AppModel.fail(_:)` keeps
   the message and `RootView` shows "Cabine Can't Start" instead.

Until a service starts, `Game` is in attract mode (`isAttract`): a session in the forward direction under
Standard rules stands at the line's first platform behind the start panel, the controls are inert and its
messages and sounds are dropped. Choosing another line in the start panel calls `Game.load(line:)`, which
replaces the line and the world and stands the idle session at the new line's first platform
([lines](lines.md#choosing-a-line)). `Game.startRun(direction:difficulty:startStation:seed:prepare:)`
replaces it with a new session (seeded from the clock unless a seed is given, and drawn again if the clock
would give it the set of the fleet that worked the last service), empties the platforms of their people
(`Crowd.reset`), resets the cab's controls and the view, and posts the first prompt; `endRun()` goes back to
attract mode. The session is given `Game.incidents`, how often its link to the control centre goes wrong
([pcc-link.md](pcc-link.md#faults)). In PCC mode, while `Game.centre` is set, the session is `supervised`:
it begins with no train but its own, and the train is put in service with the real control centre
(`CentreClient.join`), which `endRun()` takes it out of again
([pcc-link.md](pcc-link.md#pcc-mode-a-real-control-centre)). The line itself is then the control centre's:
between services `AppModel.followCentre` loads the one it is on, fetched from it when the game does not
hold it ([lines.md](lines.md#a-line-in-a-control-centres-library)). With `prepare` the service begins with the
train stabled: the service switch is at 0 and the reverser at neutral, and `Game.coach` tells the driver
each step of putting it into service ([operations.md](operations.md#putting-a-train-into-service)).

`AppPhase` moves from `.loading` to `.title`, then to `.driving`, which pauses to `.paused` and back. While
driving, 2.2 s after the session reports `finished`, `AppModel.tick(dt:)` presents the summary (`.summary`).
End Service and New Service return to `.title`; Restart Service and Drive Again start a new run from
`.driving`, `.paused` or `.summary`.

## The frame

`MTKView` calls `GameMetalView.draw(_:)` on the main thread: at the screen's maximum rate while driving, at no
more than 30 frames a second behind the panels. A frame does this, in order:

1. Measure `dt` since the last frame, capped at 0.25 s.
2. If the phase has changed: give the keyboard to the view when a service starts or resumes, release held keys
   otherwise, and set the frame rate.
3. `ControllerInput.poll` reads the game controller.
4. Set `game.renderScale` from `AppModel.renderScale(forDrawablePixels:)`, and `game.viewAspect` from the
   shape of the drawable, which is what a display must fit when the driver turns to it.
5. `Game.update(dt:)` in [`Sim/Game.swift`](../Cabine/Sim/Game.swift):
   - caps `dt` at 0.1 s and advances `time` and the frame counter;
   - applies held look and zoom actions, and eases the view towards its target, the lean of the driver's
     head included ([Looking at a display](#looking-at-a-display));
   - in PCC mode, copies what the control centre has told the cab into the session (`Session.centre`) and
     hands it the operator's orders (`Session.receive`);
   - unless paused, runs `stepSimulation` (below), moves the lever when the automatic driver has the train
     (`workLever`) and runs the coaching prompts (`coach`); before them, when `demonstratesPreparation` is
     set, it works the desk through the steps of putting a train into service by itself, which is for
     pictures and checks;
   - in PCC mode, has the client tell the control centre of the train: where it is, what it is doing, and
     what its driver has done with the radio (`CentreClient.update`);
   - moves the people on the platforms and in the other trains (`Crowd.update`), with a time step of zero
     while the game is paused: they hold still, but they are there;
   - updates the sway springs and the glance into curves (`updateCameraMotion`);
   - pushes the session into the cab (`syncCabFromSession`): the four needles, the eight annunciator lamps,
     the button illumination (flashing when a button is wanted), the `CabDash.Data` of the instrument
     display, the `CabDisplayData` for the two page displays, the link to the control centre for its
     pages, and the number of the leading car for its plate;
   - `Cab.update(dt:)`: springs for the lever, knobs, buttons and needles, hover glow, emissive materials, and
     at most one display texture redrawn a frame (each page display every 0.1 s at most, the instrument
     display every 0.08 s);
   - picks the control under a pointer that has not moved, because the view itself moves;
   - writes the HUD model and the sound state (`updateHUD`);
   - every 0.25 s copies `session.systems` and `session.link` into the Train Systems window's model;
   - drops expired toasts.
6. `AppModel.tick(dt:)` hands the frame's sound state to `SoundEngine.update(from:)` and runs the
   end-of-service timer; before them, in PCC mode and between services, it has the game load the control
   centre's line when it is on another (`followCentre`).
7. `Game.buildScene(dt:)` assembles a `RenderScene` (below).
8. `Renderer.render(_:to:present:)` encodes the frame and presents the drawable.

### Stepping the simulation

`stepSimulation` runs `Session.step(dt:input:line:)` in fixed steps of 1/120 s drawn from an accumulator, so
the simulation does not depend on the frame rate. Each step gets a `DriverInput` rebuilt from the cab's
controls: notch, reverser (the cab's 0/1/2 becomes −1/0/+1), driving mode, emergency latch, horn, headlights
and cab light. The button presses since the last frame (VIGILANCE, DÉPART and the three door buttons) and the
`activity` flag are edges: they go into the first step of the frame only.

Inside a step, `Session` moves the traffic on both tracks and updates block occupancy, works the doors (the
train works its own under CA), runs the supervision, chooses a driving command (from the notch, or from
`AutoDriver` under PA and CA), applies the traction interlock and the comfort tracking, moves the
`TrainBody`, checks for a collision, steps `TrainSystems`, and runs the station logic.
[Operations](operations.md) and [train systems](train-systems.md) describe each part.

After the steps `Game` drains `session.events`: a `.message` becomes a toast (at most three are kept, each
with an expiry time) and a `.sound` cue is queued in `pendingSounds`. The `Signalling` of both directions
goes to `World.applySignals`, which lights each signal's aspect, or its cross if the signal is cancelled, by
changing material emissives, and moves the signal's light onto what is lit.

### Assembling the scene

`buildScene` puts the camera at `CabFrame.eye`, moved by however far the driver has leaned towards a display,
in the pose of the leading car (`RollingStock.carPose`), turned by the look angles, the sway springs and the
glance into curves, plus a faint vibration that grows with speed.
The world is kept in double precision (`DVec3`); every draw item, light and sprite is handed to the renderer
relative to the eye, in single precision. The scene holds:

- the world chunks from 130 m behind to 720 m ahead of the train, after `World.prepare(from:to:)` has built
  any that were missing ([the world](world.md#what-is-built-and-when));
- every light of the built stretch, glare sprites for those within 900 m (directional lenses only when seen
  from in front), and the train's two headlights as spot lights when they are on, which a stabled train's
  are not until it is woken;
- the trains on both tracks within 900 m (car bodies, door leaves, lamps and glare), with the headlights of
  the nearest two within 260 m as spot lights;
- the people on the platforms of the stations within 520 m, and those inside the cars of other trains
  within 150 m, as instanced draws of the parts of a figure (`Crowd.draw`, [the world](world.md#people));
- the material table, which the world and the cab share, so lamps, buttons, screens and signal lenses change
  by emissive value alone;
- fog tinted by the local ambient level;
- unless the cab is hidden, the cab's draw items and its lighting: the ceiling lamp, and the windscreen and two
  side windows as the portals through which light from outside enters.

`cameraCut` is set for the first frame of a run and after one ends, so that motion blur and eye adaptation do
not smear across the jump. The passes that follow are described in [rendering](rendering.md).

## Who owns what

| Object | Kind | Holds | Read by |
| --- | --- | --- | --- |
| `AppModel` | `@Observable`, `@MainActor` class; `@State` of `CabineApp` | The phase; the options for the next service, the line among them; the inspector, confirmation and Train Systems selection; the summary; the controller's name; the Reduce Motion and reduced-resources flags. Owns `Game` and `SoundEngine` | Every view, through `.environment(model)`, and the menus |
| `Game` | `@MainActor` class, not observable | Renderer, the material table, line, world, cab, rolling stock, the crowd, the `Session`, look state and the display being looked at, post-processing settings, input edges, pending sounds | `GameMetalView`, `AppModel`, and views through `model.game` |
| `HUDModel` | `@Observable`, `@MainActor` class | The overlay's readouts and toasts | `HUDOverlay`, `PausePanel`, `RootView`'s subtitle, `LineInspector` |
| `SystemsModel` | `@Observable`, `@MainActor` class | A copy of `TrainSystems` and one of the `PCCLink`, replaced every 0.25 s; nil in attract mode | `SystemsView` |
| `Session` | `Sendable` struct inside `Game` | The whole service: train, doors, the passengers in each car and those waiting on each platform, traffic, signalling, systems, the link to the control centre, timetable, score, events | `Game`, `Crowd`, and `LineInspector` for the timetable |
| `Cab` | `@MainActor` class | Control positions (written by input), indications (written from the session), the form the instruments take, animation, display textures | `Game` |
| `World` | `@MainActor` class | The line's chunks, and for those round the train their meshes, lights, textures and signal heads | `Game.buildScene` |
| `Crowd` | `@MainActor` class, owned by `Game` | The people on the platforms of the stations round the train, platform by platform, the people inside the other trains near it (`Riders`), and the meshes they are drawn from | `Game.update`, `Game.buildScene` |
| `Line` | Immutable `Sendable` class; replaced when another line is chosen | Its number and colour, alignment, stations, speed zones, substations | Almost everything |
| `CentreClient` | `@MainActor` class, owned by `Game` in PCC mode | The connection to a real control centre, and `state`, a `Centre`: what it has told the cab | `Game.update`, which copies it into the session; the start panel, through `HUDModel.centre` |
| `SoundEngine` | `@MainActor` class, owned by `AppModel` | The audio engine, the synthesiser, speech | `AppModel.tick` |

Views take `AppModel` from the environment, and Observation tracks the properties each `body` reads. `Game` is
not observable, so values that change while driving are published through `HUDModel` and `SystemsModel`.
`HUDModel.set(_:_:)` assigns only when a value changes, and the distance to the stop is quantised (to 0.1 m,
1 m or 10 m depending on range), so the overlay is not evaluated again every frame. `LineInspector` reads
`game.session` directly, and reads `game.hud.clock` only so that it is refreshed once a second.

## Input

Everything the player can do is a `GameAction`; `isMomentary` marks the actions that last as long as their key
or button is held. Keyboard, menus and the game controller all end in `Game.perform(_:pressed:)`; the pointer
uses `Game`'s pointer methods (`pointerMoved`, `pointerDown`, `pointerDragged`, `pointerUp`, `scroll`, `look`,
`zoom`).

### Keyboard

- `GameMetalView` takes the driving keys in `performKeyEquivalent(with:)` before the menu bar sees them, so
  that held keys get both their press and their release. The Drive and Radio menus list the same keys so
  they can be found.
- `KeyBindings.action(for:)` ignores chords with ⌘, ⌃ or ⌥. The arrows, Delete and Space are matched by key
  code, letters by the character typed, so the bindings follow the letters printed on the keyboard rather than
  key positions. With ⇧, T and Y turn the displays back a page. The three keys that turn the view to a
  display are matched by key code too: the first three keys of the figure row (1, 2, 3), wherever the layout
  puts the figures themselves.
- Auto-repeat is ignored except for controller forward and back. `esc` toggles pause.
- Held keys are remembered by key code. `GameMetalView` releases them on key up, when it stops being first
  responder, when the phase leaves `.driving`, and before an automatic pause.

### Pointer

- Moving the pointer casts a ray from the eye through the view (`Game.pointerMoved(ndc:aspect:)`), and
  `Cab.pick(origin:direction:)` returns the nearest control it meets: a display where it crosses the glass
  from in front, any other control where it crosses its pick sphere. The control under the pointer glows,
  shows its `ControlInfo` hint in the HUD, and sets the cursor: an open hand over the lever, a magnifying
  glass over a display (zooming in, or out over the one being looked at), a pointing hand over the rest.
- A click on a control (`pointerDown`): the lever starts a drag; a push button stays down until the mouse comes
  up; a selector turns clockwise when clicked to the right of its centre and anticlockwise to the left (the
  other way at an end stop); the mushroom toggles the emergency latch; a display turns the driver's view to
  it, or back ([below](#looking-at-a-display)). Working a control tells the vigilance device that the driver
  is there; looking at a display does not. The service switch, which has two positions, turns over on a
  click on either side, through `turnServiceSwitch`, as by its key: in a train in service it stays on 1.
- Dragging the lever moves it one notch for every 3.6 % of the view's height (at least 8 points); up is
  forward. A drag that starts away from the controls looks around, as do drags with the other mouse buttons;
  the scene follows the pointer, scaled by the look sensitivity and the field of view.
- Scrolling over the lever or a selector while driving moves it one detent for every 16 points of trackpad
  travel (the momentum tail of a swipe is ignored) or for every wheel event. Scrolling anywhere else zooms, as
  does pinching.
- The view is limited to ±150° of yaw, −62° to +42° of pitch and 22° to 80° of vertical field of view. Face
  Forward eases back to straight ahead, 10° down and 64°.

### Looking at a display

A click on one of the three displays, its key (1, 2 or 3) or its item in the View menu calls
`Game.toggleFocus(_:)` with the display's `CabControlID`: `technicalDisplay`, `instrumentDisplay` or
`serviceDisplay`. The driver turns to the display and leans in to read it; the same again turns back.

- `Game.viewState(facing:size:)` works out the view. The eyes go to `CabFrame.readingPoint(_:)`, straight
  before the glass and 0.82 to 0.86 m from it, and look at the middle of the glass. For the technical
  display they go 0.13 m higher than that, so that the whole of the glass is seen over the handle of the
  controller, in every notch. The field of view is the one in which the glass fills nine tenths of the
  view's height, or of its width if it reaches that first (`Game.viewAspect`).
- The lean is `ViewState.lean`, how far the eye has moved from `CabFrame.eye` in cab space. The camera, the
  pointer's ray and the projection of a control into the view all start from `CabFrame.eye + view.lean`.
- `Game.focus` is the display being looked at, and `viewBeforeFocus` the view to go back to. Asking for the
  same display again goes back to it; turning from one display to another keeps it; Face Forward goes
  straight ahead and forgets the display.
- The turn is taken more slowly than a look: for 0.7 s (`focusTurn`) the view eases at half its usual rate.
  Under Reduce Motion, or with Cab Movement off, there is no sweep across the cab: the view is simply there.
- While a display is being looked at the view does not glance into curves, and it keeps the narrow field it
  turned with, which may be under the 22° that is otherwise the least.
- It needs a service under way: nothing happens in attract mode or while paused, and a new service starts
  looking ahead.

### Game controller

`ControllerInput.poll` reads `GCController.current?.extendedGamepad` once a frame and finds presses and
releases by comparing each button with the previous frame. Menu pauses and resumes a service; the rest works
only while driving:

| Control | Action |
| --- | --- |
| Right trigger or D-pad up | Controller forward one notch |
| Left trigger or D-pad down | Controller back one notch |
| A, X, B (held) | Open right doors, open left doors, close doors |
| Y (held) | Horn |
| Left, right shoulder (held) | VIGILANCE, DÉPART |
| Left stick click | Emergency brake |
| Right stick | Look around; click to face forward |
| D-pad left, right | Driving mode, headlights |

### Menus

The Drive menu's items, the three Look at… items of the View menu and the three calls of the Radio menu call
`AppModel.perform(_:)`, which acts only while driving. A menu has no key up, so a momentary action is
released by a main-actor task 180 ms later (600 ms for the horn). The seven reports of the Radio menu have no
key and no button on the desk: each calls `AppModel.send(_:)` with a `PCCLink.Report`, which
`Game.send(_:)` hands to the next step of the simulation
([pcc-link.md](pcc-link.md#the-radio-between-driver-and-centre)).

### From actions to the simulation

`Game.perform` sends the desk's push buttons (horn, VIGILANCE, DÉPART, the door buttons, the page keys, the
three radio buttons and DISJONCTEURS) through `setButton`, which presses or releases the button in the cab
and, on the press, raises the matching edge for the next step or turns the display page. The view actions
(looking, zooming, Face Forward, turning to a display) change only where the driver looks. Every other action
moves a control in the cab: the notch (−6 to +4; −6 is FU, the emergency position), the emergency latch, the
CONDUITE selector (CM, PA, CA and round again), headlights, cab light, instrument lighting (off, dim,
bright), the reverser, the load-shedding switch (DÉLESTAGE) and the service switch, which
`turnServiceSwitch(to:quiet:)` turns only in a train that is being put into service, whether it is asked by
the key, by a click or by the scroll wheel. A change
counts a click for the sound engine, and every press marks driver activity for the vigilance device.

The simulation never sees an input device: every step reads the controls' positions from the `Cab`. While the
service is paused, or in attract mode, only the view responds (looking, zooming, Face Forward), but a push
button can still be released, so one held as the service pauses or ends does not stay down.

## Windows

| Scene | Content |
| --- | --- |
| `Window("Cabine", id: "main")` | `RootView`: the Metal view edge to edge; the HUD while driving; the start, pause and summary panels by phase, as glass cards over the dimmed scene; the timetable and score inspector; the toolbar; "Ligne 21 towards …" as subtitle; always dark. 1440 × 880 points by default, at least 900 × 560 |
| `Window("Cabine Help", id: "help")` | `HelpView`: the manual, in five tabs (Driving, Stations, Signals, Systems, Controls) |
| `Window("Train Systems", id: "systems")` | `SystemsView`: a sidebar of `SystemsSection`s with one pane each, titled after the system it shows, with the number of the set that works the service as subtitle; "No Train in Service" outside a service |
| `Settings` | `SettingsView`: General, Graphics, Sound and Controls tabs |

![The main window during a station stop: the Metal view, toolbar, HUD and a toast](images/window-driving.jpg)

`WindowID` holds the identifiers used with `openWindow`, and `AppDelegate` quits the app when its last window
closes. `CabineCommands` builds the menu bar: New Service… (⌘N) replaces New; the View menu gains Driving Aids
(⌘D), Timetable (⌥⌘I), Train Systems (⌘T), Face Forward (R), Look at Technical Display (1), Look at
Instruments (2), Look at Service Display (3), Zoom In (⌘+) and Zoom Out (⌘−); a Service menu
holds Pause (esc), Restart Service (⌘R) and End Service…; the Drive menu lists every driving action with its
key, the service switch (M), the line breakers (J) and load shedding (X) among them under Putting into
Service; the Radio menu
holds Call the Control Centre (G), Acknowledge Message (A), Emergency Call (U) and, under Send a Report, the
seven coded reports; Help ▸ Cabine Help is ⌘?. In the toolbar, Pause has a visibility priority above `.high`
so it stays in a narrow window, while Train Systems and Timetable are `.low` and are the first to go.

## Concurrency

The target builds in the Swift 6 language mode, with complete data-race checking. Nearly everything runs on
the main actor:

- `AppModel`, `HUDModel`, `SystemsModel`, `Game`, `Cab`, `World`, `Renderer`, `TextureFactory`,
  `SoundEngine`, `ControllerInput`, `Headless` and `UISnapshot`, among others, are `@MainActor`. The frame
  loop, input, simulation, scene building and command encoding all run on the main thread.
- The simulation's state is made of `Sendable` value types (`Session`, `TrainBody`, `TrainSystems`,
  `Signalling`, `Traffic`, `DriverInput`, `SoundState`); `Line` and `Alignment` are immutable `Sendable`
  classes. The Train Systems snapshot is a plain copy of a value.
- The audio render thread runs `Synth`'s render block. `Synth` is `@unchecked Sendable`: each parameter is a
  single `Float` in memory the synthesiser allocates, written by the main thread and read by the audio thread;
  a one-shot sound is a counter that the main thread increments and the audio thread compares with the last
  value it saw. The render path allocates nothing and takes no locks. See [audio](audio.md).
- Metal calls each command buffer's completion handler, a `@Sendable` closure, which signals the renderer's
  semaphore. It allows three frames in flight, each with its own 6 MiB upload arena.
- The observers of settings and of audio-route changes are delivered on the main queue and enter the main
  actor with `MainActor.assumeIsolated`. `GameMetalView` observes with the typed `NotificationCenter`
  messages and removes its observers in an `isolated deinit`.

## Pausing, visibility and Reduce Motion

- `AppModel.pause()` sets `game.paused`, mutes the synthesiser and pauses speech; `resume()` undoes all three.
  While paused, `Game.update` still eases the view, animates the cab and refreshes the HUD; the simulation
  stops, and the people on the platforms hold still.
- When the window is completely hidden the view stops drawing (`MTKView.isPaused`), so nothing runs at all,
  and `SoundEngine.isHidden` silences the synthesiser and pauses speech until it is visible again. With "Pause
  when Cabine is in the background" on (the default), hiding the window or deactivating the app also releases
  held keys and pauses the service.
- `accessibilityReduceMotion` and `systemPrefersReducedResourceUsage` reach `RootView` from the environment;
  it copies them into `AppModel` and applies the settings again. Reduce Motion, or Cab Movement turned off,
  sets `Game.reduceMotion`: no sway, no glance into curves, no vibration, and no sweep when the driver turns
  to a display. Motion blur has its own setting, which Reduce Motion also turns off. Reduced resource usage
  turns motion blur and ambient occlusion off and lowers the automatic resolution budget.

## Settings

Settings live in `UserDefaults` under the names in `SettingsKey`, with their defaults registered at launch.
Views edit them through `@AppStorage`. `AppModel.applySettings()` copies the ones that the game and the sound
engine need; it runs at attach, whenever `UserDefaults` changes, and when Reduce Motion or the resource
preference changes.

| Name | Default | Edited in | Effect |
| --- | --- | --- | --- |
| `line` | 21 | Start panel | Line of the next service, by `LineCatalog` id; saved when it is chosen |
| `difficulty` | Standard | Start panel | Rules of the next service; saved when a service starts |
| `direction` | Forward | Start panel | Direction of the next service, shown as its terminus; saved when a service starts |
| `prepareTrain` | Off | Start panel, "Put the train into service myself" | The next service begins with the train stabled, for the driver to put into service; saved when a service starts |
| `showDrivingAids` | On | Settings ▸ General, View menu, toolbar | The readouts of the HUD: speed, limit, and how far the movement authority reaches or, for a train on the signals, the next signal |
| `showControlHints` | On | Settings ▸ General | Hints under the pointer, and the coaching prompts (`Game.coaching`) |
| `digitalInstruments` | On | Settings ▸ General | The instrument display in the middle of the desk; off puts the three dials with needles in its place (`Cab.instruments`) |
| `networkIncidents` | Occasional | Settings ▸ General | How often something goes wrong with the link to the control centre: None, Occasional or Frequent (`Game.incidents`); it applies from the next service |
| `controlCentre` | Off | Settings ▸ General | PCC mode: the line, the other trains and the movement authority come from a real control centre (`Game.connect(to:)`); it applies from the next service ([pcc-link.md](pcc-link.md#pcc-mode-a-real-control-centre)) |
| `controlCentreAddress` | `127.0.0.1:5289` | Settings ▸ General | Where that control centre is: a host name or an address, with its port if that is not 5289 |
| `pauseInBackground` | On | Settings ▸ General | Pause when the window is hidden or the app inactive |
| `cabSway` | On | Settings ▸ General | Off sets `Game.reduceMotion` |
| `renderScale` | 0 (automatic) | Settings ▸ Graphics | Internal resolution: 50, 67, 75 or 100 %, or automatic |
| `motionBlur` | On | Settings ▸ Graphics | Forced off by Reduce Motion or reduced resource usage |
| `ambientOcclusion` | On | Settings ▸ Graphics | Forced off by reduced resource usage |
| `bloomStrength` | 1.0 | Settings ▸ Graphics | 0 to 2, multiplies the default bloom strength of 0.085 |
| `masterVolume` | 0.8 | Settings ▸ Sound | Synthesiser and announcement volume |
| `stationAnnouncements` | On | Settings ▸ Sound | French station announcements |
| `lookSensitivity` | 1.0 | Settings ▸ Controls | 0.3 to 2.5, scales looking with the pointer and the stick |

The start station is not saved, and goes back to the first stop when the direction changes. The automatic
resolution aims at about 3.9 million shaded pixels (2.1 million under reduced resource usage), as a scale of
the drawable's width and height kept between 0.5 and 1.

## Localisation

- The development language is English, and every one of the 831 strings in
  [`Localizable.xcstrings`](../Cabine/Localizable.xcstrings) has a French translation. Xcode adds new strings
  to the catalog when it builds (`SWIFT_EMIT_LOC_STRINGS`); their French is written in the catalog editor.
- [`InfoPlist.xcstrings`](../Cabine/InfoPlist.xcstrings) has the one string of the app's `Info.plist` that
  macOS shows: why Cabine asks to reach the local network, which it does when PCC mode names a control
  centre on another Mac (`NSLocalNetworkUsageDescription`; a control centre on the same Mac needs no leave).
- Text is written in English in the code: SwiftUI literals, `LocalizedStringResource` for titles, prompts and
  penalty reasons, and `String(localized:)` where a `String` is needed. `Session` resolves its messages when it
  raises them (`say`, `penalise`), so toasts and the score sheet are in the language the app runs in.
- The desk is French in both languages: the legends on the controls, the instrument display (`CabDash`),
  every page of both displays (`CabPages`), the messages `Game` puts on the service display (FREINAGE
  D'URGENCE, SURVITESSE, RETENUE À QUAI…), what the link to the control centre says and what the driver and
  the centre say to each other (`PCCLink`), distances with a decimal comma, the lineside signage, the
  station names and the announcements (spoken by an `fr-FR` voice). These are plain strings, not in the
  catalog. What the centre says is also told at the top of the view in the language the app runs in
  (`PCCLink.Word.gist`), as are the steps of putting a train into service
  (`Session.Preparation.instruction`).
- The English text keeps the cab's French names (the DÉPART lamp, the CONDUITE selector, CM, PA and CA, rame).
  The French translations put a space before `:`, `;`, `!` and `?` and use typographic apostrophes.

## Changing it

- **A driving action.** Add a case to `GameAction`, and to `isMomentary` if it is held. Bind a key in
  `KeyBindings.action(for:)` and put the same key in the Drive menu in `CabineCommands` (the View menu for
  an action that only changes the view, as the three Look at… items are; the Radio menu for the radio).
  Handle it in `Game.perform`: a desk push button goes in `control(for:)` and `setButton`; anything the
  simulation must see becomes a field of `DriverInput`, filled in `stepSimulation` and read in
  `Session.step`. Describe a desk control in `CabControlID.info`, which also puts its key in Help, and give
  it a button in `ControllerInput.poll` if it needs one.
- **A setting.** Add its name and default to `SettingsKey`, a control bound with `@AppStorage` to
  `SettingsView`, and its effect to `AppModel.applySettings()`; it then applies as soon as it changes.
- **A HUD readout.** Add a property to `HUDModel`, set it with `hud.set` in `Game.updateHUD()`, and show it in
  `HUDViews.swift`.
- **A window.** Add an identifier to `WindowID`, a `Window` scene to `CabineApp` with `.environment(model)`,
  and an `openWindow(id:)` call in the menus or the toolbar.

## File map

| File | What it holds |
| --- | --- |
| [`App/CabineApp.swift`](../Cabine/App/CabineApp.swift) | `Launcher` (entry point, headless dispatch), `AppDelegate`, the scenes |
| [`App/AppModel.swift`](../Cabine/App/AppModel.swift) | `AppPhase`, `SettingsKey`, rule-set titles, `AppModel`: lifecycle, actions from menus, settings, render scale |
| [`App/Commands.swift`](../Cabine/App/Commands.swift) | The menu bar |
| [`App/Headless.swift`](../Cabine/App/Headless.swift), [`App/UISnapshot.swift`](../Cabine/App/UISnapshot.swift), [`App/IconMaker.swift`](../Cabine/App/IconMaker.swift) | The command-line tools ([developer tools](developer-tools.md)) |
| [`UI/RootView.swift`](../Cabine/UI/RootView.swift) | `WindowID`; the main window's layers, toolbar, inspector and confirmation |
| [`UI/GameSurface.swift`](../Cabine/UI/GameSurface.swift) | `GameSurface`, `KeyBindings`, `GameMetalView` (loading, frame loop, pointer, keyboard, pausing), `ControllerInput` |
| [`UI/HUDViews.swift`](../Cabine/UI/HUDViews.swift) | The overlay: line badge, next stop, driving aids, toasts, control hints; `ControlInfo` for every control |
| [`UI/Panels.swift`](../Cabine/UI/Panels.swift) | Start, pause and summary panels; the timetable and score inspector |
| [`UI/SettingsView.swift`](../Cabine/UI/SettingsView.swift) | The Settings window |
| [`UI/HelpView.swift`](../Cabine/UI/HelpView.swift) | The Help window |
| [`UI/SystemsView.swift`](../Cabine/UI/SystemsView.swift) | The Train Systems window ([train systems](train-systems.md)) |
| [`Sim/Game.swift`](../Cabine/Sim/Game.swift) | `GameAction`, `HUDModel`, `SystemsModel`, `ViewState`, `SoundState`, `Game`: actions, pointer, looking at a display, the lever under the automatic driver, update, cab sync, HUD, scene, capture set-up |
| [`World/Crowd.swift`](../Cabine/World/Crowd.swift), [`World/Riders.swift`](../Cabine/World/Riders.swift), [`World/People.swift`](../Cabine/World/People.swift) | The people on the platforms and in the other trains, updated and drawn by `Game` every frame ([the world](world.md#people)) |
| [`Sim/PCCLink.swift`](../Cabine/Sim/PCCLink.swift) | The rame's link to the control centre and the driver's radio, stepped by `Session` ([the link](pcc-link.md)) |
| [`Sim/Centre.swift`](../Cabine/Sim/Centre.swift), [`Sim/CentreClient.swift`](../Cabine/Sim/CentreClient.swift), [`Sim/PCCWire.swift`](../Cabine/Sim/PCCWire.swift) | PCC mode: what a real control centre has told the cab, the connection to it, and the messages of its wire ([the link](pcc-link.md#pcc-mode-a-real-control-centre)) |
| [`Cab/CabDash.swift`](../Cabine/Cab/CabDash.swift) | The instrument display, filled by `Game.syncCabFromSession` ([train systems](train-systems.md#desk-instruments-and-lamps)) |

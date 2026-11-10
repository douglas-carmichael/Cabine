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
| `Sim/Game.swift` | `Game`, the hub: owns the world, the cab and the current service, turns input into control movements, steps the simulation and assembles each frame's `RenderScene` |
| `Sim/` (the rest) | The simulation as value types: `Session` (one service run), `TrainBody`, `TrainSystems`, `Signalling`, `Traffic`, `Rame` |
| `World/` | `Line` (the line as data) and the builders that turn it into geometry, lights and signage |
| `Cab/` | The cab's model, controls, animation, artwork and display pages |
| `Engine/` | The Metal renderer, shaders, mesh builder, texture factory and maths |
| `Audio/` | `SoundEngine` (the `AVAudioEngine` graph and speech) and `Synth` (the real-time synthesiser) |

The dependencies mostly run one way:

- `Engine/` uses nothing else in the app. [`Engine/ShaderTypes.h`](../Cabine/Engine/ShaderTypes.h) is
  included by the three `.metal` files and is also the Swift bridging header, so Swift and Metal share one
  definition of every buffer layout.
- The simulation types in `Sim/` import only Foundation. They use the line data in `World/Line.swift`
  (`Line`, `Station`, `Direction`) and `SeededRandom` from `Engine/Math.swift`, and nothing that draws. This is
  what lets the self-test and the page dump drive whole services without a window.
- `World/` builds on `Engine/` and the line, and borrows three definitions from `Sim/`: `SignalAspect`,
  `SignalSpec` and `TrainSpec`.
- `Cab/` builds on `Engine/` and reads `TrainSystems` for its display pages.
- `Game` uses all of the above. `AppModel` owns the `Game` and the `SoundEngine`, and the views reach the game
  through `AppModel`.

## Launch

1. `Launcher.main()` in [`App/CabineApp.swift`](../Cabine/App/CabineApp.swift) is the `@main` entry point.
   It line-buffers standard output and, if the arguments contain `--capture`, `--selftest`, `--pages`,
   `--panels`, `--lines`, `--adverts` or `--make-icon`, runs `Headless.run` and exits with its status without
   starting the UI ([developer tools](developer-tools.md)). Otherwise it calls `CabineApp.main()`.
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
   the `World` (the line cut into chunks, with its signage; see [the world](world.md)) and an idle
   `Session`. The world's geometry is not built here: each frame the world builds what the train is coming
   to and lets go of what it has left, so a long line starts as fast as a short one.
6. `AppModel.attach(_:)` keeps the game, creates the `SoundEngine`, applies the settings and moves the phase
   from `.loading` to `.title`. If there is no Metal device or the renderer throws, `AppModel.fail(_:)` keeps
   the message and `RootView` shows "Cabine Can't Start" instead.

Until a service starts, `Game` is in attract mode (`isAttract`): a session in the forward direction under
Standard rules stands at the line's first platform behind the start panel, the controls are inert and its
messages and sounds are dropped. Choosing another line in the start panel calls `Game.load(line:)`, which
replaces the line and the world and stands the idle session at the new line's first platform
([lines](lines.md#choosing-a-line)). `Game.startRun(direction:difficulty:startStation:seed:)` replaces it with a new session (seeded from
the clock unless a seed is given), resets the cab's controls and the view, and posts the first prompt;
`endRun()` goes back to attract mode.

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
4. Set `game.renderScale` from `AppModel.renderScale(forDrawablePixels:)`.
5. `Game.update(dt:)` in [`Sim/Game.swift`](../Cabine/Sim/Game.swift):
   - caps `dt` at 0.1 s and advances `time` and the frame counter;
   - applies held look and zoom actions, and eases the view towards its target;
   - unless paused, runs `stepSimulation` (below) and the coaching prompts;
   - updates the sway springs and the glance into curves (`updateCameraMotion`);
   - pushes the session into the cab (`syncCabFromSession`): the four needles, the eight annunciator lamps,
     the button illumination (flashing when a button is wanted) and the `CabDisplayData` for both displays;
   - `Cab.update(dt:)`: springs for the lever, knobs, buttons and needles, hover glow, emissive materials, and
     at most one display texture redrawn every 0.1 s;
   - picks the control under a pointer that has not moved, because the view itself moves;
   - writes the HUD model and the sound state (`updateHUD`);
   - every 0.25 s copies `session.systems` into the Train Systems window's model;
   - drops expired toasts.
6. `AppModel.tick(dt:)` hands the frame's sound state to `SoundEngine.update(from:)` and runs the
   end-of-service timer.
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
with an expiry time) and a `.sound` cue is queued in `pendingSounds`. The aspects of both directions' signals
go to `World.applySignals`, which lights the lenses by changing material emissives and moves each signal's
light onto its lit lens.

### Assembling the scene

`buildScene` puts the camera at `CabFrame.eye` in the pose of the leading car (`RollingStock.carPose`), turned
by the look angles, the sway springs and the glance into curves, plus a faint vibration that grows with speed.
The world is kept in double precision (`DVec3`); every draw item, light and sprite is handed to the renderer
relative to the eye, in single precision. The scene holds:

- the world chunks from 130 m behind to 720 m ahead of the train, after `World.prepare(from:to:)` has built
  any that were missing ([the world](world.md#what-is-built-and-when));
- every light of the built stretch, glare sprites for those within 900 m (directional lenses only when seen
  from in front), and the train's two headlights as spot lights when they are on;
- the trains on both tracks within 900 m (car bodies, lamps and glare), with the headlights of the nearest two
  within 260 m as spot lights;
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
| `Game` | `@MainActor` class, not observable | Renderer, the material table, line, world, cab, rolling stock, the `Session`, look state, post-processing settings, input edges, pending sounds | `GameMetalView`, `AppModel`, and views through `model.game` |
| `HUDModel` | `@Observable`, `@MainActor` class | The overlay's readouts and toasts | `HUDOverlay`, `PausePanel`, `RootView`'s subtitle, `LineInspector` |
| `SystemsModel` | `@Observable`, `@MainActor` class | A copy of `TrainSystems`, replaced every 0.25 s; nil in attract mode | `SystemsView` |
| `Session` | `Sendable` struct inside `Game` | The whole service: train, doors, traffic, signalling, systems, timetable, score, events | `Game`, and `LineInspector` for the timetable |
| `Cab` | `@MainActor` class | Control positions (written by input), indications (written from the session), animation, display textures | `Game` |
| `World` | `@MainActor` class | The line's chunks, and for those round the train their meshes, lights, textures and signal heads | `Game.buildScene` |
| `Line` | Immutable `Sendable` class; replaced when another line is chosen | Its number and colour, alignment, stations, speed zones, substations | Almost everything |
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
  that held keys get both their press and their release. The Drive menu lists the same keys so they can be
  found.
- `KeyBindings.action(for:)` ignores chords with ⌘, ⌃ or ⌥. The arrows, Delete and Space are matched by key
  code, letters by the character typed, so the bindings follow the letters printed on the keyboard rather than
  key positions. With ⇧, T and Y turn the displays back a page.
- Auto-repeat is ignored except for controller forward and back. `esc` toggles pause.
- Held keys are remembered by key code. `GameMetalView` releases them on key up, when it stops being first
  responder, when the phase leaves `.driving`, and before an automatic pause.

### Pointer

- Moving the pointer casts a ray from the eye through the view (`Game.pointerMoved(ndc:aspect:)`), and
  `Cab.pick(origin:direction:)` returns the nearest control whose pick sphere it crosses. The control under the
  pointer glows, sets the cursor, and shows its `ControlInfo` hint in the HUD.
- A click on a control (`pointerDown`): the lever starts a drag; a push button stays down until the mouse comes
  up; a selector turns clockwise when clicked to the right of its centre and anticlockwise to the left (the
  other way at an end stop); the mushroom toggles the emergency latch.
- Dragging the lever moves it one notch for every 3.6 % of the view's height (at least 8 points); up is
  forward. A drag that starts away from the controls looks around, as do drags with the other mouse buttons;
  the scene follows the pointer, scaled by the look sensitivity and the field of view.
- Scrolling over the lever or a selector while driving moves it one detent for every 16 points of trackpad
  travel (the momentum tail of a swipe is ignored) or for every wheel event. Scrolling anywhere else zooms, as
  does pinching.
- The view is limited to ±150° of yaw, −62° to +42° of pitch and 22° to 80° of vertical field of view. Face
  Forward eases back to straight ahead, 10° down and 64°.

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

The Drive menu's items call `AppModel.perform(_:)`, which acts only while driving. A menu has no key up, so a
momentary action is released by a main-actor task 180 ms later (600 ms for the horn).

### From actions to the simulation

`Game.perform` sends the desk's push buttons (horn, VIGILANCE, DÉPART, the door buttons and the page keys)
through `setButton`, which presses or releases the button in the cab and, on the press, raises the matching
edge for the next step or turns the display page. Every other action moves a control in the cab: the notch
(−6 to +4; −6 is FU, the emergency position), the emergency latch, the CONDUITE selector (CM, PA, CA and round
again), headlights, cab light, instrument lighting (off, dim, bright) and the reverser. A change counts a
click for the sound engine, and every press marks driver activity for the vigilance device.

The simulation never sees an input device: every step reads the controls' positions from the `Cab`. While the
service is paused, or in attract mode, only the view responds (looking, zooming, Face Forward), but a push
button can still be released, so one held as the service pauses or ends does not stay down.

## Windows

| Scene | Content |
| --- | --- |
| `Window("Cabine", id: "main")` | `RootView`: the Metal view edge to edge; the HUD while driving; the start, pause and summary panels by phase, as glass cards over the dimmed scene; the timetable and score inspector; the toolbar; "Ligne 21 towards …" as subtitle; always dark. 1440 × 880 points by default, at least 900 × 560 |
| `Window("Cabine Help", id: "help")` | `HelpView`: the manual, in five tabs (Driving, Stations, Signals, Systems, Controls) |
| `Window("Train Systems", id: "systems")` | `SystemsView`: a sidebar of `SystemsSection`s with one pane each, titled after the system it shows; "No Train in Service" outside a service |
| `Settings` | `SettingsView`: General, Graphics, Sound and Controls tabs |

![The main window during a station stop: the Metal view, toolbar, HUD and a toast](images/window-driving.jpg)

`WindowID` holds the identifiers used with `openWindow`, and `AppDelegate` quits the app when its last window
closes. `CabineCommands` builds the menu bar: New Service… (⌘N) replaces New; the View menu gains Driving Aids
(⌘D), Timetable (⌥⌘I), Train Systems (⌘T), Face Forward (R), Zoom In (⌘+) and Zoom Out (⌘−); a Service menu
holds Pause (esc), Restart Service (⌘R) and End Service…; the Drive menu lists every driving action with its
key; Help ▸ Cabine Help is ⌘?. In the toolbar, Pause has a visibility priority above `.high` so it stays in a
narrow window, while Train Systems and Timetable are `.low` and are the first to go.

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
  While paused, `Game.update` still eases the view, animates the cab and refreshes the HUD; only the
  simulation stops.
- When the window is completely hidden the view stops drawing (`MTKView.isPaused`), so nothing runs at all,
  and `SoundEngine.isHidden` silences the synthesiser and pauses speech until it is visible again. With "Pause
  when Cabine is in the background" on (the default), hiding the window or deactivating the app also releases
  held keys and pauses the service.
- `accessibilityReduceMotion` and `systemPrefersReducedResourceUsage` reach `RootView` from the environment;
  it copies them into `AppModel` and applies the settings again. Reduce Motion, or Cab Movement turned off,
  sets `Game.reduceMotion`: no sway, no glance into curves and no vibration. Motion blur has its own setting,
  which Reduce Motion also turns off. Reduced resource usage turns motion blur and ambient occlusion off and
  lowers the automatic resolution budget.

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
| `showDrivingAids` | On | Settings ▸ General, View menu, toolbar | Speed, limit and signal readouts in the HUD |
| `showControlHints` | On | Settings ▸ General | Hints under the pointer, and the coaching prompts (`Game.coaching`) |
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

- The development language is English, and every one of the 497 strings in
  [`Localizable.xcstrings`](../Cabine/Localizable.xcstrings) has a French translation. Xcode adds new strings
  to the catalog when it builds (`SWIFT_EMIT_LOC_STRINGS`); their French is written in the catalog editor.
- Text is written in English in the code: SwiftUI literals, `LocalizedStringResource` for titles, prompts and
  penalty reasons, and `String(localized:)` where a `String` is needed. `Session` resolves its messages when it
  raises them (`say`, `penalise`), so toasts and the score sheet are in the language the app runs in.
- The desk is French in both languages: the legends on the controls, every page of both displays
  (`CabPages`), the messages `Game` puts on the service display (FREINAGE D'URGENCE, SURVITESSE, ATTENTE
  SIGNAL…), distances with a decimal comma, the lineside signage, the station names and the announcements
  (spoken by an `fr-FR` voice). These are plain strings, not in the catalog.
- The English text keeps the cab's French names (the DÉPART lamp, the CONDUITE selector, CM, PA and CA, rame).
  The French translations put a space before `:`, `;`, `!` and `?` and use typographic apostrophes.

## Changing it

- **A driving action.** Add a case to `GameAction`, and to `isMomentary` if it is held. Bind a key in
  `KeyBindings.action(for:)` and put the same key in the Drive menu in `CabineCommands`. Handle it in
  `Game.perform`: a desk push button goes in `control(for:)` and `setButton`; anything the simulation must see
  becomes a field of `DriverInput`, filled in `stepSimulation` and read in `Session.step`. Describe a desk
  control in `CabControlID.info`, list the key in `HelpView`, and give it a button in `ControllerInput.poll` if
  it needs one.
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
| [`Sim/Game.swift`](../Cabine/Sim/Game.swift) | `GameAction`, `HUDModel`, `SystemsModel`, `ViewState`, `SoundState`, `Game`: actions, pointer, update, cab sync, HUD, scene, capture set-up |

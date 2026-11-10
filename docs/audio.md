# Sound

Cabine plays no recorded sound. Everything the driver hears is synthesised per sample by `Synth`
([`Audio/Synth.swift`](../Cabine/Audio/Synth.swift)) from a dozen parameters that the game writes once a frame,
plus spoken station announcements from the system's speech synthesiser. This page covers the audio graph, how
values cross from the main thread to the audio thread, what drives each parameter and one-shot, how each voice is
made, the announcements, volume and pausing, the level checks in the self-test, and how to add a sound.

## The audio graph

`SoundEngine` ([`Audio/SoundEngine.swift`](../Cabine/Audio/SoundEngine.swift)) is a `@MainActor` class that
`AppModel.attach(_:)` creates once the world has loaded. It owns:

- an `AVAudioEngine` with a single `AVAudioSourceNode` whose render block is `Synth.makeRenderBlock()`, connected
  to the main mixer with the throwing `connectNode(_:to:format:)`. The format is
  `AVAudioFormat(standardFormatWithSampleRate:channels: 2)`: 32-bit float, deinterleaved stereo, at the output
  device's sample rate (48 kHz if it reports none);
- an `AVSpeechSynthesizer` for announcements, which plays by itself, outside the engine's graph.

If the node cannot be connected or the engine will not start, `synth` stays `nil` and the game runs silently. When
the output device changes (headphones, AirPlay), `AVAudioEngineConfigurationChange` stops the engine, and the
observer starts it again.

## Threads

The control side runs on the main thread: `GameMetalView.draw` calls `game.update(dt:)`, then `AppModel.tick`,
which calls `SoundEngine.update(from:)` once per rendered frame. The render block runs on the audio thread.
Between the two there are no locks and no Swift collections, only unmanaged memory that `Synth` allocates in
`init`:

- **Parameters**: one `Float` per `Synth.Param`. `set(_:_:)` stores the value; the render block reads each one
  once at the start of every buffer. These are plain, aligned 32-bit stores and loads, not atomics.
- **Triggers**: one `UInt32` counter per `Synth.Trigger`. `fire(_:)` increments it (wrapping). At the start of
  every buffer the audio thread compares each counter with its own `seen` copy and starts the one-shot when they
  differ, so several firings of one trigger between two buffers play once.
- **State**: the `Synth.State` struct (oscillator phases, filters, envelopes, timers), touched only by `render`,
  which copies it into a local at the start of a buffer and stores it back at the end.

`Synth` is `@unchecked Sendable`, and `makeRenderBlock()` builds the closure in a nonisolated context so that
Swift 6 lets it run on the audio thread. The render path allocates nothing. Parameters that change in steps from
frame to frame are smoothed per sample by one-pole filters: speed, effort, brake pressure and volume with a 60 ms
time constant, station and curvature with 0.4 s. The horn, alarm, buzzer and compressor have their own attack and
release envelopes.

## From the simulation to the synthesiser

`Game.updateHUD` fills `Game.sound`, a `SoundState`, every frame; `SoundEngine.update(from:)` copies it to the
parameters:

| `Synth.Param` | Set from | Meaning |
| --- | --- | --- |
| `speed` | `abs(train.speed)` | m/s |
| `effort` | `train.effort` | realised effort, +1 full power … −1 full service brake |
| `brake` | `session.brakeCylinder` | the leading car's brake cylinder pressure (CF), bar, from the technical model |
| `horn` | AVERTISSEUR held | 0 or 1 |
| `alarm` | `overspeed` or `vigilanceAlarm` | 0 or 1 |
| `buzzer` | door phase is `.warning` | 0 or 1 |
| `compressor` | `systems.compressorRunning` | 0 or 1 |
| `station` | nose within 6 m of a station box | eased towards 0 (tunnel) or 1 (station) by 8 % a frame |
| `curvature` | track curvature at the nose | 1/m, unsigned |
| `volume` | `SoundEngine.volume` | Settings ▸ Sound |
| `mute` | game paused, or `SoundEngine.isMuted` | fades the output to silence |

In the idle scene behind the start screen, the horn, alarm and buzzer are forced off; the rolling and platform
sounds follow the idle train. `SoundState.emergency` is filled but not passed on.

One-shots arrive as `SoundCue` values. `Session` raises them as `.sound` events, which `Game.stepSimulation`
moves to `pendingSounds` (not in the idle scene); `Game.perform` adds `.emergencyVent` itself when the driver
latches the mushroom. `Game` counts in `pendingClicks` every detent, selector position and push button that
the driver moves, whether by key, menu, controller or pointer. `SoundEngine.update(from:)` empties both:

| `SoundCue` | Raised when | Plays |
| --- | --- | --- |
| `doorOpen` | the doors start to open | `Trigger.doorOpen` |
| `doorBuzzer` | FERMETURE starts the warning | nothing: the buzzer follows the `buzzer` parameter |
| `doorClose` | the warning ends and the leaves start to close | `Trigger.doorClose` |
| `doorLocked` | the leaves are home | `Trigger.doorLock` |
| `emergencyVent` | an automatic emergency application, a collision, the mushroom latched | `Trigger.vent` |
| `brakeRelease` | an automatic emergency application releases | `Trigger.release` |
| `chime` | arrival at a platform; a step of putting the train into service done; the control centre calling on the radio | `Trigger.chime` |
| `departureBell` | boarding complete; PA or CA engaged | `Trigger.bell` |
| `warningBeep` | a fault of the link to the control centre, or its end; the loss or the return of the link or of the movement authority; a written message from the control centre; the warning that the end of the movement authority is close | `Trigger.bell` |
| `alarm`, `alarmStop` | overspeed or vigilance starts or stops | nothing: the alarm follows the `alarm` parameter |
| `announce(String)` | see [Station announcements](#station-announcements) | speech |
| (`pendingClicks` > 0) | the driver moved a notch, a selector or a push button (pressed or released) | `Trigger.click`, once per frame |

Applying the emergency brake with the controller at FU raises no cue; it is heard through the brake cylinders
filling (see the brake hiss below).

The click of a detent is the sound of a hand on the lever. While the automatic driver has the train, under PA
or CA, the lever moves by itself to the notch it is asking for ([operations.md](operations.md#driving-modes)),
and `Game.workLever` counts no click for that, nor for the lever's return to the driver's own position when
the automatic driver lets go. The self-test listens for it: a click while the automatic driver works the lever
is a failure ([developer-tools.md](developer-tools.md#11-the-controller)).

## The voices

All voices are summed into a left and a right channel, mostly identically: the tyre roar and tunnel rumble use
independent noise per channel, and the curve squeal and platform murmur are slightly louder on one side. Tonal
layers use a parabolic sine approximation (`Synth.sine`), noise is xorshift (`Synth.noise`), and the chime and bell
use `sin`. `speedNorm` is `min(v / 19.4, 1.2)`, with 19.4 m/s ≈ 70 km/h; `tunnel` is `1 − station`.

| Voice | Sounds when | How it is made |
| --- | --- | --- |
| Motor whine | \|effort\| > 0.004, v > 0.05 m/s | sine at 26 v + 30 Hz with 2nd and 3rd harmonics (0.5, 0.25); gain 0.055 × \|effort\| × min(v / 3, 1), 70 % while braking |
| Inverter | as above, fading out by 14 m/s | sawtooth from 330 Hz rising 38 Hz per m/s and stepping up every 2.2 m/s until 11 m/s; gain 0.028 × \|effort\| × (1 − v / 14) |
| Tyre roar | moving | noise through a one-pole low-pass at 160 + 75 v Hz; gain 0.30 × speedNorm^1.5, 25 % quieter in a station |
| Tunnel rumble | moving | noise low-passed at 55 Hz; gain 0.9 × speedNorm², down to 35 % in a station |
| Tread hum | v > 0.3 m/s | sines at 8.7 v and 13.1 v Hz; gain 0.032 × speedNorm |
| Roll-way joints | every 18 m travelled | a 62 Hz thump, strength min(1, 0.25 + speedNorm), decaying at 14 per second |
| Guide tyres in curves | curvature > 0.003 /m (radius under 333 m) | narrow band-pass noise at 1 900 + 55 v Hz; full at 0.00755 /m (about 132 m), scaled by min(v / 8, 1) |
| Brake air | brake pressure changing; vent; release | high-passed noise following the rate of change of the brake cylinder pressure (full at 2 bar/s, dying away at 5 per second), plus low-passed noise for the vent (decays at 1.9 per second) and a half-strength release (3.2 per second) |
| Brake squeal | brake > 0.4 bar, 0.15 < v < 3.8 m/s | sine at 2 140 Hz with ±60 Hz vibrato at 5.3 Hz, growing with pressure and as the train slows, dying away below 0.6 m/s |
| Door buzzer | `buzzer` | 452 Hz sawtooth plus 911 Hz square, 12 ms envelope |
| Door leaves | for 2.0 s from `doorOpen`, 2.4 s from `doorClose` | low-passed noise with a ramped envelope; opening adds a burst of air; each ends in an 86 Hz thunk |
| Door lock | 20 ms after `doorLock` | a click and a half-strength thunk |
| Detent click | `click` | 2 300 Hz sine and noise, decaying within a few milliseconds |
| Horn | `horn` | three sawtooth reeds at 311, 392 and 623.5 Hz (the last at 0.4) through a one-pole low-pass; 30 ms attack, 70 ms release |
| Alarm | `alarm` | 1 480 Hz square, gated on for 55 % of each 4.2 Hz cycle |
| Arrival chime | `chime` | 880 Hz then 659.3 Hz 0.34 s later, each decaying; 2.6 s |
| Bell | `bell` | 1 318.5 Hz with its octave at 0.35, decaying at 4.5 per second; 1.6 s |
| Cab bed | always | a faint 100 Hz hum and low noise, the cab ventilation |
| Compressor | `compressor` | 47 Hz sine with a pulse in each cycle, 0.5 s envelope |
| Platform murmur | in a station, fading with speed, silent above about 13 m/s | broad band-pass noise at 520 Hz, slowly swelling (0.37 Hz) |

The master stage soft-clips with `tanh(1.4 x)` and multiplies by the smoothed volume.

`Synth` does not read the technical model, so its inverter is an approximation from speed alone. The modulation
pattern that the displays and the Train Systems window show (`TrainSystems.Modulation`: asynchronous, nine-, five-
and three-pulse, full wave) is computed separately by the technical model ([train-systems.md](train-systems.md)).

## Station announcements

`Session` raises `.announce(text)` in two places: on departure from a platform, with the name of the next
station; and at the first door opening at the terminus, with "Terminus. Tous les voyageurs sont invités à
descendre." `SoundEngine.announce(_:)` speaks the text with `AVSpeechSynthesizer`, using the system's `fr-FR`
voice at 0.94 × `AVSpeechUtteranceDefaultSpeechRate` and a volume of `min(1, 0.85 × volume)`. Announcements are
in French whatever the interface language, and are skipped when they are turned off in Settings or the volume is
0.02 or less. Because speech plays outside the engine, the synthesiser's soft clip and mute fade do not apply:
muting pauses the utterance at once (`pauseSpeaking(at: .immediate)`) and unmuting continues it.

## Volume, pausing and the background

- **Settings ▸ Sound** has a Volume slider (`masterVolume`, 0–1, default 0.8) and the Station announcements
  switch (`stationAnnouncements`, default on). `AppModel.applySettings()` copies both to `SoundEngine` whenever
  `UserDefaults` changes, so the slider acts at once, smoothed over about 60 ms.
- **Pause**: `AppModel.pause()` sets `game.paused` and `SoundEngine.isMuted`. The `mute` parameter fades the
  synthesiser to silence within about 60 ms and speech pauses. Resuming, starting and ending a service unmute.
- **Background**: with "Pause when Cabine is in the background" on (the default), `GameMetalView` pauses the
  service when its window is hidden or the app resigns active. A hidden window also stops the view drawing, which
  stops `SoundEngine.update(from:)` until it is visible again; whatever the setting, `GameMetalView` sets
  `SoundEngine.isHidden` meanwhile, which silences the synthesiser and pauses speech as `isMuted` does, so the
  sound never holds its last frame.

## Checking the levels

`--selftest` ([developer-tools.md](developer-tools.md)) renders the synthesiser offline with `Synth.measure`:
a fresh `Synth` at 48 kHz and full volume per scenario, 0.6 s to let the smoothing settle, then 1.5 s measured.
A scenario passes when the peak is finite and below 0.98 and the RMS level is in its range:

| Scenario | Parameters | RMS range |
| --- | --- | --- |
| standing in station | `station` 1 | 0.0005–0.05 |
| pulling away | `speed` 4, `effort` 1 | 0.01–0.25 |
| cruising 70 km/h | `speed` 19.4 | 0.05–0.45 |
| braking into station | `speed` 2, `effort` −0.6, `brake` 2.2, `station` 1 | 0.002–0.2 |
| horn | `horn` 1 | 0.05–0.5 |
| alarm | `alarm` 1 | 0.01–0.3 |
| door buzzer | `buzzer` 1 | 0.02–0.3 |
| tight curve | `speed` 10, `curvature` 0.008 | 0.02–0.4 |

## Changing it: adding a sound

1. **A continuous sound** (follows a state): add a case to `Synth.Param`; the storage is sized from `allCases`.
   Add a field to `SoundState`, fill it in `Game.updateHUD`, and pass it on in `SoundEngine.update(from:)`. In
   `render`, read the parameter before the sample loop, smooth it if it changes in steps, and add the voice inside
   the loop to `l` and `r`, keeping its phases and filters in `State`.
2. **A one-shot**: add a case to `Synth.Trigger`, start it in the trigger switch at the top of `render` (set an
   envelope or a timer in `State`), and synthesise it in the loop. Add a `SoundCue` case raised from `Session`
   (`events.append(.sound(...))`) or from `Game` (`pendingSounds`), and map it in `SoundEngine.update(from:)`,
   whose switch is exhaustive, so the compiler points at it.
3. **On the render path**: no allocation, locks, Swift arrays, Objective-C or `print`. Use `Synth.advance` to keep
   phases in 0…1 and `Synth.noise` and `Synth.sine` for sources.
4. **Timings shared with the simulation** live in two places: the door slide lengths (2.0 s and 2.4 s) and thunk
   delays in the trigger switch, against the door times in `Session.updateDoors` (2.2 s opening, 1.9 s warning,
   2.5 s closing). Change them together.
5. **Levels**: leave headroom under the soft clip, add a scenario to `soundCheck()` in
   [`App/Headless.swift`](../Cabine/App/Headless.swift), and run `--selftest`.
6. **Sounds that should follow the technical model**, such as the inverter's real modulation pattern: put the
   value from `session.systems` into `SoundState` in `Game.updateHUD` and pass it as a new parameter.

## File map

| File | What it holds |
| --- | --- |
| [`Audio/Synth.swift`](../Cabine/Audio/Synth.swift) | The synthesiser: parameters, triggers, every voice, the render block, offline `measure` |
| [`Audio/SoundEngine.swift`](../Cabine/Audio/SoundEngine.swift) | The audio graph, restart on device change, mapping from game state and cues, speech |
| [`Sim/Game.swift`](../Cabine/Sim/Game.swift) | `SoundState` and where it is filled; `pendingSounds` and `pendingClicks` |
| [`Sim/Session.swift`](../Cabine/Sim/Session.swift) | `SoundCue` and the events that raise them |
| [`App/AppModel.swift`](../Cabine/App/AppModel.swift) | Creating the engine, volume and announcement settings, mute on pause |
| [`UI/GameSurface.swift`](../Cabine/UI/GameSurface.swift) | The frame loop that drives `SoundEngine.update(from:)`; pausing in the background |
| [`UI/SettingsView.swift`](../Cabine/UI/SettingsView.swift) | Settings ▸ Sound |
| [`App/Headless.swift`](../Cabine/App/Headless.swift) | `soundCheck()`, the self-test's level checks |

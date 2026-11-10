# Rendering

Cabine draws its world and cab with its own Metal renderer: a forward HDR pipeline with 4× MSAA and a short
post-processing chain, fed each frame by a `RenderScene`, a plain-data description of what to draw. There are
no model or image assets: geometry is modelled in code with `MeshBuilder`, surface detail is baked into
texture arrays on the GPU at launch, and printed artwork (signs, dial faces, faceplates, the desk displays) is
drawn with Core Graphics and Core Text. This page covers the renderer, its shaders and that machinery. What
the line, stations and trains are built from is in [world.md](world.md); how the frame loop fits into the app
is in [architecture.md](architecture.md).

![In the tunnel: lamps with glare sprites, and the cab lit only by what comes through its windows](images/tunnel.jpg)

## From the game to the GPU

Once per display refresh, `GameMetalView.draw(_:)` in [`UI/GameSurface.swift`](../Cabine/UI/GameSurface.swift)
sets the render scale, steps the game and passes the result of `Game.buildScene(dt:)` to
`Renderer.render(_:to:present:synchronous:)` with the drawable. All of it runs on the main actor (`Renderer`,
`TextureFactory` and `CabArt` are `@MainActor`) apart from the command buffer's completion handler. Of the
scene itself, the renderer remembers only the previous camera (for motion blur) and the adapted luminance.

`Game.buildScene` in [`Sim/Game.swift`](../Cabine/Sim/Game.swift) fills the scene in this order:

1. Time, `dt`, `cameraCut` (set at launch and when a run starts or ends), the render scale and `Game.post`,
   whose `motionBlur` `AppModel.applySettings()` takes from the Motion blur setting, off under Reduce Motion
   or reduced resource usage.
2. The camera: the leading car's pose plus `CabFrame.eye` and `view.lean`, the lean of the driver's head
   towards a display being read, a faint shake that grows with speed, the look rotation (yaw, pitch, cab
   sway, a glance into curves), `view.fov`, a 4 cm near plane.
3. A `DrawItem` per world chunk from 130 m behind the train to 720 m ahead, with the chunk's lights and
   ambient. `World.prepare(from:to:)` first builds any of them that the train has only now come to.
4. Every `WorldLight` of the built stretch, made camera-relative, and a glare sprite for each lit lamp with
   `glare > 0` within 900 m (signals only from in front).
5. The train's headlights as two dynamic spot lights, unless they are off or the train is stabled and still
   asleep; then, from `addTraffic`, the cars, door leaves, lamps and lamp sprites of other trains within
   900 m and the headlights of the two nearest within 260 m; then, from `Crowd.draw`, the people on the
   platforms of the stations within 520 m and those inside the cars of other trains within 150 m. The door
   leaves and the people are instanced draws ([below](#geometry-batches-and-draws)).
6. The material table, the fog colour (from the local ambient) and the fog density.
7. Unless the cab is hidden (`--no-cab`): its draw items, lit by the lights of the chunk the train is in, its
   ambient and fill, the ceiling lamp and three window portals.

### Coordinates

[`Engine/Math.swift`](../Cabine/Engine/Math.swift) sets the conventions: right-handed, +Y up, forward is −Z in
any local frame, units in metres. A `Float` is too coarse for positions along a 7.6 km line, so absolute
positions (chunk origins, lights, the camera) are `DVec3` and the GPU only sees camera-relative values: a
chunk's model matrix is a translation by `origin − eye`, `WorldLight.gpu(relativeTo:)` converts each light
every frame, and the view matrix is the camera's rotation alone. Shading happens in that space, with the eye
at the origin. `Mat4.perspectiveReverseZ` gives reverse-Z with an infinite far plane, so depth clears to 0 and
tests `greaterEqual`. Each draw is in `SPACE_WORLD` (chunks, trains) or `SPACE_CAB`; cab fragments are also
shaded in cab-local coordinates (the `CabFrame` of [`Cab/CabModel.swift`](../Cabine/Cab/CabModel.swift))
through `FrameUniforms.cabFromWorld`.

## The frame

`Renderer.render` in [`Engine/Renderer.swift`](../Cabine/Engine/Renderer.swift) encodes one command buffer:

| # | Pass (encoder label) | Reads | Writes | Runs when |
| --- | --- | --- | --- | --- |
| 1 | `cabShadow`: cab opaque geometry seen from the ceiling lamp | cab meshes | `cabShadow` | cab drawn and lamp colour non-zero |
| 2 | `cabDepth`: cab opaque geometry, depth only | cab meshes | `aoDepth` | cab drawn and ambient occlusion on |
| 3 | `ssao`, `ssaoBlurH`, `ssaoBlurV` | `aoDepth` | `aoA` → `aoB` → `aoA` | as 2 |
| 4 | `main`: opaque, then transparent | surface arrays, decals, `cabShadow`, `aoA` | `hdrMSAA`/`depthMSAA`, resolved to `hdrResolve`/`depthResolve` | always |
| 5 | `motionBlur` | `hdrResolve`, `depthResolve` | `hdrBlurred` | motion blur on and no camera cut |
| 6 | `bloomDown0`…`bloomDown5` | scene colour, then each level | `bloom0`…`bloom5` | always |
| 7 | `exposure` | `bloom4`, last frame's luminance | this frame's luminance | always |
| 8 | `bloomUp4`…`bloomUp0`, additive | `bloom[i+1]` | `bloom[i]` | always |
| 9 | `composite`, with MetalFX and `present` when upscaling | scene colour, `bloom0`, luminance | the target | always |

Inside `main` the cab's opaque submeshes go before the world's, so that the world hidden behind the desk and
shell fails the depth test early; both write depth and cull back faces (counter-clockwise is front). The
transparent part tests depth without writing it and culls nothing: world glass, which is the panes of the
other trains' windows and doors, the glare sprites with additive blending, and last the cab's glazing. World
fragments write alpha 1 and cab fragments 0, and glass and sprites keep the destination alpha, so the
resolved image carries a world/cab mask for motion blur.

| Texture | Format | Size | Notes |
| --- | --- | --- | --- |
| `hdrMSAA`, `depthMSAA` | `rgba16Float`, `depth32Float`, 4 samples | internal | memoryless: never leave tile memory |
| `hdrResolve`, `depthResolve` | `rgba16Float`, `depth32Float` | internal | depth resolves sample 0 |
| `hdrBlurred` | `rgba16Float` | internal | motion blur output |
| `bloom0`…`bloom5` | `rg11b10Float` | ½ down to 1⁄64, at least 2×2 | |
| `aoDepth`, `aoA`, `aoB` | `depth32Float`, `r8Unorm` | ½ internal | |
| `cabShadow` | `depth32Float` | 2048² | made once |
| `luminanceA`, `luminanceB` | `r16Float` | 1×1 | ping-ponged; made once |
| `surfaceAlbedo`, `surfaceNormal` | `rgba8Unorm_srgb`, `rgba8Unorm` arrays, a slice per layer | 1024², 11 mips | baked once |

`ensureTargets` rebuilds the size-dependent textures when the internal size changes and forgets the previous
view-projection, so the first frame at a new size is not blurred.

**Frames in flight.** `render` waits on a semaphore of three before encoding (blocking the main thread if the
GPU falls three frames behind), and the completion handler signals it, so each of the three `FrameArena`s is
idle when its turn comes round. An arena is a 6 MiB shared buffer, bump-allocated at 256-byte alignment and
reset each frame, holding the `FrameUniforms`, the light list, the material table, the sprites and each draw's
`DrawUniforms` and `InstanceData`; if it fills, the remaining draws are skipped. Fullscreen passes take their
`PostUniforms` (four `float4`s) through `setFragmentBytes`. `lastDrawCount` and `lastTriangleCount` keep the
last frame's totals for `--capture` to print.

## Geometry, batches and draws

`Vertex` in [`Engine/MeshBuilder.swift`](../Cabine/Engine/MeshBuilder.swift) is 40 bytes, interleaved,
described to Metal in `Renderer.init` (which checks the stride) and read as `VertexIn` in `Shaders.metal`:

| Offset | Field | Format | Meaning |
| --- | --- | --- | --- |
| 0 | position | `float3` | local space |
| 12 | normal | `float3` | |
| 24 | uv | `float2` | metres for surface layers, 0…1 across decals |
| 32 | colour | `uchar4Normalized` | rgb: albedo tint; a: baked ambient occlusion |
| 36 | material, aux | `ushort2` | index into the material table; `aux` is written but no shader reads it |

`MeshBuilder.build()` splits a mesh into submeshes by `BatchKey`, a decal texture (`TextureID`, −1 for none)
and a `PassKind`, and `Renderer.makeMesh(_:label:)` uploads it to a `GPUMesh` with shared vertex and 32-bit
index buffers. Each submesh of each `DrawItem` is one indexed draw, with its texture bound at `TEXTURE_DECAL`
(a 1×1 white texture when there is none). The main pass draws `.opaque` submeshes and the transparent part
`.transparent` ones; `.additive` exists in the enum but nothing draws it.

A `DrawItem` carries what varies per draw: the model matrix (local to camera-relative world), the space, up to
16 indices into the frame's light list, a local ambient, a `tint` and a `highlight`. The tint multiplies
albedo and emissive and its alpha multiplies emissive alone, which is how one lamp mesh shows warm head lamps
and dim red tail lamps; the highlight is the warm rim glow on the cab control under the pointer.

`DrawItem.instances` draws a mesh once for each `InstanceData`, a model matrix, a tint and a highlight of
its own, in one call; the item's own matrix and tint are then ignored. The people on the platforms are drawn
this way ([world.md](world.md#people)). A figure is made of a dozen parts, each of them one white mesh, and
`FigureKit.draws` makes one `DrawItem` for each part, with an instance for every figure that stands on the
same chunk of platform: placed afresh each frame from that figure's pose, and tinted with its coat, its
trousers, its skin or its hair. The crowd of a platform is at most a dozen draws for each of its chunks,
however many people it holds, lit by that chunk's lights. The people inside another train are drawn the same
way, a batch for each of its cars. So are the door leaves of the other trains: `Game.addTraffic` makes two
`DrawItem`s for a car, one for the leaves of its right-hand side and one for those of its left, with six
instances each, slid apart on the platform side as the doors open.

The cab is one static mesh plus a `DrawItem` for each `CabNode`, drawn with `cabToCamera * node.transform`:
the moving parts (lever, knobs, needles, buttons), the three displays, and the mesh of the three dials. A
node that belongs to the form of the instruments not in use, the instrument display or the dials with their
needles, is left out.

## Materials

`MaterialLibrary` in [`Engine/RenderScene.swift`](../Cabine/Engine/RenderScene.swift) is one table of
`GPUMaterial`s shared by the world, the cab and the rolling stock (`world.materials`). Vertices refer to
entries by index and the table is copied to the GPU every frame, so `setEmissive(_:_:)` and `setColor(_:_:)`
restyle geometry without rebuilding it: signal lenses, cab lamps, button lights, instrument lighting and
display brightness all work this way.

| Field | Holds |
| --- | --- |
| `baseColor` | rgb: linear albedo multiplier; a: opacity (glass only) |
| `emissive` | rgb: linear radiance |
| `params` | x: roughness, absolute when untextured and a multiplier on the layer's own when a layer is set; y: metallic; z: surface layer, −1 for none; w: UV scale, by default `1 / layer.size` |
| `params2` | x: flags; y: normal strength; z: the `extra` argument, which `fragmentGlass` uses as the pane's dirt amount (the header calls it clear-coat, which no shader implements); w: unused |

| Flag (`MATERIAL_FLAG_…`) | Effect |
| --- | --- |
| `DECAL_ALBEDO` | albedo × the decal texture's colour |
| `DECAL_EMISSIVE` | emissive × the decal texture's colour: lit dials, annunciator lamps, screens, lit signs |
| `DECAL_ALPHA` | discard where the decal's alpha is below 0.5 |
| `UNLIT` | output emissive only (still fogged in world space) |
| `TWO_SIDED` | flip the normal on back faces; the opaque pass culls back faces, so it shows no effect there |
| `GLASS` | set on the glass materials of the cab and of the other trains' panes but read by no shader: glass shading comes from the `.transparent` pass |

`DECAL_ALPHA`, `UNLIT` and `TWO_SIDED` have no users at present. Decals are sampled at the mesh UVs, clamped;
surface layers at UV × `params.w`, repeating; both trilinear with 8× anisotropy.

## Surface layers

`SurfaceLayer` lists sixteen procedural surfaces. At launch `Renderer.init` creates two 1024² texture arrays
with a slice per layer and full mip chains, renders every slice with `fragmentBake` from
[`Engine/SurfaceBake.metal`](../Cabine/Engine/SurfaceBake.metal) and builds the mips with a blit. Each layer
is a function returning a `SurfaceSample` (albedo, height in metres, roughness, occlusion, alpha), built from
tileable value noise (`vnoise`, `fbm`) and cellular noise (`worley`) whose periods match the tile. The bake
supersamples 2×2 and takes normals from height differences one texel apart, scaled by the layer's size. The
albedo array stores rgb and alpha, the normal array the normal's xy (biased to 0…1), roughness and occlusion.

| # | Case | Repeat | Surface |
| --- | --- | --- | --- |
| 0 | `tunnel` | 4 m | tunnel masonry, sooty and stained |
| 1 | `tile` | 1.2 m | glazed bevelled wall tile, 150 × 75 mm in running bond |
| 2 | `platform` | 2 m | platform asphalt with fine aggregate and worn, slightly polished paths |
| 3 | `ballast` | 1.5 m | track ballast |
| 4 | `concrete` | 2 m | cast concrete |
| 5 | `rust` | 1 m | weathered, rusty steel |
| 6 | `brushed` | 0.25 m | brushed metal, grain along u |
| 7 | `plastic` | 0.08 m | moulded plastic with a fine leather-like grain |
| 8 | `rubber` | 0.2 m | studded rubber flooring |
| 9 | `paint` | 0.5 m | sprayed paint with a faint orange-peel texture |
| 10 | `glassDirt` | 1 m | dirt mask for glass: smears, dust specks and dried runs |
| 11 | `perforated` | 0.08 m | perforated panel |
| 12 | `knurl` | 0.02 m | diamond knurling |
| 13 | `hazard` | 0.6 m | yellow and black hazard stripes |
| 14 | `tactile` | 0.4 m | tactile warning studs |
| 15 | `noise` | 1 m | neutral mottled noise for miscellaneous grime |

A layered material multiplies its albedo and occlusion by the layer's, scales the layer's roughness by its
own, and tilts its normal by the layer's xy times `normalStrength`. `perturbNormal` builds the tangent frame
from screen-space derivatives, so meshes store no tangents. With the default UV scale of `1 / size`, UVs in
metres show each surface at its real size, and because world chunks measure v from a multiple of 12 m
(`ChunkContext.vBase`), which every repeat divides, textures run on across chunk boundaries.

## Lighting

`fragmentMain` in [`Engine/Shaders.metal`](../Cabine/Engine/Shaders.metal) shades with a Lambert diffuse and a
GGX lobe (`D_GGX`, `V_SmithGGX`, `F_Schlick`; `f0` is 0.04 for dielectrics, the albedo for metals). Roughness
is squared into GGX alpha (at least 0.0015) and widened by the screen-space variance of the geometric normal,
which stops highlights sparkling on fine curved parts.

**Lights.** Point and spot lights fall off with the inverse square, times a smooth window that ends at
`range`; a spot's beam (`spotProfile`) is a hot spot `t^exponent` over a faint flood `flood·t²`. A line light
is an isotropic tube: its diffuse term is the exact irradiance of the segment clipped to the surface's upper
hemisphere, and its specular term uses a representative point (the point of the tube nearest the reflection
ray, widened by the source radius, energy-normalised). Tunnel and passage lamps, signals and the red lamps on
the buffer stops are points, station luminaires are line lights, and only headlights are spots. A `WorldLight`
records the chainage interval it can reach (`sMin`…`sMax`). Once the world is built, `World.assignLights()`
gives each chunk the 16 (`MAX_DRAW_LIGHTS`) overlapping lights that score highest (power over distance, line
lights counting four times), and a draw evaluates only its own list. Moving lights go in
`RenderScene.dynamicLights` instead: at most 8 (`MAX_DYNAMIC_LIGHTS`), applied to every draw. A signal changes
aspect, or goes dark behind its lit cross when it is cancelled, by moving its light to the lit lens or to
the cross, recolouring it and setting the emissive of its lens and cross materials (`World.applySignals`).

**World surfaces** then add their draw's `ambient`, a bounce term each chunk takes from `World.ambient(at:)`
(bright and tinted under station vaults, fading quickly into the tunnels), and are darkened further where
occlusion is low. Exponential fog (`fogColor.a` is the density per metre) blends them towards the fog colour,
which is also the clear colour. The cab is never fogged.

**The cab** receives outside light only through its windows. `CabLighting.portals` gives each opening as a
rectangle in cab space with an edge softness; `portalVisibility` tests the segment from the fragment to each
exterior or dynamic light (for a tube, its nearest point) against them and keeps the best, with a penumbra
that widens with distance behind the opening. The ceiling lamp is a spot in cab space (`CabFrame.lampPosition`
aimed at `CabFrame.lampTarget`, cone 40° to 62°) with a 2048² shadow map rendered each frame (5 cm to 6 m,
depth bias 1.5, slope 2.5) and read with nine comparison taps. `Cab.lampColor` includes the
instrument-lighting wash, so that pass runs whenever panel lighting is on. Ambient light is a hemisphere term
favouring surfaces that face forwards and up, towards the windows, from `CabLighting.ambient` (the world
ambient at the train) plus a faint `fill`; glossy surfaces reflect `cabEnvironment`, a procedural surround
bright towards the windows. Occlusion (baked, layer and screen-space) scales ambient and reflections fully and
window light by half.

**Glass.** `.transparent` submeshes use `fragmentGlass`, which writes premultiplied colour: rgb is the light
the pane adds (a Fresnel-weighted reflection of `cabEnvironment`, light scattered by dirt, emissive) and alpha
how much of the background it hides (`baseColor.a` plus Fresnel plus dirt). Dirt is the `glassDirt` layer,
read by its index (10), times the material's `extra`: 1.0 on the windscreen, 0.7 on the side windows, 0.12 on
the glass of the dials and displays, 0.25 on the panes of the other trains. Dynamic lights scatter through
it with a forward-scattering phase, so a dirty windscreen glows most when looking towards a lamp, such as an
approaching train's headlights.

**Glare sprites** (`SpriteInstance`: camera-relative position and radius, radiance, and a minimum size in
pixels) keep distant lamps at least that wide while dimming them to conserve their energy, fade with the fog,
and are drawn as a Gaussian core with a faint halo.

## Post-processing

**Ambient occlusion**, cab only. `fragmentSSAO` in
[`Engine/PostShaders.metal`](../Cabine/Engine/PostShaders.metal) works on the half-resolution cab depth: 14
spiral taps within `ssaoRadius`, normals rebuilt from neighbouring depths, a per-pixel rotation from
interleaved gradient noise, then a depth-aware blur, horizontal and vertical. When it is off, or the cab is
hidden, a white texture stands in.

**Motion blur**, camera only. The world is static and the cab moves with the camera, so each world pixel is
reprojected from its depth with the previous view-projection, offset by the camera's movement since. The
vector is scaled by `shutter`, capped at 0.045 of the screen and sampled with 10 jittered taps that accept
only world pixels, so the cab stays sharp. A camera cut skips the pass.

**Bloom.** Six 13-tap downsamples take the scene to 1⁄64 size, the first using a Karis average to stop single
hot pixels flickering; five tent-filtered upsamples then add each level into the next larger one. The
composite adds `bloom0` × `bloomStrength / 6`.

**Eye adaptation.** `fragmentExposure` takes the log-average luminance of a 9 × 7 grid over the upper centre
of the frame, where the windscreen is, from `bloom4` before the upsamples add to it. It clamps that to
`minLuminance`…`maxLuminance` and eases towards it at 2.2 per second when brightening and 0.9 when darkening,
snapping on the first frame and after a cut. Exposure is `exposureKey × adapted^(−adaptation)`, so with
`adaptation` at 0.5 a bright station still looks brighter than a tunnel, only less so.

**Composite.** Exposure and bloom, vignette, the fitted ACES curve (`RRTAndODTFit` between the ACES input and
output matrices), saturation, fade and sRGB encoding, then grain (weaker in bright areas) and a ±1/255 dither.
The drawable is `bgra8Unorm` on a layer with an sRGB colour space, and the shader writes encoded values.

| `PostSettings` field | Default | Effect |
| --- | --- | --- |
| `exposureKey` | 0.27 | overall exposure |
| `adaptation` | 0.5 | 0 keeps a fixed exposure, 1 brings every scene to the same brightness |
| `minLuminance`, `maxLuminance` | 0.004, 8 | limits of the adapted luminance |
| `bloomStrength` | 0.085 | bloom added in the composite |
| `vignette`, `grain` | 0.28, 0.012 | darkening towards the corners; film grain |
| `fade`, `saturation` | 1, 1 | 0 is black or grey, 1 normal |
| `motionBlur`, `shutter` | on, 0.5 | camera motion blur and the fraction of a frame it covers |
| `sharpUpscaling` | on | MetalFX upscaling below the output resolution |
| `ambientOcclusion`, `ssaoRadius`, `ssaoIntensity` | on, 0.05 m, 0.75 | cab ambient occlusion |

Only `motionBlur`, `ambientOcclusion` and `bloomStrength` follow the settings, and the capture flags
`--no-blur` and `--no-fx` turn off motion blur and MetalFX; the other fields keep their defaults.

## Resolution, MetalFX and settings

The renderer works at `RenderScene.renderScale` times the output size, clamped to 0.25…1, rounded to even and
at least 64 pixels each way. `AppModel.renderScale(forDrawablePixels:)` in
[`App/AppModel.swift`](../Cabine/App/AppModel.swift) supplies it: the Rendering resolution setting (50, 67, 75
or 100 %) or, on Automatic, enough to shade about 3.9 million pixels (2.1 million when the system asks apps to
economise), kept between 50 % and 100 %. Below output size, with `sharpUpscaling` on, a device that supports
it and a target in the renderer's output format, the composite renders into an intermediate texture, a MetalFX
spatial scaler upscales it (perceptual colour processing; its input is the tone-mapped, sRGB-encoded image)
and a copy pass writes it to the target. The scaler is built once the sizes have held for ten frames. Until
then, as during a live resize, the composite samples the small image bilinearly straight into the target.

| Setting (Settings ▸ Graphics) | Effect |
| --- | --- |
| Rendering resolution | the render scale above |
| Motion blur | `post.motionBlur`; forced off by Reduce Motion and by reduced resource usage |
| Ambient occlusion in the cab | `post.ambientOcclusion`, which skips passes 2 and 3; forced off by reduced resource usage |
| Light bloom, 0 to 2 | multiplies `bloomStrength` |

`AppModel.applySettings()` applies these when `UserDefaults` change and when the root view reports a change in
Reduce Motion or in `systemPrefersReducedResourceUsage`. `Game.reduceMotion`, set by Reduce Motion or by
turning off General ▸ Cab movement, removes cab sway, the glance into curves, the speed shake and the sweep
of the view towards a display. It leaves motion blur alone: that has its own setting, which
`applySettings()` already turns off under Reduce Motion, so turning off Cab movement does not turn it off.
`GameMetalView` asks for the screen's maximum frame rate while driving and at most 30 fps behind the panels,
and stops drawing while its window is occluded.

## Printed artwork

`Canvas` in [`Engine/TextureFactory.swift`](../Cabine/Engine/TextureFactory.swift) wraps an 8-bit sRGB bitmap
context with a top-left origin, y down, in pixels: fills, strokes, circles, arcs (clockwise from +x),
gradients and one-line `text` placed by the centre of its capitals, with alignment, tracking, rotation and a
`maxWidth` that condenses it to fit. `TextureFactory.make(width:height:scale:mipmapped:label:draw:)` runs a
drawing into a new `rgba8Unorm_srgb` texture (shared storage, mipmapped by default with a blit); a `scale`
above 1 adds pixels per drawing unit, so artwork sharpens without being redrawn. `update(_:scale:draw:)`
redraws an existing texture. The three desk displays are made once by `CabArt.makeScreen`, all at scale 2:
the technical and service displays, 648 × 396 units, which `Cab` redraws from `CabPages` at most every 0.1 s
each, and the instrument display, 920 × 256 units, which it redraws from `CabDash` at most every 0.08 s while
the instruments are set to it. `Cab.redrawDisplay` draws one display in a frame at the most: of those with
something new to show, the one that has waited longest. The plate with the number of the leading car is
redrawn the same way when the set changes (`Cab.showCarNumber`).
`Canvas.image(width:height:scale:draw:)` returns a `CGImage` instead, which `--pages` writes to PNG. Geometry
can use a texture once `Renderer.registerTexture(_:)` has given it a `TextureID`. `releaseTexture(_:)` lets one
go and keeps its number for the next texture registered, which is how the world sheds the name plates and
signal plates of the stretch the train has left ([world.md](world.md#chunks)).

[`Cab/CabArt.swift`](../Cabine/Cab/CabArt.swift) draws the desk's printed parts in DIN Alternate and DIN
Condensed: the faces of the three dials, which are kept for when the instruments are set to them (the
speedometer, 1024², 0 to 100 km/h over 270°, red from 70 km/h; the CP/CF pressure face, 0 to 10 bar, green
from 7 to 9, and the ammeter face, ±1000 A over ±120°, FREIN and TRACTION, both 512² at scale 2); the
annunciator legends (`annunciatorStrip`, black on white, coloured by each lamp's emissive); engraved
faceplates (`faceplate`: `PlateItem`s placed in metres from the plate centre, drawn at 2600 px/m, text sized
by cap height on the basis that DIN capitals are about 0.71 em); the plate for the number of the leading car
(`carNumberTexture`, 0.19 × 0.05 m at 3200 px/m, whose texture is kept so that it can be lettered again);
the emergency-stop collar; and blank display textures. `GaugeScale` gives the dial angles (clockwise from
12 o'clock) to both the artwork and the needle animation. [`Cab/CabDash.swift`](../Cabine/Cab/CabDash.swift)
draws the instrument display in DIN Alternate and Avenir Next, in a space of 2 000 units to the metre of its
glass ([train-systems.md](train-systems.md#desk-instruments-and-lamps)). Signs, posters and lineside boards
are drawn the same way, in `World/Signage.swift` and `World/Adverts.swift`.

## MeshBuilder

[`Engine/MeshBuilder.swift`](../Cabine/Engine/MeshBuilder.swift) accumulates vertices and one index list per
batch.

- **State.** `material`, `color` (`packColor` or `packShade(_:ao:)`: rgb tint, alpha baked occlusion) and
  `aux` are stamped on each new vertex; `setBatch(texture:pass:)` picks the submesh.
  `with(material:color:texture:pass:_:)` sets any of them for a closure, then restores them.
- **Transform stack.** `push(_:)`, `pop()` and `transformed(_:_:)` compose parent × child; normals use the
  inverse transpose, and a mirroring transform reverses the winding by itself.
- **Flat pieces.** `quad` (counter-clockwise from the front), `quadMetric` (UVs in metres),
  `decal(origin:right:up:uvMin:uvMax:)` (the texture's top-left at the rectangle's top-left), `fan`, `disc`
  (an annulus with `innerRadius`; `uvFit` stretches a texture across it, as on the gauge faces) and
  `box(center:size:bevel:uvScale:)` with optional smooth-shaded chamfers.
- **Profiles.** A `Profile` is a 2D outline, open or closed, with optional per-segment materials and per-point
  colours. Its layout has an arc-length u and shares a vertex between neighbouring segments when the cosine
  between their normals is at least `smoothCos` (0.75 by default) and the material is the same: −1 smooths
  every joint, anything above 1 makes every joint sharp.
- **Sweeps.** `sweep(_:frames:capStart:capEnd:uScale:)` carries a profile through `SweepFrame`s (origin,
  right, up, v, scale). Seen along the direction of travel the surface faces to the right of the profile, so a
  counter-clockwise outline makes a solid and a clockwise one an interior such as a tunnel lining; caps
  (closed profiles only) are ear-clipped. `sweepStraight` runs along local −Z; `tube` follows a polyline,
  carrying its up vector along so it does not twist.
- **Lathe.** `lathe(_:segments:startAngle:endAngle:uRepeat:)` turns a (radius, height) profile about local Y,
  traced bottom, outside, top for outward normals; `cylinder` (also between two points), `sphere`, `capsule`
  and `torus` use it.
- **Extrusion.** `extrude(_:height:bevel:capTop:capBottom:topUV:topMaterial:topTexture:smoothCos:)` raises a
  counter-clockwise XY outline (`MeshBuilder.roundedRect`, `MeshBuilder.circle`) from z = 0 to `height`, with
  a chamfer and a top face that can take its own material and texture with `.metric` or `.fit` UVs. The
  faceplates and the emergency-stop collar are made this way.
- **Triangulation and output.** `triangulate(_:)` ear-clips a simple polygon, keeping its orientation, and
  falls back to a fan on degenerate input. `build()` returns the `MeshData`. `append(_:)` stamps another
  builder's geometry under the current transform; nothing calls it at present.

The cab puts its fixed parts in one builder and each moving part in its own, uploaded as a node that `Cab`
animates. From `CabBuilder.roundButton` in `Cab/CabModel.swift`:

```swift
let frame = CabFrame.desk * Mat4.translation(p.x, p.y, 0.0024)
mb.material = m.chrome                                   // fixed ring, part of the static cab mesh
var ring = Profile([Vec2(radius + 0.007, 0), Vec2(radius + 0.007, 0.006), Vec2(radius + 0.004, 0.009),
                    Vec2(radius + 0.001, 0.009), Vec2(radius + 0.001, 0.002)])
ring.smoothCos = 0.6
mb.transformed(alongZ(frame)) { mb.lathe(ring, segments: 36) }    // lathe axis onto the frame's z

let cap = library.add(color: color, roughness: 0.38)     // its own material, so it can light up
m.buttonCaps[id] = cap
let nb = MeshBuilder()                                   // the moving cap
nb.material = cap
var dome = Profile([Vec2(radius, 0.002), Vec2(radius, 0.011), Vec2(radius * 0.86, 0.0145),
                    Vec2(radius * 0.5, 0.0165), Vec2(0, 0.017)])
dome.smoothCos = 0.3
nb.transformed(Mat4.rotationX(.pi / 2)) { nb.lathe(dome, segments: 32) }
let node = addNode(nb, base: frame, motion: .translateZ, control: id, label: "button\(id.rawValue)")
```

Textured pieces are emitted inside `with(material:texture:)`, as the signal identification plates in
`World/Lineside.swift` are:
`mb.with(material: p.decalMatte, texture: signage.signalPlate(spec.name)) { mb.decal(…) }`.

## ShaderTypes.h

[`Engine/ShaderTypes.h`](../Cabine/Engine/ShaderTypes.h) is included by the Metal files and is also the
target's Swift bridging header (`SWIFT_OBJC_BRIDGING_HEADER`), so the GPU structures (`GPULight`,
`GPUMaterial`, `InstanceData`, `DrawUniforms`, `FrameUniforms`, `PostUniforms`), binding slots, light types,
flags, spaces and limits (`MAX_DRAW_LIGHTS` 16, `MAX_DYNAMIC_LIGHTS` 8, `MAX_PORTALS` 6) are defined once for
both sides. Swift sees its fixed-size arrays as tuples, hence the `withUnsafeMutableBytes` blocks in
`Renderer`. Three things are kept in step by hand: `Vertex` with the vertex descriptor and `VertexIn`;
`SpriteInstance`, declared in both `RenderScene.swift` and `Shaders.metal`; and the meaning of each
`PostUniforms` component, noted above each post shader. `FrameUniforms.timeParams` and `postParams` are filled
but unread, and `cabDomePos` and `cabDomeColor` are neither filled nor read.

## Changing it

- **A material.** Call `MaterialLibrary.add` beside its neighbours (`World.makePalette`,
  `CabBuilder.makeMaterials`, the rolling-stock paints) and set `mb.material` before emitting. Anything that
  lights up or changes colour at run time needs a material of its own for `setEmissive` or `setColor`.
- **A surface layer.** Add a `SurfaceLayer` case with its repeat in metres (a divisor of 12 m keeps world
  textures continuous), a `layer…(float2 uv)` function in `SurfaceBake.metal` using the tileable noise with
  matching periods, and a `case` with the same number in `sampleLayer`: an index without one falls through to
  `default`, the noise layer. Append rather than renumber, since `fragmentGlass` reads `glassDirt` as
  layer 10. Each layer costs about 10.7 MiB (a 1024² RGBA8 slice with mips in each array).
- **Artwork.** Draw it with `TextureFactory.make` or a `CabArt` or `Signage` helper, register the texture and
  emit the geometry inside `with(material:texture:)` with a `DECAL_ALBEDO` or `DECAL_EMISSIVE` material. Each
  distinct texture is a separate submesh, so a separate draw. Stand printed faces slightly proud of whatever
  is behind them, as the gauge faces do, or the two fight for the depth buffer.
- **A light.** Call `World.addLight` with `sMin` and `sMax` covering its reach, before `World.init` calls
  `assignLights`; with 16 per chunk, a weak light can lose its place where many overlap. Moving lights go into
  `scene.dynamicLights` in `buildScene`, eight at most.
- **Geometry.** World pieces go into the chunk's builder (`ChunkContext.mb`), relative to the chunk's origin,
  with `placement(_:)` and `sweepFrame(_:)` for frames that follow the track and UVs in metres; cab pieces go
  into `CabBuilder`, moving parts into their own builder passed to `addNode`. Glass needs
  `pass: .transparent`; `.additive` geometry would not be drawn. Many copies of one mesh that are placed
  afresh every frame, as the parts of the figures are, go in one `DrawItem` with `instances`.
- **A post effect.** Write a fragment function on `vertexFullscreen` in `PostShaders.metal` reading
  `PostUniforms` at `BUFFER_DRAW` (and `FrameUniforms` at `BUFFER_FRAME` for the camera), make its pipeline
  with the `pipeline(...)` helper in `Renderer.init`, put any intermediate texture in `Targets`
  (`ensureTargets`) so it follows the internal size, and call `fullscreen(...)` from `render`: before the
  bloom chain for HDR scene colour, or inside `fragmentComposite` for the display image. A user switch needs a
  `PostSettings` field, a `SettingsKey`, a control in `GraphicsSettings` and a line in
  `AppModel.applySettings()`.
- **A shared structure.** Edit `ShaderTypes.h` only. The Xcode project uses a file-system-synchronised group,
  so new `.swift` and `.metal` files under `Cabine/` are built without editing the project.
- **Checking.** `--capture` renders offscreen to a PNG and prints the draws, triangles and time per frame;
  `--no-blur`, `--no-fx`, `--scale` and `--no-cab` isolate parts of the pipeline. See
  [developer-tools.md](developer-tools.md).

## File map

| File | What it holds |
| --- | --- |
| [`Engine/Renderer.swift`](../Cabine/Engine/Renderer.swift) | `Renderer`: pipelines, depth states, render targets, `FrameArena`, the frame's passes, the MetalFX scaler, the texture registry, the surface bake |
| [`Engine/RenderScene.swift`](../Cabine/Engine/RenderScene.swift) | `RenderScene` and its parts (`RenderCamera`, `DrawItem`, `SpriteInstance`, `CabLighting`, `PostSettings`), `WorldLight`, `MaterialLibrary`, `SurfaceLayer`, `GPUMesh` |
| [`Engine/ShaderTypes.h`](../Cabine/Engine/ShaderTypes.h) | Structures and constants shared by Swift and Metal; the Swift bridging header |
| [`Engine/Shaders.metal`](../Cabine/Engine/Shaders.metal) | Vertex stages (main, depth, shadow), BRDF and lights, window portals, the cab lamp's shadow, `fragmentMain`, `fragmentGlass`, glare sprites |
| [`Engine/PostShaders.metal`](../Cabine/Engine/PostShaders.metal) | Fullscreen triangle, SSAO and its blur, motion blur, bloom, exposure, composite, copy |
| [`Engine/SurfaceBake.metal`](../Cabine/Engine/SurfaceBake.metal) | The sixteen procedural surface layers and `fragmentBake` |
| [`Engine/MeshBuilder.swift`](../Cabine/Engine/MeshBuilder.swift) | `Vertex`, `PassKind`, `BatchKey`, `Submesh`, `MeshData`, `Profile`, `SweepFrame`, `MeshBuilder` |
| [`Engine/TextureFactory.swift`](../Cabine/Engine/TextureFactory.swift) | `Canvas` drawing helpers and `TextureFactory` |
| [`Engine/Math.swift`](../Cabine/Engine/Math.swift) | Vector and matrix types, projections, `alignY`, `rigidInverse`, colour helpers (`srgb`, `colorTemperature`, `lightTint`), `SeededRandom`, `Spring` |
| [`Cab/CabArt.swift`](../Cabine/Cab/CabArt.swift) | Gauge faces and `GaugeScale`, annunciator legends, faceplates (`PlateItem`), the car-number plate, the emergency-stop collar, display textures |
| [`Cab/CabDash.swift`](../Cabine/Cab/CabDash.swift) | The drawing of the instrument display |
| [`World/People.swift`](../Cabine/World/People.swift) | `FigureKit`: the meshes of a figure's parts and the instanced draws of a crowd |
| [`World/Crowd.swift`](../Cabine/World/Crowd.swift) | `Crowd.draw`: the people in sight, batched by the chunk of platform they stand on |
| [`World/Riders.swift`](../Cabine/World/Riders.swift) | `Riders.draw`: the people inside the other trains, batched by car |
| [`World/RollingStock.swift`](../Cabine/World/RollingStock.swift) | The other trains' car meshes, with their glass panes, and the door leaves that `Game.addTraffic` instances |
| [`Sim/Game.swift`](../Cabine/Sim/Game.swift) | `buildScene` and `addTraffic`: each frame's `RenderScene` |
| [`UI/GameSurface.swift`](../Cabine/UI/GameSurface.swift) | `GameMetalView`: the MTKView, its drawable format and frame rate, and the per-frame call into the game and the renderer |
| [`App/AppModel.swift`](../Cabine/App/AppModel.swift) | `applySettings` and `renderScale(forDrawablePixels:)`: settings and system state to `PostSettings` and render scale |
| [`UI/SettingsView.swift`](../Cabine/UI/SettingsView.swift) | `GraphicsSettings`, the Graphics pane |

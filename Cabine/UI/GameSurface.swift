//
//  GameSurface.swift
//  Cabine
//
//  The Metal view that shows the cab, hosted in SwiftUI. It drives the frame loop and turns pointer,
//  keyboard, trackpad and game-controller input into game actions.
//

import SwiftUI
import MetalKit
import GameController

struct GameSurface: NSViewRepresentable {
    let model: AppModel

    func makeNSView(context: Context) -> GameMetalView {
        GameMetalView(model: model)
    }

    func updateNSView(_ view: GameMetalView, context: Context) {}
}

/// Keyboard layout for driving. The same keys are listed in the Drive menu and in Help.
enum KeyBindings {
    static func action(for event: NSEvent) -> GameAction? {
        if !event.modifierFlags.intersection([.command, .control, .option]).isEmpty { return nil }
        switch event.keyCode {
        case 126: return .notchUp           // up arrow
        case 125: return .notchDown         // down arrow
        case 123: return .openDoorsLeft     // left arrow
        case 124: return .openDoorsRight    // right arrow
        case 51: return .emergencyBrake     // delete
        case 49: return .vigilance          // space
        // The first three keys of the figure row, wherever the layout puts the figures themselves.
        case 18: return .viewTechnical
        case 19: return .viewInstruments
        case 20: return .viewService
        default: break
        }
        let shift = event.modifierFlags.contains(.shift)
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "t": return shift ? .technicalPagePrevious : .technicalPageNext
        case "y": return shift ? .servicePagePrevious : .servicePageNext
        case "w": return .notchUp
        case "s": return .notchDown
        case "n": return .neutral
        case "b": return .emergencyBrake
        case "h": return .horn
        case "d": return .depart
        case "q": return .openDoorsLeft
        case "e": return .openDoorsRight
        case "c": return .closeDoors
        case "p": return .cycleMode
        case "l": return .toggleHeadlights
        case "k": return .toggleCabLight
        case "i": return .cyclePanelLight
        case "]": return .reverserForward
        case "[": return .reverserBackward
        case "r": return .resetView
        case "g": return .radioCall
        case "a": return .radioAcknowledge
        case "u": return .radioEmergency
        case "m": return .serviceSwitch
        case "j": return .closeBreakers
        case "x": return .toggleLoadShedding
        default: return nil
        }
    }
}

final class GameMetalView: MTKView {
    private let model: AppModel
    private var renderer: Renderer?
    private var lastFrameTime: CFTimeInterval = 0
    private var trackingArea: NSTrackingArea?
    private var lookDragging = false
    private var lastDragLocation: CGPoint?
    private var lastPhase = AppPhase.loading
    private var scrollAccumulator: CGFloat = 0
    private var heldKeys: [UInt16: GameAction] = [:]
    private var controller = ControllerInput()
    private var observers: [NotificationCenter.ObservationToken] = []
    private var startedLoading = false

    init(model: AppModel) {
        self.model = model
        super.init(frame: .zero, device: MTLCreateSystemDefaultDevice())
        colorPixelFormat = .bgra8Unorm
        depthStencilPixelFormat = .invalid
        framebufferOnly = true
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        autoResizeDrawable = true
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    isolated deinit {
        for token in observers { NotificationCenter.default.removeObserver(token) }
    }

    // MARK: Setup

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        (layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        preferredFramesPerSecond = window.screen?.maximumFramesPerSecond ?? 60
        window.makeFirstResponder(self)

        // Stop drawing while the window is hidden, which stops the game, so silence it too; pause the service when
        // the app goes to the background.
        observers.append(NotificationCenter.default.addObserver(of: window, for: .didChangeOcclusionState) { [weak self] message in
            guard let self else { return }
            let visible = message.window.occlusionState.contains(.visible)
            self.isPaused = !visible
            self.model.audio?.isHidden = !visible
            if !visible, self.model.pauseInBackground {
                self.releaseAllKeys()
                self.model.pause()
            }
        })
        observers.append(NotificationCenter.default.addObserver(of: NSApplication.shared, for: .didResignActive) { [weak self] _ in
            guard let self, self.model.pauseInBackground else { return }
            self.releaseAllKeys()
            self.model.pause()
        })

        if !startedLoading {
            startedLoading = true
            // Let the window appear before the world is generated.
            Task { @MainActor [weak self] in
                await Task.yield()
                self?.load()
            }
        }
    }

    private func load() {
        guard let device else {
            model.fail(String(localized: "This Mac does not have a Metal-capable graphics processor."))
            return
        }
        do {
            let renderer = try Renderer(device: device, outputFormat: colorPixelFormat)
            self.renderer = renderer
            model.attach(Game(renderer: renderer, line: model.lineID))
        } catch {
            model.fail(String(localized: "The renderer could not be started (\(String(describing: error)))."))
        }
    }

    // MARK: Frame loop

    override func draw(_ dirtyRect: NSRect) {
        guard let renderer, let game = model.game, let drawable = currentDrawable else { return }
        let now = CACurrentMediaTime()
        let dt = lastFrameTime > 0 ? min(now - lastFrameTime, 0.25) : 1.0 / 60.0
        lastFrameTime = now

        // Give the keyboard to the cab whenever a service starts or resumes.
        if model.phase != lastPhase {
            lastPhase = model.phase
            if model.phase == .driving, window?.firstResponder !== self { window?.makeFirstResponder(self) }
            if model.phase != .driving { releaseAllKeys() }
            // Full frame rate while driving; an easy pace behind the panels saves energy.
            let full = window?.screen?.maximumFramesPerSecond ?? 60
            preferredFramesPerSecond = model.phase == .driving ? full : min(30, full)
        }
        controller.poll(model: model, game: game, dt: dt)
        game.renderScale = model.renderScale(forDrawablePixels: Double(drawableSize.width * drawableSize.height))
        game.viewAspect = Float(drawableSize.width / max(drawableSize.height, 1))
        game.update(dt: dt)
        model.tick(dt: dt)
        let scene = game.buildScene(dt: dt)
        renderer.render(scene, to: drawable.texture, present: drawable)
    }

    // MARK: Pointer

    override var acceptsFirstResponder: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    private func location(of event: NSEvent) -> (ndc: Vec2, aspect: Float) {
        let p = convert(event.locationInWindow, from: nil)
        let w = max(bounds.width, 1), h = max(bounds.height, 1)
        return (Vec2(Float(p.x / w) * 2 - 1, Float(p.y / h) * 2 - 1), Float(w / h))
    }

    private func updateCursor() {
        guard let game = model.game, model.phase == .driving else {
            NSCursor.arrow.set()
            return
        }
        if game.isDraggingControl {
            NSCursor.closedHand.set()
        } else if let id = game.cab?.hovered, let control = game.cab?.control(id) {
            switch control.kind {
            case .lever: NSCursor.openHand.set()
            // A display is looked at, not pressed: the pointer says which way a click will take the view.
            case .display: (game.focus == id ? NSCursor.zoomOut : NSCursor.zoomIn).set()
            default: NSCursor.pointingHand.set()
            }
        } else {
            NSCursor.arrow.set()
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let p = location(of: event)
        model.game?.pointerMoved(ndc: p.ndc, aspect: p.aspect)
        updateCursor()
    }

    override func mouseExited(with event: NSEvent) {
        model.game?.pointerMoved(ndc: nil, aspect: 1)
        NSCursor.arrow.set()
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard let game = model.game else { return }
        let p = location(of: event)
        lookDragging = !game.pointerDown(ndc: p.ndc, aspect: p.aspect)
        lastDragLocation = event.locationInWindow
        updateCursor()
    }

    /// Pointer travel since the previous drag event, in points (y up).
    private func dragDelta(_ event: NSEvent) -> CGPoint {
        let now = event.locationInWindow
        defer { lastDragLocation = now }
        guard let last = lastDragLocation else { return .zero }
        return CGPoint(x: now.x - last.x, y: now.y - last.y)
    }

    private func look(by delta: CGPoint) {
        guard let game = model.game else { return }
        // "Grab" convention: the scene follows the pointer.
        let k = 0.0032 * model.lookSensitivity * (game.view.fov / radians(62))
        game.look(deltaYaw: -Float(delta.x) * k, deltaPitch: -Float(delta.y) * k)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let game = model.game else { return }
        let delta = dragDelta(event)
        if lookDragging {
            look(by: delta)
        } else {
            game.pointerDragged(deltaY: Float(delta.y), viewHeight: Float(bounds.height))
        }
        updateCursor()
    }

    override func mouseUp(with event: NSEvent) {
        model.game?.pointerUp()
        lookDragging = false
        lastDragLocation = nil
        let p = location(of: event)
        model.game?.pointerMoved(ndc: p.ndc, aspect: p.aspect)
        updateCursor()
    }

    override func rightMouseDown(with event: NSEvent) { lastDragLocation = event.locationInWindow }

    override func otherMouseDown(with event: NSEvent) { lastDragLocation = event.locationInWindow }

    override func rightMouseDragged(with event: NSEvent) { look(by: dragDelta(event)) }

    override func otherMouseDragged(with event: NSEvent) { look(by: dragDelta(event)) }

    override func scrollWheel(with event: NSEvent) {
        guard let game = model.game else { return }
        let overControl = model.phase == .driving && game.cab?.hovered != nil
        if overControl {
            // Controls move one detent at a time: accumulate trackpad travel into steps. The coasting tail of
            // a swipe is ignored, so a flick that happens to end over a selector cannot spin it round.
            if event.hasPreciseScrollingDeltas {
                guard event.momentumPhase.isEmpty else { return }
                if event.phase.contains(.began) { scrollAccumulator = 0 }
                scrollAccumulator += event.scrollingDeltaY
                while abs(scrollAccumulator) >= 16 {
                    game.scroll(deltaY: scrollAccumulator > 0 ? 1 : -1)
                    scrollAccumulator -= scrollAccumulator > 0 ? 16 : -16
                }
            } else if event.scrollingDeltaY != 0 {
                game.scroll(deltaY: event.scrollingDeltaY > 0 ? 1 : -1)
            }
        } else {
            scrollAccumulator = 0
            let scale: Float = event.hasPreciseScrollingDeltas ? 0.0035 : 0.03
            game.zoom(by: -Float(event.scrollingDeltaY) * scale)
        }
    }

    override func magnify(with event: NSEvent) {
        model.game?.zoom(by: -Float(event.magnification) * 0.7)
    }

    // MARK: Keyboard

    private func releaseAllKeys() {
        guard let game = model.game else { return }
        for action in heldKeys.values { game.perform(action, pressed: false) }
        heldKeys.removeAll()
    }

    /// Driving keys are handled here before the menu bar sees them, so that held keys (horn, door buttons)
    /// get both their press and release. The menus list the same keys for discoverability.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, window?.firstResponder === self, model.phase == .driving, KeyBindings.action(for: event) != nil {
            keyDown(with: event)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, model.isServiceActive {         // esc
            if !event.isARepeat { model.togglePause() }
            return
        }
        guard let game = model.game, model.phase == .driving, let action = KeyBindings.action(for: event) else {
            // Swallow unbound keys quietly rather than beeping in the middle of a run.
            if model.phase != .driving { super.keyDown(with: event) }
            return
        }
        if event.isARepeat && action != .notchUp && action != .notchDown { return }
        heldKeys[event.keyCode] = action
        game.perform(action, pressed: true)
    }

    override func keyUp(with event: NSEvent) {
        guard let action = heldKeys.removeValue(forKey: event.keyCode) else { return }
        model.game?.perform(action, pressed: false)
    }

    override func resignFirstResponder() -> Bool {
        releaseAllKeys()
        return super.resignFirstResponder()
    }
}

/// Game controller support (polled once per frame).
///
///   Triggers / D-pad up-down   controller forward and back
///   A / X / B                  open right doors / open left doors / close doors
///   Y                          horn
///   Shoulders                  vigilance (left), depart (right)
///   Right stick                look around (click to recentre)
///   Menu                       pause
@MainActor
struct ControllerInput {
    private var previous: [String: Bool] = [:]
    private var repeatTimer = 0.0

    private mutating func edge(_ name: String, _ down: Bool) -> (pressed: Bool, released: Bool) {
        let was = previous[name] ?? false
        previous[name] = down
        return (down && !was, !down && was)
    }

    mutating func poll(model: AppModel, game: Game, dt: Double) {
        guard let pad = GCController.current?.extendedGamepad else {
            if model.controllerName != nil { model.controllerName = nil }
            return
        }
        let name = GCController.current?.vendorName ?? String(localized: "Game Controller")
        if model.controllerName != name { model.controllerName = name }

        if edge("menu", pad.buttonMenu.isPressed).pressed { model.togglePause() }
        guard model.phase == .driving else { return }

        if edge("up", pad.rightTrigger.value > 0.5 || pad.dpad.up.isPressed).pressed { game.perform(.notchUp) }
        if edge("down", pad.leftTrigger.value > 0.5 || pad.dpad.down.isPressed).pressed { game.perform(.notchDown) }

        let held: [(String, Bool, GameAction)] = [
            ("a", pad.buttonA.isPressed, .openDoorsRight), ("x", pad.buttonX.isPressed, .openDoorsLeft),
            ("b", pad.buttonB.isPressed, .closeDoors), ("y", pad.buttonY.isPressed, .horn),
            ("l1", pad.leftShoulder.isPressed, .vigilance), ("r1", pad.rightShoulder.isPressed, .depart)
        ]
        for (key, down, action) in held {
            let e = edge(key, down)
            if e.pressed { game.perform(action, pressed: true) }
            if e.released { game.perform(action, pressed: false) }
        }
        if edge("l3", pad.leftThumbstickButton?.isPressed ?? false).pressed { game.perform(.emergencyBrake) }
        if edge("r3", pad.rightThumbstickButton?.isPressed ?? false).pressed { game.perform(.resetView) }
        if edge("left", pad.dpad.left.isPressed).pressed { game.perform(.cycleMode) }
        if edge("right", pad.dpad.right.isPressed).pressed { game.perform(.toggleHeadlights) }

        let x = pad.rightThumbstick.xAxis.value, y = pad.rightThumbstick.yAxis.value
        if abs(x) > 0.12 || abs(y) > 0.12 {
            let rate = Float(dt) * 1.6 * model.lookSensitivity
            game.look(deltaYaw: x * rate, deltaPitch: y * rate)
        }
    }
}

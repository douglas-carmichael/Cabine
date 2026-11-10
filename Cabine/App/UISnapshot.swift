//
//  UISnapshot.swift
//  Cabine
//
//  Development aid: `Cabine --ui-snapshot out.png [--ui-phase title|driving|paused|summary|help|settings|systems]
//  [--ui-section traction] [--ui-delay 2]` launches the app, puts it in the requested state, writes an image of the window's view
//  hierarchy and quits. (The Metal layer and live glass are composited by the window server and do not
//  appear in this kind of capture; it is meant for checking layout.)
//

import SwiftUI
import AppKit

@MainActor
enum UISnapshot {
    private static func value(_ name: String) -> String? {
        let arguments = CommandLine.arguments
        guard let i = arguments.firstIndex(of: name), i + 1 < arguments.count else { return nil }
        return arguments[i + 1]
    }

    static func runIfRequested(model: AppModel, openHelp: () -> Void, openSettings: () -> Void, openSystems: () -> Void) async {
        guard let path = value("--ui-snapshot") else { return }
        let phase = value("--ui-phase") ?? "title"
        let delay = Double(value("--ui-delay") ?? "") ?? 1.5
        while model.game == nil && model.loadError == nil {
            try? await Task.sleep(for: .milliseconds(50))
        }
        var windowTitle = "Cabine"
        switch phase {
        case "driving":
            model.startService()
        case "paused":
            model.startService()
            model.pause()
        case "inspector":
            model.startService()
            model.showInspector = true
        case "summary":
            model.startService()
            model.debugShowSummary()
        case "help":
            openHelp()
            windowTitle = "Cabine Help"
        case "systems":
            // `--ui-section traction` picks the pane; a `--ui-script` can drive the train first.
            model.startService()
            if let section = value("--ui-section").flatMap({ SystemsSection(rawValue: $0) }) { model.systemsSection = section }
            openSystems()
            // The window is titled after the system it shows, so it is found as "the other window".
            windowTitle = ""
        case "settings":
            openSettings()
            windowTitle = ""
        default:
            break
        }
        if let script = value("--ui-script") {
            await run(script: script, model: model)
        }
        try? await Task.sleep(for: .seconds(delay))
        let candidates = NSApp.windows.filter { $0.isVisible && $0.contentView != nil }
        let window = candidates.first { windowTitle.isEmpty ? ($0.title != "Cabine" && $0.title != "Cabine Help") : $0.title == windowTitle } ?? candidates.first
        var captured = false
        if let window, CommandLine.arguments.contains("--ui-screen") {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = ["-x", "-o", "-l", "\(window.windowNumber)", path]
            try? process.run()
            process.waitUntilExit()
            captured = process.terminationStatus == 0 && FileManager.default.fileExists(atPath: path)
        }
        if !captured, let window, let view = window.contentView?.superview ?? window.contentView,
           let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            if let data = rep.representation(using: .png, properties: [:]) {
                try? data.write(to: URL(fileURLWithPath: path))
            }
        }
        NSApp.terminate(nil)
    }
}

// MARK: - Scripted input

extension UISnapshot {
    private static let keyCodes: [String: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15,
        "y": 16, "t": 17, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46, "]": 30,
        "1": 18, "2": 19, "3": 20, "space": 49, "esc": 53, "delete": 51, "left": 123, "right": 124, "down": 125, "up": 126
    ]

    private static func findSurface(in view: NSView?) -> GameMetalView? {
        guard let view else { return nil }
        if let surface = view as? GameMetalView { return surface }
        for sub in view.subviews {
            if let found = findSurface(in: sub) { return found }
        }
        return nil
    }

    private static func keyEvent(_ name: String, down: Bool, window: NSWindow) -> NSEvent? {
        guard let code = keyCodes[name] else { return nil }
        let characters = name.count == 1 ? name : (name == "space" ? " " : (name == "esc" ? "\u{1B}" : ""))
        return NSEvent.keyEvent(with: down ? .keyDown : .keyUp, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                isARepeat: false, keyCode: code)
    }

    private static func mouseEvent(_ type: NSEvent.EventType, at point: CGPoint, window: NSWindow) -> NSEvent? {
        NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
    }

    /// Runs a semicolon-separated script:
    ///   `1.5`              wait that many seconds
    ///   `key:w`            press and release a key through the window's responder chain
    ///   `hold:h` / `release:h`
    ///   `menu:w`           send the key to the menu bar as a key equivalent
    ///   `click:doorClose`  click the named cab control with the pointer
    ///   `drag:manipulator:80`  press on a control and drag vertically by that many points (positive up)
    ///   `hover:horn`
    static func run(script: String, model: AppModel) async {
        guard let window = NSApp.windows.first(where: { $0.title == "Cabine" && $0.isVisible }),
              let surface = findSurface(in: window.contentView) else {
            print("ui-script: no game window")
            return
        }
        // Keep timers and rendering running at full rate even if the window ends up behind others.
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "Scripted UI check")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        print("ui-script: start  active=\(NSApp.isActive)  key=\(window.isKeyWindow)  visible=\(window.occlusionState.contains(.visible))  first=\(window.firstResponder === surface)")
        let controls = Dictionary(uniqueKeysWithValues: CabControlID.allCases.map { (String(describing: $0), $0) })

        func point(for name: String) -> CGPoint? {
            guard let id = controls[name], let game = model.game else { return nil }
            let aspect = Float(surface.bounds.width / max(surface.bounds.height, 1))
            guard let ndc = game.viewPosition(of: id, aspect: aspect) else { return nil }
            let local = CGPoint(x: CGFloat(ndc.x + 1) / 2 * surface.bounds.width, y: CGFloat(ndc.y + 1) / 2 * surface.bounds.height)
            return surface.convert(local, to: nil)
        }

        for token in script.split(separator: ";").map(String.init) {
            if let seconds = Double(token) {
                // Wait in simulated time so the script behaves the same however fast frames arrive.
                let target = (model.game?.time ?? 0) + seconds
                let deadline = Date().addingTimeInterval(seconds * 4 + 5)
                while (model.game?.time ?? 0) < target && Date() < deadline {
                    try? await Task.sleep(for: .milliseconds(30))
                }
                continue
            }
            let parts = token.split(separator: ":").map(String.init)
            guard parts.count >= 2 else { continue }
            switch parts[0] {
            case "key":
                if let down = keyEvent(parts[1], down: true, window: window) { window.sendEvent(down) }
                try? await Task.sleep(for: .milliseconds(90))
                if let up = keyEvent(parts[1], down: false, window: window) { window.sendEvent(up) }
            case "hold":
                if let down = keyEvent(parts[1], down: true, window: window) { window.sendEvent(down) }
            case "release":
                if let up = keyEvent(parts[1], down: false, window: window) { window.sendEvent(up) }
            case "menu":
                if let down = keyEvent(parts[1], down: true, window: window) {
                    let handled = NSApp.mainMenu?.performKeyEquivalent(with: down) ?? false
                    print("ui-script: menu key \(parts[1]) handled=\(handled)")
                }
            case "hover", "click", "drag":
                guard let p = point(for: parts[1]) else {
                    print("ui-script: control \(parts[1]) is not on screen")
                    continue
                }
                if let move = mouseEvent(.mouseMoved, at: p, window: window) { window.sendEvent(move) }
                try? await Task.sleep(for: .milliseconds(120))
                if parts[0] == "hover" { continue }
                if let down = mouseEvent(.leftMouseDown, at: p, window: window) { window.sendEvent(down) }
                try? await Task.sleep(for: .milliseconds(120))
                var end = p
                if parts[0] == "drag", parts.count >= 3, let travel = Double(parts[2]) {
                    let steps = 12
                    for i in 1...steps {
                        end = CGPoint(x: p.x, y: p.y + CGFloat(travel) * CGFloat(i) / CGFloat(steps))
                        if let drag = mouseEvent(.leftMouseDragged, at: end, window: window) { window.sendEvent(drag) }
                        try? await Task.sleep(for: .milliseconds(30))
                    }
                }
                if let up = mouseEvent(.leftMouseUp, at: end, window: window) { window.sendEvent(up) }
            default:
                break
            }
            if let game = model.game {
                let s = game.session
                print(String(format: "ui-script: %@ -> notch %d  doors %@  speed %.1f km/h  phase %@  hovered %@", token, game.cab?.notch ?? 0,
                             String(describing: s.doors.phase), s.train.speed * 3.6, String(describing: model.phase),
                             String(describing: game.cab?.hovered)))
            }
        }
    }
}

extension AppModel {
    /// Shows the end-of-service summary with representative figures.
    func debugShowSummary() {
        guard let game else { return }
        var sheet = ScoreSheet()
        let names = game.line.stations.dropFirst().map(\.name)
        for (i, name) in names.enumerated() {
            let error = [0.2, -0.4, 0.9, 0.1, -1.6, 0.3, 0.0, 2.4, -0.2, 0.4][i % 10]
            let delay = [-8.0, 4, 12, -3, 31, 2, -11, 6, 18, -5][i % 10]
            let a = abs(error)
            sheet.stops.append(StopReport(id: i, station: name, stopError: error, arrivalDelay: delay,
                                          accuracyPoints: a <= 0.5 ? 100 : (a <= 1 ? 85 : (a <= 2 ? 60 : 30)),
                                          punctualityPoints: delay <= 10 ? 100 : max(0, Int(100 - (delay - 10) * 1.25)),
                                          comfortPoints: i == 4 ? 80 : 100))
        }
        sheet.penalties.append(Penalty(id: 1, reason: "Doors closed on boarding passengers", points: 40))
        presentSummary(sheet, terminus: names.last ?? "")
    }
}

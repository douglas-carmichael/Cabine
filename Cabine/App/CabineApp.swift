//
//  CabineApp.swift
//  Cabine
//

import SwiftUI

/// Process entry point. Automated runs (`--capture`, `--selftest`) never start the app's UI.
@main
enum Launcher {
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        setlinebuf(stdout)
        if Headless.isRequested(arguments) {
            exit(Headless.run(arguments))
        }
        CabineApp.main()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct CabineApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()

    var body: some Scene {
        Window("Cabine", id: WindowID.main) {
            RootView()
                .environment(model)
                .frame(minWidth: 900, minHeight: 560)
        }
        .defaultSize(width: 1440, height: 880)
        .commands {
            CabineCommands(model: model)
        }

        Window("Cabine Help", id: WindowID.help) {
            HelpView()
        }
        .defaultSize(width: 620, height: 660)
        .windowResizability(.contentMinSize)

        Window("Train Systems", id: WindowID.systems) {
            SystemsView()
                .environment(model)
        }
        .defaultSize(width: 1080, height: 740)
        .windowResizability(.contentMinSize)

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}

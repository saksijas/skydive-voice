import AppKit
import Foundation

// One binary, two roles:
//   no arguments       -> the menu bar app
//   any subcommand     -> command line tool (talks to the running app over its local socket)
let arguments = Array(CommandLine.arguments.dropFirst()).filter { !$0.hasPrefix("-psn") }

if arguments.isEmpty || arguments.first == "app" {
    MainActor.assumeIsolated {
        let app = NSApplication.shared
        let controller = AppController()
        app.delegate = controller
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(controller) { app.run() }
    }
} else {
    CommandLineTool.run(arguments)
}

import AppKit
import Foundation

/// One binary, two roles: the app, or (as root, started by launchd) the website-blocking service.
@main
enum Entry {
    static func main() {
        let args = CommandLine.arguments
        // `Waqt --mcp`: the MCP server for Claude Desktop / Claude Code (stdio). No UI, no Dock icon.
        if args.contains("--mcp") { MCPServer.runStdio() }
        if args.contains("--blocker-daemon") { BlockerDaemon.run(arguments: args) }
        if args.contains("--blocker-clean") { BlockerDaemon.clean() }
        if args.contains("--test-notify") { NotifyTest.run() }
        // A snapshot run is a hidden second copy: never a Dock icon, not even for a moment.
        // Set before SwiftUI builds any scene (the app would otherwise register as a regular app).
        if args.contains("--snapshot") { NSApplication.shared.setActivationPolicy(.prohibited) }
        WaqtApp.main()
    }
}

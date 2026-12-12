import Foundation

/// One binary, two roles: the app, or (as root, started by launchd) the website-blocking service.
@main
enum Entry {
    static func main() {
        let args = CommandLine.arguments
        if args.contains("--blocker-daemon") { BlockerDaemon.run(arguments: args) }
        if args.contains("--blocker-clean") { BlockerDaemon.clean() }
        if args.contains("--test-notify") { NotifyTest.run() }
        WaqtApp.main()
    }
}

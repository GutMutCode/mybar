import AppKit

// `mybar --trigger <event>` etc. talk to the running app and exit.
let arguments = Array(CommandLine.arguments.dropFirst())
if !arguments.isEmpty {
  exit(CLI.run(arguments))
}

// Single instance
if let bundleID = Bundle.main.bundleIdentifier,
   NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).count > 1 {
  exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()

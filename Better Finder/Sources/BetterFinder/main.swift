import AppKit
import Foundation

import BetterFinderCore

PerformanceTelemetry.shared.beginAppLaunch()

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)

if let smokeValue = ProcessInfo.processInfo.environment["BF_SMOKE_TEST_SECONDS"],
   let seconds = Double(smokeValue),
   seconds > 0 {
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
        NSApp.terminate(nil)
    }
}

app.run()

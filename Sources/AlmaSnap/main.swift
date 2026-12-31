import AppKit
import Foundation
import AlmaSnapCore

if CommandLine.arguments.contains(OCRService.workerFlag) {
    let status = OCRService.runWorkerCLI(arguments: CommandLine.arguments)
    Foundation.exit(status)
}

if !SingleInstanceGuard.shared.claimOrHandoff(arguments: CommandLine.arguments) {
    Foundation.exit(0)
}

let app = NSApplication.shared
let delegate = AlmaSnapAppDelegate()
app.delegate = delegate
app.run()

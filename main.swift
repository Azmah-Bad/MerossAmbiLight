import CoreGraphics
import Foundation

let usage = """
usage: meross-screen-sync [--host HOST] [--display N] [--interval SECONDS] [--max-brightness 1-100]

Match the Meross light to the color and brightness of the screen.
  --host            hostname or IP of the light, instead of the one saved at login
  --display         1 is the main display
  --interval        minimum seconds between updates (default 0.1)
  --max-brightness  lamp brightness for a fully bright screen (default 100)
"""

func exitWithMessage(_ message: String) -> Never {
    writeWarning(message)
    exit(1)
}

var hostname: String?
var displayNumber = 1
var interval = 0.1
var maxBrightness = 100

var arguments = CommandLine.arguments.dropFirst()
while let option = arguments.popFirst() {
    if option == "-h" || option == "--help" {
        print(usage)
        exit(0)
    }
    guard let value = arguments.popFirst() else { exitWithMessage(usage) }
    switch option {
    case "--host":
        hostname = value
    case "--display":
        guard let number = Int(value), number >= 1 else { exitWithMessage("--display must be 1 or more") }
        displayNumber = number
    case "--interval":
        guard let seconds = Double(value), (0.01...60).contains(seconds) else {
            exitWithMessage("--interval must be between 0.01 and 60")
        }
        interval = seconds
    case "--max-brightness":
        guard let percent = Int(value), (1...100).contains(percent) else {
            exitWithMessage("--max-brightness must be between 1 and 100")
        }
        maxBrightness = percent
    default:
        exitWithMessage(usage)
    }
}

setlinebuf(stdout)
guard CGPreflightScreenCaptureAccess() else {
    CGRequestScreenCaptureAccess()
    exitWithMessage("Allow this terminal app in System Settings > Privacy & Security > Screen Recording, "
        + "then restart the app and run this again.")
}

let (stopReasons, stopReason) = AsyncStream.makeStream(of: Error?.self)
let signalSources = [SIGINT, SIGTERM, SIGHUP].map { signalNumber in
    signal(signalNumber, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: signalNumber, queue: .global())
    source.setEventHandler { stopReason.yield(nil) }
    source.resume()
    return source
}

let timeFormatter = DateFormatter()
timeFormatter.dateFormat = "HH:mm:ss"

do {
    let lamp = try Lamp(hostname: hostname)
    let originalDigest = try lamp.readDigest()
    var lastState: LampState?
    let brightnessLimit = maxBrightness
    let capture = ScreenCapture(
        onFrame: { frame in
            let state = computeLampState(sample: shrinkToSample(frame.imageBuffer!), maxBrightness: brightnessLimit)
            guard state.isNoticeablyDifferent(from: lastState) else { return }
            lastState = state
            lamp.showLatest(state, onSent: { sent in
                let description = sent.brightness == 0
                    ? "off" : String(format: "#%06x %d%%", sent.color.rgb, sent.brightness)
                print("\(timeFormatter.string(from: Date()))  \(description)")
            }, onFailure: { stopReason.yield($0) })
        },
        onStop: { stopReason.yield($0) }
    )
    try await capture.start(displayNumber: displayNumber, interval: interval)
    print("Syncing the light with the screen. Press Ctrl-C to stop.")

    var failure: Error?
    for await reason in stopReasons {
        failure = reason
        break
    }
    await capture.stop()
    try lamp.stopAndRestore(originalDigest)
    print("\nStopped.")
    if let failure { throw failure }
} catch {
    exitWithMessage("\(error)")
}

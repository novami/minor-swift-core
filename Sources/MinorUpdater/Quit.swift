import AppKit

/// Quits from the run loop instead of from the calling main actor task. AppKit waits for a `.terminateLater` reply
/// in a nested run loop, and inside a task that loop blocks the main queue, so an app replying from the main actor
/// never quits.
@MainActor
func quitFromRunLoop(_ quit: @escaping @MainActor @Sendable () -> Void = { NSApp.terminate(nil) }) {
    RunLoop.main.perform(inModes: [.common]) {
        MainActor.assumeIsolated { quit() }
    }
    CFRunLoopWakeUp(CFRunLoopGetMain())
}

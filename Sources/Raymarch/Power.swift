import AppKit

/// Sleeps, restarts or shuts down the Mac.
enum Power {
    /// Sleeps the Mac as Apple menu > Sleep does, once every key is let go: loginwindow turns the display off
    /// at once and then sleeps the system. `pmset sleepnow` left the display on for the seconds sleep takes to
    /// settle (Karabiner alone holds it up for three), and a touch of the keyboard or trackpad in that time woke
    /// the Mac straight back up. A key released after the request is such a touch, so the request waits for it.
    static func sleep() {
        Task { @MainActor in
            let start = Date()
            while keysDown, Date().timeIntervalSince(start) < 10 { try? await Task.sleep(for: .milliseconds(20)) }
            // A moment more for the key-up events to pass through the system.
            try? await Task.sleep(for: .milliseconds(150))
            send("slep")
        }
    }

    /// Whether any modifier or other key is held down right now, anywhere in the session.
    private static var keysDown: Bool {
        let modifiers: CGEventFlags = [.maskShift, .maskControl, .maskAlternate, .maskCommand, .maskSecondaryFn]
        if !CGEventSource.flagsState(.combinedSessionState).intersection(modifiers).isEmpty { return true }
        return (0..<128).contains { CGEventSource.keyState(.combinedSessionState, key: CGKeyCode($0)) }
    }

    /// Asks loginwindow to restart; apps may still ask to save their documents.
    static func restart() { send("rest") }

    /// Asks loginwindow to shut down; apps may still ask to save their documents.
    static func shutDown() { send("shut") }

    /// Sends a core-suite event to loginwindow, as in Apple's QA1134.
    private static func send(_ code: String) {
        DispatchQueue.global(qos: .userInitiated).async {
            let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.loginwindow")
            let event = NSAppleEventDescriptor(eventClass: fourCC("aevt"), eventID: fourCC(code),
                                               targetDescriptor: target, returnID: AEReturnID(kAutoGenerateReturnID),
                                               transactionID: AETransactionID(kAnyTransactionID))
            do { _ = try event.sendEvent(options: [.noReply], timeout: 10) }
            catch { NSLog("raymarch: power event \(code) failed: \(error)") }
        }
    }

    private static func fourCC(_ s: String) -> FourCharCode {
        s.utf8.reduce(0) { $0 << 8 | FourCharCode($1) }
    }
}

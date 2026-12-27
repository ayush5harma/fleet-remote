import OSLog

/// What a computer on the cable needs to enrol this device's key and to follow
/// a test on a real one, where nothing else may touch the screen. Release
/// builds say none of it: it names keys and says what the user is doing.
enum DevelopmentLog {
    static func note(_ text: @autoclosure () -> String) {
        #if DEBUG
            let text = text()
            Logger(subsystem: "io.github.ayush5harma.FleetRemote", category: "development")
                .notice("\(text, privacy: .public)")
        #endif
    }
}

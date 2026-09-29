import os

/// One logger per subsystem area. Filter in Console with `subsystem:com.manoloenriquez.photopilot`.
/// `nonisolated`: loggers are used from AVFoundation and file queues.
nonisolated enum Log {
    static let subsystem = "com.manoloenriquez.photopilot"
    static let camera = Logger(subsystem: subsystem, category: "camera")
    static let shoot = Logger(subsystem: subsystem, category: "shoot")
    static let sessions = Logger(subsystem: subsystem, category: "sessions")
    static let export = Logger(subsystem: subsystem, category: "export")
    static let events = Logger(subsystem: subsystem, category: "events")
}

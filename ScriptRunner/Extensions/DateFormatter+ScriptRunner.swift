import Foundation

extension DateFormatter {
    static let scriptRunnerTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    /// Dedicated formatter for file I/O on background queues (thread-safe isolation from scriptRunnerTime).
    static let fileTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()
}

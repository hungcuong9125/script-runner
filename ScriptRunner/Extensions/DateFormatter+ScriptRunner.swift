import Foundation

extension DateFormatter {
    static let scriptRunnerTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    /// fileQueue only: DateFormatter isn't thread-safe; the serial queue makes this safe.
    static let fileTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    /// Scheduled run times shown in the UI. Main thread only.
    static let scheduleRunDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE, d MMM yyyy 'at' HH:mm"
        return formatter
    }()
}

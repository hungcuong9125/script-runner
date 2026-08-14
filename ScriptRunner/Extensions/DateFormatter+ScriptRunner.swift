import Foundation

extension DateFormatter {
    static let scriptRunnerTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    /// Dedicated formatter for file I/O on background queues. Thread safety comes from
    /// fileQueue (serial), NOT from having a separate instance — DateFormatter is not
    /// thread-safe regardless. Do not call this from outside fileQueue.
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

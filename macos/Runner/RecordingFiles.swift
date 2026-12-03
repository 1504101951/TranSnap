import Foundation

enum RecordingFiles {
    static func stem(date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "录屏-\(formatter.string(from: date))"
    }

    static func outputName(_ kind: RecordingExport, date: Date) -> String {
        "\(stem(date: date)).\(kind.fileExtension)"
    }

    static func clipboardDirectory() -> URL {
        URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent(AppConstants.recordingClipboardDirectoryName, isDirectory: true)
    }

    static func clearClipboardDirectory(at directory: URL = clipboardDirectory()) {
        let fileManager = FileManager.default
        guard let entries = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else {
            return
        }
        for entry in entries {
            try? fileManager.removeItem(at: entry)
        }
    }

    static func clipboardVideoURL(date: Date, in directory: URL = clipboardDirectory()) throws -> URL {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let stem = stem(date: date)
        let first = directory.appendingPathComponent("\(stem).mp4")
        if !fileManager.fileExists(atPath: first.path) { return first }
        var index = 2
        while true {
            let candidate = directory.appendingPathComponent("\(stem)-\(index).mp4")
            if !fileManager.fileExists(atPath: candidate.path) { return candidate }
            index += 1
        }
    }
}

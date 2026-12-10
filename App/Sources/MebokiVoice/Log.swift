import Foundation

/// A plain text log for timings and errors, written only when logging is on (`defaults write com.meboki.voice
/// debugLog -bool YES`, or any DEBUG build). Never holds what was said: word counts and times only.
enum Log {
    static let url: URL = {
        let dir = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/Meboki Voice", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("voice.log")
    }()

    static var isOn: Bool {
        #if DEBUG
        return true
        #else
        return UserDefaults.standard.bool(forKey: "debugLog")
        #endif
    }

    private static let queue = DispatchQueue(label: "voice.log")
    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()

    static func write(_ message: String) {
        guard isOn else { return }
        let line = "\(stamp.string(from: Date())) \(message)\n"
        queue.async {
            #if DEBUG
            FileHandle.standardError.write(Data(line.utf8))
            #endif
            if let h = try? FileHandle(forWritingTo: url) {
                h.seekToEndOfFile()
                h.write(Data(line.utf8))
                try? h.close()
            } else {
                try? Data(line.utf8).write(to: url)
            }
        }
    }
}

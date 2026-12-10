import Foundation

/// One file of a speech model, pinned to a Hugging Face commit (`ModelFiles`, made by `Scripts/pin-models.py`).
public struct ModelFile: Sendable, Hashable {
    public let repo: String
    public let commit: String
    /// The file's path in the repo.
    public let source: String
    /// Where it goes under the models folder.
    public let path: String
    public let bytes: Int64
    public let sha256: String

    public init(repo: String, commit: String, source: String, path: String, bytes: Int64, sha256: String) {
        self.repo = repo
        self.commit = commit
        self.source = source
        self.path = path
        self.bytes = bytes
        self.sha256 = sha256
    }

    /// `https://huggingface.co/<repo>/resolve/<commit>/<source>`.
    public var url: URL {
        let escaped = source.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? source
        return URL(string: "https://huggingface.co/\(repo)/resolve/\(commit)/\(escaped)")!
    }
}

extension SpeechModel {
    /// The files to download, in order (empty for a model without a pinned manifest).
    public var files: [ModelFile] { ModelFiles.byModel[id] ?? [] }

    /// Download size in bytes, from the pinned files.
    public var downloadBytes: Int64 { files.reduce(0) { $0 + $1.bytes } }

    /// "483 MB", "1.2 GB": decimal units, as Finder shows sizes.
    public var downloadSize: String { ByteSize.short(downloadBytes) }

    /// Every pinned file is in `root` at its size (the SHA-256 was checked when it was downloaded).
    public func isInstalled(in root: URL, fileManager fm: FileManager = .default) -> Bool {
        let files = self.files
        guard !files.isEmpty else { return false }
        return files.allSatisfy { f in
            let size = (try? fm.attributesOfItem(atPath: root.appendingPathComponent(f.path).path)[.size] as? NSNumber)?
                .int64Value
            return size == f.bytes
        }
    }
}

/// Byte counts for people.
public enum ByteSize {
    /// "483 MB", "1.2 GB", "412 GB" (decimal, like Finder).
    public static func short(_ bytes: Int64) -> String {
        let b = Double(bytes)
        if b >= 10e9 { return String(format: "%.0f GB", b / 1e9) }
        if b >= 1e9 { return String(format: "%.1f GB", b / 1e9) }
        if b >= 1e6 { return String(format: "%.0f MB", b / 1e6) }
        return String(format: "%.0f KB", max(1, b / 1e3))
    }
}

extension ByteSize {
    /// The SIZE scale of Settings › Models (design_code.md §5.3): ≤ 300 MB 1, ≤ 500 2, ≤ 700 3, ≤ 1000 4, more 5.
    public static func sizeDots(_ bytes: Int64) -> Int {
        let mb = Double(bytes) / 1e6
        switch mb {
        case ...300: return 1
        case ...500: return 2
        case ...700: return 3
        case ...1000: return 4
        default: return 5
        }
    }
}

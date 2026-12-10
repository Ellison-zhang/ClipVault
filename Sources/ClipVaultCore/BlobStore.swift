import Foundation

/// Content-addressed blob storage living strictly inside Application Support.
/// Never writes to $TMPDIR so macOS periodic temp cleanup can never break active saves.
public final class BlobStore: @unchecked Sendable {
    public let directoryURL: URL
    private let fileManager: FileManager
    private let queue = DispatchQueue(label: "com.ellison.clipvault.blobstore", attributes: .concurrent)

    public init(directoryURL: URL, fileManager: FileManager = .default) throws {
        self.directoryURL = directoryURL
        self.fileManager = fileManager
        try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
    }

    public static func defaultDirectoryURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport.appendingPathComponent("ClipVault/blobs", isDirectory: true)
    }

    public func fileURL(for hash: String) -> URL {
        directoryURL.appendingPathComponent("\(hash).dat", isDirectory: false)
    }

    /// Saves `data` atomically using a temporary file inside `directoryURL` itself.
    public func save(_ data: Data) throws -> String {
        let hash = ContentClassifier.sha256Hex(data)
        let targetURL = fileURL(for: hash)

        return try queue.sync(flags: .barrier) {
            if fileManager.fileExists(atPath: targetURL.path) {
                return hash
            }
            if !fileManager.fileExists(atPath: directoryURL.path) {
                try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            }
            let tmpURL = directoryURL.appendingPathComponent(".\(hash).\(UUID().uuidString).tmp")
            do {
                try data.write(to: tmpURL, options: [])
                if fileManager.fileExists(atPath: targetURL.path) {
                    try? fileManager.removeItem(at: tmpURL)
                } else {
                    try fileManager.moveItem(at: tmpURL, to: targetURL)
                }
                return hash
            } catch {
                try? fileManager.removeItem(at: tmpURL)
                throw error
            }
        }
    }

    public func load(hash: String) -> Data? {
        queue.sync {
            let url = fileURL(for: hash)
            return try? Data(contentsOf: url)
        }
    }

    public func exists(hash: String) -> Bool {
        queue.sync {
            fileManager.fileExists(atPath: fileURL(for: hash).path)
        }
    }

    public func delete(hash: String) {
        queue.sync(flags: .barrier) {
            let url = fileURL(for: hash)
            try? fileManager.removeItem(at: url)
        }
    }

    @discardableResult
    public func pruneUnused(keeping validHashes: Set<String>) -> Int {
        queue.sync(flags: .barrier) {
            guard let files = try? fileManager.contentsOfDirectory(at: directoryURL, includingPropertiesForKeys: nil) else {
                return 0
            }
            var removed = 0
            for url in files {
                let name = url.lastPathComponent
                if name.hasPrefix(".") && name.hasSuffix(".tmp") {
                    try? fileManager.removeItem(at: url)
                    continue
                }
                guard name.hasSuffix(".dat") else { continue }
                let hash = String(name.dropLast(4))
                if !validHashes.contains(hash) {
                    if (try? fileManager.removeItem(at: url)) != nil {
                        removed += 1
                    }
                }
            }
            return removed
        }
    }

    public func totalBytes() -> Int64 {
        queue.sync {
            guard let files = try? fileManager.contentsOfDirectory(
                at: directoryURL,
                includingPropertiesForKeys: [.fileSizeKey]
            ) else { return 0 }
            var sum: Int64 = 0
            for url in files where url.pathExtension == "dat" {
                if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                    sum += Int64(size)
                }
            }
            return sum
        }
    }
}

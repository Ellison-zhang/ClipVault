import Foundation
import AppKit
import ClipVaultCore

public final class AppIconProvider: @unchecked Sendable {
    public static let shared = AppIconProvider()

    private let appIconCache = NSCache<NSString, NSImage>()
    private let imageCache = NSCache<NSString, NSImage>()
    private let thumbCache = NSCache<NSString, NSImage>()
    private let lock = NSLock()
    private var missingBundleIDs: Set<String> = []

    private init() {
        appIconCache.countLimit = 120
        imageCache.countLimit = 30
        thumbCache.countLimit = 80
    }

    public func icon(forBundleID bundleID: String?) -> NSImage? {
        guard let bundleID, !bundleID.isEmpty else { return nil }
        if let cached = appIconCache.object(forKey: bundleID as NSString) {
            return cached
        }
        lock.lock()
        let isMissing = missingBundleIDs.contains(bundleID)
        lock.unlock()
        if isMissing { return nil }

        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            lock.lock()
            missingBundleIDs.insert(bundleID)
            lock.unlock()
            return nil
        }

        let icon = NSWorkspace.shared.icon(forFile: appURL.path)
        icon.size = NSSize(width: 32, height: 32)
        appIconCache.setObject(icon, forKey: bundleID as NSString)
        return icon
    }

    public func fullImage(forHash hash: String, blobStore: BlobStore) -> NSImage? {
        if let cached = imageCache.object(forKey: hash as NSString) {
            return cached
        }
        guard let data = blobStore.load(hash: hash), let img = NSImage(data: data) else {
            return nil
        }
        imageCache.setObject(img, forKey: hash as NSString)
        return img
    }

    public func thumbnail(forHash hash: String, blobStore: BlobStore, maxDimension: CGFloat = 64) -> NSImage? {
        let key = "\(hash)_\(Int(maxDimension))" as NSString
        if let cached = thumbCache.object(forKey: key) {
            return cached
        }
        guard let data = blobStore.load(hash: hash), let source = NSImage(data: data) else {
            return nil
        }
        let srcSize = source.size
        guard srcSize.width > 0 && srcSize.height > 0 else { return nil }
        let scale = min(maxDimension / srcSize.width, maxDimension / srcSize.height, 1.0)
        let targetSize = NSSize(width: max(1, srcSize.width * scale), height: max(1, srcSize.height * scale))
        let thumb = NSImage(size: targetSize)
        thumb.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        source.draw(
            in: NSRect(origin: .zero, size: targetSize),
            from: NSRect(origin: .zero, size: srcSize),
            operation: .copy,
            fraction: 1.0
        )
        thumb.unlockFocus()
        thumbCache.setObject(thumb, forKey: key)
        return thumb
    }
}

import Foundation
import Carbon

public enum ClipKind: String, CaseIterable, Codable, Sendable {
    case text
    case code
    case link
    case color
    case image
    case file

    public var displayName: String {
        switch self {
        case .text: return "文本"
        case .code: return "代码"
        case .link: return "链接"
        case .color: return "颜色"
        case .image: return "图片"
        case .file: return "文件"
        }
    }

    public var symbolName: String {
        switch self {
        case .text: return "doc.plaintext"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .link: return "link"
        case .color: return "paintpalette.fill"
        case .image: return "photo"
        case .file: return "folder"
        }
    }
}

public enum ClipFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case pinned
    case text
    case image
    case file
    case link
    case color

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .all: return "全部"
        case .pinned: return "收藏"
        case .text: return "文本"
        case .image: return "图片"
        case .file: return "文件"
        case .link: return "链接"
        case .color: return "颜色"
        }
    }

    public var symbolName: String {
        switch self {
        case .all: return "tray.full"
        case .pinned: return "pin.fill"
        case .text: return "text.alignleft"
        case .image: return "photo"
        case .file: return "doc"
        case .link: return "link"
        case .color: return "paintpalette"
        }
    }
}

public struct ParsedColor: Equatable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = min(max(red, 0), 1)
        self.green = min(max(green, 0), 1)
        self.blue = min(max(blue, 0), 1)
        self.alpha = min(max(alpha, 0), 1)
    }

    public var r255: Int { Int((red * 255.0).rounded()) }
    public var g255: Int { Int((green * 255.0).rounded()) }
    public var b255: Int { Int((blue * 255.0).rounded()) }
    public var a255: Int { Int((alpha * 255.0).rounded()) }

    public var hexString: String {
        if alpha < 0.999 {
            return String(format: "#%02X%02X%02X%02X", r255, g255, b255, a255)
        }
        return String(format: "#%02X%02X%02X", r255, g255, b255)
    }

    public var rgbString: String {
        if alpha < 0.999 {
            return String(format: "rgba(%d, %d, %d, %.2f)", r255, g255, b255, alpha)
        }
        return "rgb(\(r255), \(g255), \(b255))"
    }

    public var hslString: String {
        let maxV = max(red, green, blue)
        let minV = min(red, green, blue)
        let delta = maxV - minV
        let l = (maxV + minV) / 2.0
        var h: Double = 0
        var s: Double = 0

        if delta > 0.0001 {
            s = delta / (1.0 - abs(2.0 * l - 1.0))
            if maxV == red {
                h = 60.0 * (((green - blue) / delta).truncatingRemainder(dividingBy: 6.0))
            } else if maxV == green {
                h = 60.0 * (((blue - red) / delta) + 2.0)
            } else {
                h = 60.0 * (((red - green) / delta) + 4.0)
            }
            if h < 0 { h += 360.0 }
        }
        let hi = Int(h.rounded()) % 360
        let si = Int((min(max(s, 0), 1) * 100.0).rounded())
        let li = Int((min(max(l, 0), 1) * 100.0).rounded())
        if alpha < 0.999 {
            return String(format: "hsla(%d, %d%%, %d%%, %.2f)", hi, si, li, alpha)
        }
        return "hsl(\(hi), \(si)%, \(li)%)"
    }
}

public struct ClipItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let contentHash: String
    public let kind: ClipKind
    public let title: String
    public let plainText: String?
    public let richBlobHash: String?
    public let richUTI: String?
    public let imageWidth: Int?
    public let imageHeight: Int?
    public let byteSize: Int
    public let charCount: Int
    public let sourceAppName: String?
    public let sourceBundleID: String?
    public var isPinned: Bool
    public let createdAt: Date
    public let updatedAt: Date
    public let useCount: Int

    public init(
        id: String = UUID().uuidString,
        contentHash: String,
        kind: ClipKind,
        title: String,
        plainText: String? = nil,
        richBlobHash: String? = nil,
        richUTI: String? = nil,
        imageWidth: Int? = nil,
        imageHeight: Int? = nil,
        byteSize: Int,
        charCount: Int,
        sourceAppName: String? = nil,
        sourceBundleID: String? = nil,
        isPinned: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        useCount: Int = 0
    ) {
        self.id = id
        self.contentHash = contentHash
        self.kind = kind
        self.title = title
        self.plainText = plainText
        self.richBlobHash = richBlobHash
        self.richUTI = richUTI
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.byteSize = byteSize
        self.charCount = charCount
        self.sourceAppName = sourceAppName
        self.sourceBundleID = sourceBundleID
        self.isPinned = isPinned
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.useCount = useCount
    }

    public var filePaths: [String] {
        guard kind == .file, let text = plainText else { return [] }
        return text
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { String($0) }
    }

    public var urlValue: URL? {
        guard kind == .link, let text = plainText else { return nil }
        return URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public var parsedColor: ParsedColor? {
        guard kind == .color, let text = plainText else { return nil }
        return ContentClassifier.parseColor(text)
    }

    public var formattedByteSize: String {
        ByteCountFormatter.string(fromByteCount: Int64(max(byteSize, 0)), countStyle: .file)
    }

    public var relativeTimeString: String {
        let interval = Date().timeIntervalSince(updatedAt)
        if interval < 15 { return "刚刚" }
        if interval < 60 { return "\(Int(interval))秒前" }
        if interval < 3600 { return "\(Int(interval / 60))分钟前" }
        if interval < 86400 { return "\(Int(interval / 3600))小时前" }
        let days = Int(interval / 86400)
        if days < 7 { return "\(days)天前" }
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "zh_CN")
        fmt.dateFormat = Calendar.current.isDate(updatedAt, equalTo: Date(), toGranularity: .year) ? "MM-dd HH:mm" : "yyyy-MM-dd"
        return fmt.string(from: updatedAt)
    }
}

public struct ShortcutConfig: Codable, Equatable, Sendable {
    public var keyCode: UInt32
    public var carbonModifiers: UInt32

    public init(keyCode: UInt32, carbonModifiers: UInt32) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
    }

    public static let defaultShiftCmdV = ShortcutConfig(
        keyCode: UInt32(kVK_ANSI_V),
        carbonModifiers: UInt32(cmdKey | shiftKey)
    )

    public static let presets: [(label: String, config: ShortcutConfig)] = [
        ("⇧⌘V (推荐，同 Paste)", ShortcutConfig(keyCode: UInt32(kVK_ANSI_V), carbonModifiers: UInt32(cmdKey | shiftKey))),
        ("⌥⌘V", ShortcutConfig(keyCode: UInt32(kVK_ANSI_V), carbonModifiers: UInt32(cmdKey | optionKey))),
        ("⌃⌘V", ShortcutConfig(keyCode: UInt32(kVK_ANSI_V), carbonModifiers: UInt32(cmdKey | controlKey))),
        ("⇧⌥V", ShortcutConfig(keyCode: UInt32(kVK_ANSI_V), carbonModifiers: UInt32(shiftKey | optionKey))),
        ("⌥Space", ShortcutConfig(keyCode: UInt32(kVK_Space), carbonModifiers: UInt32(optionKey)))
    ]

    public var displayString: String {
        var result = ""
        if carbonModifiers & UInt32(controlKey) != 0 { result += "⌃" }
        if carbonModifiers & UInt32(optionKey) != 0 { result += "⌥" }
        if carbonModifiers & UInt32(shiftKey) != 0 { result += "⇧" }
        if carbonModifiers & UInt32(cmdKey) != 0 { result += "⌘" }
        result += Self.keyCodeToString(keyCode)
        return result
    }

    public static func keyCodeToString(_ keyCode: UInt32) -> String {
        let map: [Int: String] = [
            kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D",
            kVK_ANSI_E: "E", kVK_ANSI_F: "F", kVK_ANSI_G: "G", kVK_ANSI_H: "H",
            kVK_ANSI_I: "I", kVK_ANSI_J: "J", kVK_ANSI_K: "K", kVK_ANSI_L: "L",
            kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O", kVK_ANSI_P: "P",
            kVK_ANSI_Q: "Q", kVK_ANSI_R: "R", kVK_ANSI_S: "S", kVK_ANSI_T: "T",
            kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X",
            kVK_ANSI_Y: "Y", kVK_ANSI_Z: "Z",
            kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3",
            kVK_ANSI_4: "4", kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7",
            kVK_ANSI_8: "8", kVK_ANSI_9: "9",
            kVK_Space: "Space", kVK_Return: "↵", kVK_Tab: "⇥",
            kVK_ANSI_Grave: "`", kVK_ANSI_Minus: "-", kVK_ANSI_Equal: "=",
            kVK_ANSI_LeftBracket: "[", kVK_ANSI_RightBracket: "]",
            kVK_ANSI_Semicolon: ";", kVK_ANSI_Quote: "'",
            kVK_ANSI_Comma: ",", kVK_ANSI_Period: ".", kVK_ANSI_Slash: "/"
        ]
        return map[Int(keyCode)] ?? "Key(\(keyCode))"
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var shortcut: ShortcutConfig
    public var maxHistoryCount: Int
    public var retentionDays: Int
    public var ignoredBundleIDs: [String]
    public var directPasteEnabled: Bool
    public var plainTextByDefault: Bool
    public var launchAtLogin: Bool
    public var pauseMonitoring: Bool
    public var hasCompletedPasteImport: Bool

    public static let defaultIgnoredBundleIDs: [String] = [
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.apple.keychainaccess",
        "com.bitwarden.desktop",
        "org.keepassxc.keepassxc"
    ]

    public static let `default` = AppSettings(
        shortcut: .defaultShiftCmdV,
        maxHistoryCount: 2000,
        retentionDays: 90,
        ignoredBundleIDs: defaultIgnoredBundleIDs,
        directPasteEnabled: true,
        plainTextByDefault: false,
        launchAtLogin: true,
        pauseMonitoring: false,
        hasCompletedPasteImport: false
    )

    public init(
        shortcut: ShortcutConfig = .defaultShiftCmdV,
        maxHistoryCount: Int = 2000,
        retentionDays: Int = 90,
        ignoredBundleIDs: [String] = AppSettings.defaultIgnoredBundleIDs,
        directPasteEnabled: Bool = true,
        plainTextByDefault: Bool = false,
        launchAtLogin: Bool = true,
        pauseMonitoring: Bool = false,
        hasCompletedPasteImport: Bool = false
    ) {
        self.shortcut = shortcut
        self.maxHistoryCount = maxHistoryCount
        self.retentionDays = retentionDays
        self.ignoredBundleIDs = ignoredBundleIDs
        self.directPasteEnabled = directPasteEnabled
        self.plainTextByDefault = plainTextByDefault
        self.launchAtLogin = launchAtLogin
        self.pauseMonitoring = pauseMonitoring
        self.hasCompletedPasteImport = hasCompletedPasteImport
    }
}

public struct DatabaseStats: Equatable, Sendable {
    public let totalCount: Int
    public let pinnedCount: Int
    public let countsByKind: [ClipKind: Int]
    public let databaseBytes: Int64
    public let blobBytes: Int64

    public init(
        totalCount: Int,
        pinnedCount: Int,
        countsByKind: [ClipKind: Int],
        databaseBytes: Int64,
        blobBytes: Int64
    ) {
        self.totalCount = totalCount
        self.pinnedCount = pinnedCount
        self.countsByKind = countsByKind
        self.databaseBytes = databaseBytes
        self.blobBytes = blobBytes
    }
}

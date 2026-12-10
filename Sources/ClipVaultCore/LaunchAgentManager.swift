import Foundation

public enum LaunchAgentManager {
    public static let label = "com.ellison.clipvault"

    public static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    public static var isEnabled: Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    @discardableResult
    public static func setEnabled(_ enabled: Bool, executablePath: String? = nil) -> Bool {
        if !enabled {
            try? FileManager.default.removeItem(at: plistURL)
            return true
        }

        let exec = executablePath
            ?? Bundle.main.executablePath
            ?? "/Applications/ClipVault.app/Contents/MacOS/ClipVault"

        let dict: [String: Any] = [
            "Label": label,
            "ProgramArguments": [exec],
            "RunAtLoad": true,
            "KeepAlive": false,
            "ProcessType": "Interactive"
        ]

        do {
            try FileManager.default.createDirectory(
                at: plistURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
            try data.write(to: plistURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}

import Foundation
import CryptoKit

public enum ContentClassifier {
    public static func sha256Hex(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func sha256Hex(_ string: String) -> String {
        sha256Hex(Data(string.utf8))
    }

    public static func canonicalHash(kind: ClipKind, plainText: String?, blobHash: String?) -> String {
        switch kind {
        case .image:
            return sha256Hex("image:\(blobHash ?? "")")
        case .file:
            let normalized = (plainText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return sha256Hex("file:\(normalized)")
        case .color:
            let normalized = parseColor(plainText ?? "")?.hexString ?? (plainText ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            return sha256Hex("color:\(normalized)")
        case .link:
            let normalized = (plainText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return sha256Hex("link:\(normalized)")
        case .code, .text:
            return sha256Hex("text:\(plainText ?? "")")
        }
    }

    public static func classifyText(_ rawText: String) -> ClipKind {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .text }

        if parseColor(trimmed) != nil {
            return .color
        }
        if isValidURL(trimmed) != nil {
            return .link
        }
        if looksLikeCode(trimmed) {
            return .code
        }
        return .text
    }

    public static func isValidURL(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains("\n"),
              !trimmed.contains("\r"),
              !trimmed.contains(" "),
              !trimmed.contains("\t")
        else { return nil }

        let lower = trimmed.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://") else { return nil }
        guard let url = URL(string: trimmed),
              let host = url.host,
              !host.isEmpty,
              (host.contains(".") || host == "localhost")
        else { return nil }
        return url
    }

    public static func parseColor(_ rawText: String) -> ParsedColor? {
        let s = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.count >= 4 && s.count <= 48 && !s.contains("\n") else { return nil }

        // #RGB, #RGBA, #RRGGBB, #RRGGBBAA
        if s.hasPrefix("#") {
            let hex = String(s.dropFirst())
            guard hex.allSatisfy({ $0.isHexDigit }) else { return nil }
            switch hex.count {
            case 3:
                let chars = Array(hex)
                guard let r = UInt8(String([chars[0], chars[0]]), radix: 16),
                      let g = UInt8(String([chars[1], chars[1]]), radix: 16),
                      let b = UInt8(String([chars[2], chars[2]]), radix: 16)
                else { return nil }
                return ParsedColor(red: Double(r) / 255.0, green: Double(g) / 255.0, blue: Double(b) / 255.0)
            case 4:
                let chars = Array(hex)
                guard let r = UInt8(String([chars[0], chars[0]]), radix: 16),
                      let g = UInt8(String([chars[1], chars[1]]), radix: 16),
                      let b = UInt8(String([chars[2], chars[2]]), radix: 16),
                      let a = UInt8(String([chars[3], chars[3]]), radix: 16)
                else { return nil }
                return ParsedColor(red: Double(r) / 255.0, green: Double(g) / 255.0, blue: Double(b) / 255.0, alpha: Double(a) / 255.0)
            case 6:
                guard let val = UInt32(hex, radix: 16) else { return nil }
                let r = Double((val >> 16) & 0xFF) / 255.0
                let g = Double((val >> 8) & 0xFF) / 255.0
                let b = Double(val & 0xFF) / 255.0
                return ParsedColor(red: r, green: g, blue: b)
            case 8:
                guard let val = UInt32(hex, radix: 16) else { return nil }
                let r = Double((val >> 24) & 0xFF) / 255.0
                let g = Double((val >> 16) & 0xFF) / 255.0
                let b = Double((val >> 8) & 0xFF) / 255.0
                let a = Double(val & 0xFF) / 255.0
                return ParsedColor(red: r, green: g, blue: b, alpha: a)
            default:
                return nil
            }
        }

        let lower = s.lowercased()
        // rgb(r, g, b) / rgba(r, g, b, a)
        if (lower.hasPrefix("rgb(") || lower.hasPrefix("rgba(")) && lower.hasSuffix(")") {
            guard let openIdx = lower.firstIndex(of: "(") else { return nil }
            let inner = lower[lower.index(after: openIdx)..<lower.index(before: lower.endIndex)]
            let parts = inner.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 3 || parts.count == 4,
                  let r = Double(parts[0]), let g = Double(parts[1]), let b = Double(parts[2]),
                  r >= 0, r <= 255, g >= 0, g <= 255, b >= 0, b <= 255
            else { return nil }
            var a = 1.0
            if parts.count == 4 {
                guard let av = Double(parts[3]), av >= 0, av <= 1 else { return nil }
                a = av
            }
            return ParsedColor(red: r / 255.0, green: g / 255.0, blue: b / 255.0, alpha: a)
        }

        // hsl(h, s%, l%) / hsla(h, s%, l%, a)
        if (lower.hasPrefix("hsl(") || lower.hasPrefix("hsla(")) && lower.hasSuffix(")") {
            guard let openIdx = lower.firstIndex(of: "(") else { return nil }
            let inner = lower[lower.index(after: openIdx)..<lower.index(before: lower.endIndex)]
            let parts = inner.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 3 || parts.count == 4,
                  parts[1].hasSuffix("%"), parts[2].hasSuffix("%"),
                  let h = Double(parts[0]),
                  let sp = Double(parts[1].dropLast()),
                  let lp = Double(parts[2].dropLast()),
                  h >= 0, h <= 360, sp >= 0, sp <= 100, lp >= 0, lp <= 100
            else { return nil }
            var a = 1.0
            if parts.count == 4 {
                guard let av = Double(parts[3]), av >= 0, av <= 1 else { return nil }
                a = av
            }
            let (r, g, b) = hslToRGB(h: h, s: sp / 100.0, l: lp / 100.0)
            return ParsedColor(red: r, green: g, blue: b, alpha: a)
        }

        return nil
    }

    private static func hslToRGB(h: Double, s: Double, l: Double) -> (Double, Double, Double) {
        let c = (1.0 - abs(2.0 * l - 1.0)) * s
        let x = c * (1.0 - abs((h / 60.0).truncatingRemainder(dividingBy: 2.0) - 1.0))
        let m = l - c / 2.0
        let (r1, g1, b1): (Double, Double, Double)
        switch h {
        case 0..<60: (r1, g1, b1) = (c, x, 0)
        case 60..<120: (r1, g1, b1) = (x, c, 0)
        case 120..<180: (r1, g1, b1) = (0, c, x)
        case 180..<240: (r1, g1, b1) = (0, x, c)
        case 240..<300: (r1, g1, b1) = (x, 0, c)
        default: (r1, g1, b1) = (c, 0, x)
        }
        return (r1 + m, g1 + m, b1 + m)
    }

    public static func looksLikeCode(_ text: String) -> Bool {
        // Check JSON object/array
        if (text.hasPrefix("{") && text.hasSuffix("}")) || (text.hasPrefix("[") && text.hasSuffix("]")) {
            if let data = text.data(using: .utf8),
               (try? JSONSerialization.jsonObject(with: data)) != nil {
                return true
            }
        }

        // Check shell command / shebang
        if text.hasPrefix("#!/") || text.hasPrefix("curl ") || text.hasPrefix("git ") || text.hasPrefix("docker ") || text.hasPrefix("kubectl ") || text.hasPrefix("npm ") || text.hasPrefix("brew ") {
            return true
        }

        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        var score = 0

        let strongMarkers = [
            "func ", "struct ", "class ", "enum ", "protocol ", "import ", "export ",
            "def ", "async ", "await ", "return ", "const ", "let ", "var ",
            "SELECT ", "INSERT INTO ", "UPDATE ", "DELETE FROM ", "CREATE TABLE ",
            "package ", "public ", "private ", "fn ", "impl ", "match ",
            "#!/", "```", "<?xml", "<!DOCTYPE", "</div", "</script", "->"
        ]
        for marker in strongMarkers {
            if text.contains(marker) {
                score += 2
                if score >= 3 { return true }
            }
        }

        if lines.count >= 2 {
            let symbolLines = lines.filter { line in
                let t = line.trimmingCharacters(in: .whitespaces)
                return t.hasSuffix("{") || t.hasSuffix("}") || t.hasSuffix(";") || t.hasPrefix("//") || t.hasPrefix("# ") || t.contains(" => ") || t.contains(" := ") || t.contains(" == ") || t.contains(" != ")
            }
            if symbolLines.count >= 2 {
                return true
            }
        }

        return false
    }

    public static func makeSummary(
        kind: ClipKind,
        plainText: String?,
        filePaths: [String] = [],
        imageSize: (Int, Int)? = nil
    ) -> String {
        switch kind {
        case .image:
            if let (w, h) = imageSize, w > 0, h > 0 {
                return "图片 \(w) × \(h)"
            }
            return "图片"
        case .file:
            if filePaths.isEmpty { return "文件" }
            let firstName = URL(fileURLWithPath: filePaths[0]).lastPathComponent
            if filePaths.count == 1 {
                return firstName
            }
            return "\(firstName) 等 \(filePaths.count) 个文件"
        case .color:
            if let color = parseColor(plainText ?? "") {
                return color.hexString
            }
            return (plainText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        case .link:
            let trimmed = (plainText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return String(trimmed.prefix(160))
        case .code, .text:
            let cleaned = (plainText ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "\r\n", with: " ")
                .replacingOccurrences(of: "\n", with: " ↵ ")
                .replacingOccurrences(of: "\t", with: " ")
            let collapsed = cleaned.replacingOccurrences(of: "  +", with: " ", options: .regularExpression)
            if collapsed.isEmpty { return "(空白文本)" }
            return String(collapsed.prefix(160))
        }
    }
}

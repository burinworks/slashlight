import Foundation

public enum TextRules {
    public static func isPlain(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy { s in
            if s.value == 0x200D { return true }
            switch s.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .surrogate, .unassigned: return false
            default: return true
            }
        }
    }

    public static func check(_ text: String, _ field: String, max: Int) throws {
        guard isPlain(text) else { throw ManifestError("\(field): remove line breaks and invisible or direction-changing characters") }
        guard text.count <= max else { throw ManifestError("\(field): keep it under \(max) characters") }
    }
}

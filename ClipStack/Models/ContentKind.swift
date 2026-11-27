import Foundation

/// The user-facing category of a clipboard item.
///
/// Stored as its raw value in persistence, so existing cases must never be renamed.
enum ContentKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case text
    case richText
    case code
    case link
    case image
    case file
    /// A colour literal (`#4A7AF6`, `rgb(…)`, `hsl(…)`). Added in Milestone 4.
    case color

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .text: "Text"
        case .richText: "Rich Text"
        case .code: "Code"
        case .link: "Link"
        case .image: "Image"
        case .file: "File"
        case .color: "Color"
        }
    }

    /// SF Symbol used for this kind across the interface.
    var symbolName: String {
        switch self {
        case .text: "text.alignleft"
        case .richText: "textformat"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .link: "link"
        case .image: "photo"
        case .file: "doc"
        case .color: "paintpalette"
        }
    }

    /// Whether this kind is backed by textual content.
    var isTextual: Bool {
        switch self {
        case .text, .richText, .code, .link, .color: true
        case .image, .file: false
        }
    }
}

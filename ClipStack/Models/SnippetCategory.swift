import Foundation

/// What a snippet is for (Milestone 5). Stored as its raw value, so cases must never be renamed.
///
/// Commands and SQL are stored as code (monospaced, highlighted); prompts may contain
/// `{{placeholders}}` that are filled in before copying (see `PromptTemplate`).
enum SnippetCategory: String, Sendable, CaseIterable, Identifiable, Codable {
    case text
    case command
    case sql
    case prompt

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .text: "Text"
        case .command: "Command"
        case .sql: "SQL"
        case .prompt: "Prompt"
        }
    }

    var pluralName: String {
        switch self {
        case .text: "Text Snippets"
        case .command: "Commands"
        case .sql: "SQL"
        case .prompt: "Prompts"
        }
    }

    var symbolName: String {
        switch self {
        case .text: "text.quote"
        case .command: "terminal"
        case .sql: "cylinder.split.1x2"
        case .prompt: "text.bubble"
        }
    }

    /// The language used for highlighting; `nil` keeps the content's own classification.
    var language: CodeLanguage? {
        switch self {
        case .command: .shell
        case .sql: .sql
        case .text, .prompt: nil
        }
    }
}

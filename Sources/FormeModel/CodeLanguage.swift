/// The languages code can be coloured in. Plain text is the lack of one.
public enum CodeLanguage: String, CaseIterable, Hashable, Sendable {
    case bash, c, cpp, css, go, html, java, javascript, json, kotlin, python, ruby, rust, sql, swift, typescript, xml, yaml

    public static let plainTitle = "Plain text"

    public var title: String {
        switch self {
        case .bash: "Bash"
        case .c: "C"
        case .cpp: "C++"
        case .css: "CSS"
        case .go: "Go"
        case .html: "HTML"
        case .java: "Java"
        case .javascript: "JavaScript"
        case .json: "JSON"
        case .kotlin: "Kotlin"
        case .python: "Python"
        case .ruby: "Ruby"
        case .rust: "Rust"
        case .sql: "SQL"
        case .swift: "Swift"
        case .typescript: "TypeScript"
        case .xml: "XML"
        case .yaml: "YAML"
        }
    }

    /// Other names for it after the backticks in Markdown.
    private var others: [String] {
        switch self {
        case .bash: ["sh", "shell", "zsh", "console", "shellscript"]
        case .c: ["h", "objc", "objective-c"]
        case .cpp: ["c++", "cc", "cxx", "hpp"]
        case .css: ["scss", "less"]
        case .go: ["golang"]
        case .html: ["htm", "xhtml", "vue", "svelte"]
        case .javascript: ["js", "jsx", "mjs", "node"]
        case .json: ["jsonc", "json5"]
        case .kotlin: ["kt", "kts"]
        case .python: ["py", "python3"]
        case .ruby: ["rb"]
        case .rust: ["rs"]
        case .sql: ["postgres", "postgresql", "mysql", "sqlite"]
        case .typescript: ["ts", "tsx"]
        case .xml: ["svg", "plist", "rss"]
        case .yaml: ["yml"]
        default: []
        }
    }

    private static let named: [String: CodeLanguage] = allCases.reduce(into: [:]) { names, language in
        for name in [language.rawValue] + language.others { names[name] = language }
    }

    public init?(named name: String) {
        guard let language = Self.named[name.lowercased()] else { return nil }
        self = language
    }
}

extension Block {
    /// What a code block is written in, or nil for plain text. One this version can't colour keeps its name.
    public var language: String? {
        get { props["language"]?.string }
        set {
            let name = newValue?.trimmingPrefix { $0.isWhitespace }.prefix { $0.isLetter || $0.isNumber || "+#-_.".contains($0) }.lowercased() ?? ""
            props["language"] = name.isEmpty || ["text", "plain", "plaintext", "txt", "none"].contains(name) ? nil : .string(CodeLanguage(named: name)?.rawValue ?? name)
        }
    }
}

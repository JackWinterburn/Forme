import Foundation
import UniformTypeIdentifiers

extension BlockKind {
    /// A card for a web page.
    public static let bookmark = BlockKind("bookmark")
    /// Any file kept with the document, including one that's played or read in place.
    public static let file = BlockKind("file")
}

/// A link shown as a card. What the page said about itself is kept here, so nothing is fetched to show it.
public struct Bookmark: Hashable, Sendable {
    public var address: String
    public var title = ""
    public var description = ""
    /// The name the site gives itself.
    public var site = ""
    /// The name of a file with the page's picture, which the app looks after as it does an image's.
    public var picture: String?

    public init(_ address: String) { self.address = address }

    public init(_ block: Block) {
        address = block.props["url"]?.string ?? ""
        title = block.props["title"]?.string ?? ""
        description = block.props["description"]?.string ?? ""
        site = block.props["site"]?.string ?? ""
        picture = block.source
    }

    func write(to props: inout [String: JSONValue]) {
        for (key, value) in [("url", address), ("title", title), ("description", description), ("site", site), ("source", picture ?? "")] {
            props[key] = value.isEmpty ? nil : .string(value)
        }
    }

    /// Where it leads. Only ever a web page, whatever a pasted block says.
    public var url: URL? {
        guard let url = URL(string: address), ["http", "https"].contains(url.scheme?.lowercased()), url.host()?.isEmpty == false else { return nil }
        return url
    }

    /// Whether anything is known besides the address.
    public var hasDetails: Bool { !title.isEmpty || !description.isEmpty || !site.isEmpty || picture != nil }

    /// The site's name for itself, or its address without the "www".
    public var siteName: String {
        guard site.isEmpty else { return site }
        let host = url?.host() ?? address
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// What to call it: the page's title if there is one.
    public var name: String { title.isEmpty ? address : title }
}

/// A file attached to a document. The file itself is the app's to keep, as with an image.
public struct AttachedFile: Hashable, Sendable {
    public enum Sort: Sendable { case pdf, audio, video, other }

    /// The name it's kept under, which is nobody else's.
    public var source: String
    /// The name it came with.
    public var name: String
    public var bytes = 0
    /// Shown in the text, to be read or played there, instead of only named.
    public var isInline = false
    /// Of a PDF's first page, or a video.
    public var size: Size?
    public var pages: Int?
    /// In seconds.
    public var duration: Double?
    /// The name of a file with a picture from a video.
    public var poster: String?

    public struct Size: Hashable, Sendable {
        public var width: Double, height: Double
        public init(width: Double, height: Double) { (self.width, self.height) = (width, height) }
    }

    public init(_ source: String, name: String, bytes: Int = 0) { (self.source, self.name, self.bytes) = (source, name, bytes) }

    public init(_ block: Block) {
        func number(_ key: String) -> Double? { block.props[key]?.number.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } }
        source = block.source ?? ""
        name = block.props["name"]?.string ?? ""
        bytes = number("bytes").map { Int(min($0, 1e15)) } ?? 0
        isInline = block.props["inline"]?.bool ?? false
        size = number("width").flatMap { width in number("height").map { Size(width: width, height: $0) } }
        pages = number("pages").map { Int(min($0, 1e6)) }
        duration = number("duration")
        poster = block.props["poster"]?.string
    }

    func write(to props: inout [String: JSONValue]) {
        props["source"] = .string(source)
        props["name"] = .string(name)
        props["bytes"] = .number(Double(bytes))
        props["inline"] = isInline ? .bool(true) : nil
        props["width"] = size.map { .number($0.width) }
        props["height"] = size.map { .number($0.height) }
        props["pages"] = pages.map { .number(Double($0)) }
        props["duration"] = duration.map(JSONValue.number)
        props["poster"] = poster.map(JSONValue.string)
    }

    /// What it is, going by its name.
    public var type: UTType? { UTType(filenameExtension: (source as NSString).pathExtension) }

    public var sort: Sort { type.map(Self.sort) ?? .other }

    public static func sort(_ type: UTType) -> Sort {
        type.conforms(to: .pdf) ? .pdf : type.conforms(to: .audio) ? .audio : type.conforms(to: .movie) || type.conforms(to: .video) ? .video : .other
    }

    /// Its name as one a file can have, wherever the block came from.
    public var fileName: String {
        let name = String(name.map { "/:\\".contains($0) || $0.isNewline || $0 == "\0" ? "-" : $0 }.prefix(150)).trimmingCharacters(in: .whitespaces)
        let plain = String(name.drop { $0 == "." }), kept = (source as NSString).pathExtension
        if plain.isEmpty { return kept.isEmpty ? "File" : "File.\(kept)" }
        // What it's kept under says what it really is, unless that wasn't known.
        return ["", "bin", (plain as NSString).pathExtension.lowercased()].contains(kept.lowercased()) ? plain : "\(plain).\(kept)"
    }
}

extension Block {
    public static func bookmark(_ bookmark: Bookmark) -> Block {
        var block = Block(.bookmark)
        bookmark.write(to: &block.props)
        return block
    }

    public static func file(_ file: AttachedFile) -> Block {
        var block = Block(.file)
        file.write(to: &block.props)
        return block
    }

    /// Nil for other kinds. Whatever else is in the block stays there.
    public var bookmark: Bookmark? {
        get { kind == .bookmark ? Bookmark(self) : nil }
        set { newValue?.write(to: &props) }
    }

    /// Nil for other kinds.
    public var file: AttachedFile? {
        get { kind == .file ? AttachedFile(self) : nil }
        set { newValue?.write(to: &props) }
    }

    /// The names of all the files it needs, to go wherever it goes. It can do without some of them, unlike its `sources`. A kind
    /// of your app's own can name more in its `files`.
    public var files: [String] {
        let more = props["files"]?.array?.compactMap(\.string) ?? []
        return ([source, props["poster"]?.string].compactMap(\.self) + more).filter { !$0.isEmpty && !$0.contains("://") } + templateBlocks.flatMap(\.files)
    }

    /// The address, if it's nothing but one link to a web page.
    public var onlyLink: String? {
        guard kind == .paragraph, let link = text.runs.first?.link, text.runs.allSatisfy({ $0.link == link }), Bookmark(link).url != nil else { return nil }
        return link
    }

    /// What it says that nobody wrote in the document: a page's own words, or a file's name.
    var named: [RichText] {
        if let bookmark { return [bookmark.title, bookmark.description, bookmark.site, bookmark.address].filter { !$0.isEmpty }.map { RichText($0) } }
        if let file { return [RichText(file.name)] }
        return []
    }

    /// A bookmark as a link again, or a file as one.
    func link(to address: String) -> RichText {
        let name = bookmark?.name ?? file?.name ?? ""
        return RichText([.init(name.isEmpty ? address : name, link: address.isEmpty ? nil : address)])
    }
}

#if canImport(UIKit)
import FormeModel
import UIKit
import UniformTypeIdentifiers

extension BlockTextView {
    static let blocksType = "com.jackwinterburn.forme.blocks"
    private static let filesType = "com.jackwinterburn.forme.files"
    private static let placesType = "com.jackwinterburn.forme.places"

    /// What's selected, as blocks. Part of one block is just its words.
    var selectedBlocks: [Block] {
        let range = takingFolded(selectedRange)
        guard range.length > 0 else { return [] }
        var blocks = BlockText.blocks(in: textStorage.attributedSubstring(from: range))
        let isPart = blocks.count == 1 && range.length < paragraph(at: range.location).length - 1
        if isPart, blocks[0].kind.isText { blocks[0] = Block(.paragraph, blocks[0].text) }
        return blocks
    }

    override func copy(_ sender: Any?) {
        copy(blocks: selectedBlocks)
    }

    func copy(blocks: [Block]) {
        guard !blocks.isEmpty else { return }
        // As they'd be outside it, in case that's where they're going.
        let blocks = container.flatMap { container in container.block.syncedID.map { _ in blocks.map { $0.shared(in: container.block.id) } } } ?? blocks, list = BlockTree.flatten(blocks)
        var item: [String: Any] = [UTType.html.identifier: HTML.write(blocks)]
        // Plain words for a single block, Markdown for more, which keeps lists and headings readable anywhere.
        item[UTType.utf8PlainText.identifier] = blocks.count == 1 && blocks[0].kind.isText ? blocks[0].text.plain : Markdown.write(blocks)
        if let data = try? JSONEncoder().encode(list) { item[Self.blocksType] = data }
        // Another document has its own files, so take these along.
        let (files, places) = carried(list)
        if !files.isEmpty, let data = try? JSONEncoder().encode(files) { item[Self.filesType] = data }
        if !places.isEmpty, let data = try? JSONEncoder().encode(places) { item[Self.placesType] = data }
        UIPasteboard.general.setItems([item])
    }

    /// A link that arrives as words that lead somewhere, or as its address where only plain text will do.
    static func copy(link address: String, title: String) {
        let blocks = [linked(address, title)]
        var item: [String: Any] = [UTType.utf8PlainText.identifier: address, UTType.html.identifier: HTML.write(blocks)]
        if let data = try? JSONEncoder().encode(blocks) { item[blocksType] = data }
        UIPasteboard.general.setItems([item])
    }

    static func linked(_ address: String, _ title: String) -> Block { Block(.paragraph, RichText([.init(title, link: address)])) }

    override func cut(_ sender: Any?) {
        copy(sender)
        // What was copied out of sight goes too.
        let range = takingFolded(selectedRange)
        if range.length > 0 { join(range, inserting: RichText()) }
    }

    override func paste(_ sender: Any?) {
        let board = UIPasteboard.general
        if info(at: editable(selectedRange).location).kind == .code, let text = board.string { return insert(plain: text) }
        if let blocks = ownBlocks {
            let files = board.data(forPasteboardType: Self.filesType).flatMap { try? JSONDecoder().decode([String: Data].self, from: $0) } ?? [:]
            let places = board.data(forPasteboardType: Self.placesType).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
            take(files, places)
            return insert(copied: blocks, as: board.string)
        }
        if pasteFiles(board) { return }
        let html = Self.html(on: board)
        if let text = board.string, selectedRange.length > 0, let link = Self.address(text, editor?.linkSchemes ?? []), text.contains("://") { return setLink(link, on: editable(selectedRange)) }
        if let text = board.string, insert(address: text) { return }
        if board.hasImages, html == nil, !board.hasStrings {
            for data in Self.images(on: board) { editor?.onImageData?(data) }
            return
        }
        if let html, case let blocks = HTML.read(html), !blocks.isEmpty { return insert(blocks) }
        if let blocks = Self.richText(on: board), !blocks.isEmpty { return insert(blocks) }
        if let text = board.string { insert(markdown: text) }
    }

    /// Puts in blocks copied from a document. A copied link goes on the words selected, not over them.
    func insert(copied blocks: [Block], as text: String?) {
        if selectedRange.length > 0, blocks.count == 1, blocks[0].text.runs.count == 1, let link = blocks[0].text.runs[0].link, link == text { return setLink(link, on: editable(selectedRange)) }
        insert(blocks)
    }

    /// Copied from this document or another.
    private var ownBlocks: [Block]? {
        UIPasteboard.general.data(forPasteboardType: Self.blocksType).flatMap { try? JSONDecoder().decode([Block].self, from: $0) }
    }

    /// Whatever words are on the clipboard, for a table's cell to make what it can of.
    func pastedBlocks() -> [Block]? { ownBlocks ?? Self.html(on: .general).map(HTML.read) }

    override func pasteAndMatchStyle(_ sender: Any?) { if let text = UIPasteboard.general.string { insert(plain: text) } }

    private static func html(on board: UIPasteboard) -> String? {
        switch board.value(forPasteboardType: UTType.html.identifier) {
        case let text as String: text
        case let data as Data: String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16)
        default: nil
        }
    }

    static func images(on board: UIPasteboard) -> [Data] {
        [UTType.png, .jpeg, .heic, .gif, .webP].lazy.compactMap { board.data(forPasteboardType: $0.identifier) }.first.map { [$0] }
            ?? board.images?.compactMap { $0.pngData() } ?? []
    }

    /// Rich text from apps that don't offer HTML. Its look says which words are bold, but not which are headings.
    private static func richText(on board: UIPasteboard) -> [Block]? {
        guard let data = board.data(forPasteboardType: UTType.rtf.identifier),
              let text = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil) else { return nil }
        var lines = [RichText()]
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, range, _ in
            var styles: Set<TextStyle> = []
            let traits = (attributes[.font] as? UIFont)?.fontDescriptor.symbolicTraits ?? []
            if traits.contains(.traitBold) { styles.insert(.bold) }
            if traits.contains(.traitItalic) { styles.insert(.italic) }
            let link = (attributes[.link] as? URL)?.absoluteString ?? attributes[.link] as? String
            if attributes[.underlineStyle] as? Int ?? 0 != 0, link == nil { styles.insert(.underline) }
            if attributes[.strikethroughStyle] as? Int ?? 0 != 0 { styles.insert(.strikethrough) }
            let words = (text.string as NSString).substring(with: range).replacingOccurrences(of: BlockText.object, with: "")
            for (index, part) in words.components(separatedBy: "\n").enumerated() {
                if index > 0 { lines.append(RichText()) }
                lines[lines.count - 1].append(.init(part, styles, link: link.flatMap { address($0) }))
            }
        }
        return lines.map(\.trimmed).filter { !$0.isEmpty }.map { Block(.paragraph, $0) }
    }
}

// MARK: - Dropping

extension BlockTextView: UIDropInteractionDelegate {
    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
        (session.hasItemsConforming(toTypeIdentifiers: [UTType.image.identifier]) && editor?.onImageData != nil) || session.canLoadObjects(ofClass: NSString.self)
            || (editor?.media.take != nil && session.items.contains { FileIntake.isFile($0.itemProvider.registeredTypeIdentifiers) })
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
        if let position = closestPosition(to: session.location(in: self)) { selectedTextRange = textRange(from: position, to: position) }
        return UIDropProposal(operation: .copy)
    }

    func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
        _ = becomeFirstResponder()
        let files = editor?.media.take == nil ? [] : session.items.map(\.itemProvider).filter { FileIntake.isFile($0.registeredTypeIdentifiers) }
        if !files.isEmpty { FileIntake.load(files) { [weak self] urls in self?.took(urls) } }
        for item in session.items {
            let provider = item.itemProvider
            if files.contains(where: { $0 === provider }) { continue }
            if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { [weak self] data, _ in
                    guard let data else { return }
                    Task { @MainActor in self?.editor?.onImageData?(data) }
                }
            } else if provider.canLoadObject(ofClass: NSString.self) {
                _ = provider.loadObject(ofClass: NSString.self) { [weak self] text, _ in
                    guard let text = text as? String else { return }
                    Task { @MainActor in self?.insert(markdown: text) }
                }
            }
        }
    }
}
#endif

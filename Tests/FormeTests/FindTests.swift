#if canImport(UIKit)
import Testing
import UIKit
@testable import Forme

@MainActor @Suite(.serialized)
struct FindTests {
    /// Pears above, in both columns and below, with room between the last two if there are `lines`.
    private func open(lines: Int = 0) -> (typist: Typist, columns: Block) {
        var columns = Block.columns(2)
        columns.setContents([Block(.paragraph, "left pear"), Block(.heading2, "Pear and PEAR")], of: columns.parts[0].id)
        columns.setContents([Block(.paragraph, RichText([.init("a "), .init("pear", [.bold]), .init(" tree")]))], of: columns.parts[1].id)
        let filler = (0..<lines).map { Block(.paragraph, RichText("Line \($0)")) }
        let typist = Typist(BlockTree.flatten([Block(.paragraph, "first pear")] + filler + [columns, Block(.paragraph, "last pear")]))
        typist.window.makeKeyAndVisible()
        layOut(typist)
        return (typist, columns)
    }

    private func layOut(_ typist: Typist) {
        for _ in 0..<2 {
            typist.view.setNeedsLayout()
            typist.view.host?.layoutIfNeeded()
            typist.view.layoutIfNeeded()
            for text in typist.view.partTexts { text.container?.layoutIfNeeded(); text.layoutIfNeeded() }
        }
    }

    private func session(_ typist: Typist) throws -> UIFindSession {
        let find = try #require(typist.view.findInteraction)
        return try #require(typist.view.findInteraction(find, sessionFor: typist.view))
    }

    private func words(_ typist: Typist) -> [String] { typist.editor.document.blocks.filter(\.kind.isText).map(\.text.plain) }

    /// How a match is marked in the text it's in.
    private func mark(_ typist: Typist, _ match: DocumentSearch.Match) -> UIColor? {
        guard let text = typist.editor.text(holding: match.block), let manager = text.textLayoutManager, let range = text.range(of: match.block),
              let start = manager.location(manager.documentRange.location, offsetBy: range.location + match.range.location) else { return nil }
        var color: UIColor?
        manager.enumerateRenderingAttributes(from: start, reverse: false) { _, attributes, place in
            if place.contains(start) { color = attributes[.backgroundColor] as? UIColor }
            return false
        }
        return color
    }

    @Test func findsInReadingOrder() async throws {
        let (typist, columns) = open(), search = typist.view.search, session = try session(typist)
        session.performSearch(query: "pear", options: nil)
        try await Task.sleep(for: .milliseconds(300))
        #expect(session.resultCount == 6)
        var seen: [UUID?] = []
        for _ in 0..<6 {
            session.highlightNextResult(in: .forward)
            seen.append(search.current?.block)
        }
        let blocks = typist.editor.document.blocks.filter(\.kind.isText).map(\.id), order = [blocks[0], blocks[1], blocks[2], blocks[2], blocks[3], blocks[4]]
        // It starts from the caret or just after, and goes round.
        let from = try #require(seen.first.flatMap { $0 }.flatMap(order.firstIndex))
        #expect(seen == Array(order[from...] + order[..<from]), "\(seen)")
        #expect(search.marks.count == 5 && search.marks.values.reduce(0) { $0 + $1.count } == 6)
        layOut(typist)
        let inside = search.marks.filter { id, _ in columns.contents.contains { $0.id == id } }.values.flatMap(\.keys)
        #expect(inside.count == 4 && inside.allSatisfy { mark(typist, $0) != nil })
        var highlighted: [DocumentSearch.Match] = []
        for matches in search.marks.values { for (match, style) in matches where style == .highlighted { highlighted.append(match) } }
        #expect(highlighted.count == 1 && highlighted.first == search.current)
        search.clearAllDecoratedFoundText()
        #expect(inside.allSatisfy { mark(typist, $0) == nil })
    }

    /// The system searches in its own time, which is longer on a busy machine.
    private func wait(_ condition: () -> Bool) async throws { for _ in 0..<100 where !condition() { try await Task.sleep(for: .milliseconds(50)) } }

    @Test func theFindBarUsesIt() async throws {
        let (typist, _) = open(), left = try #require(typist.view.partTexts.first), find = try #require(typist.view.findInteraction)
        _ = left.becomeFirstResponder()
        #expect(!left.canPerformAction(#selector(UIResponder.find(_:)), withSender: nil) && typist.view.canPerformAction(#selector(UIResponder.find(_:)), withSender: nil), "so it goes up to the main text")
        find.searchText = "tree"
        find.presentFindNavigator(showingReplace: false)
        for _ in 0..<40 where find.activeFindSession == nil { try await Task.sleep(for: .milliseconds(50)) }
        let session = try #require(find.activeFindSession as? UITextSearchingFindSession)
        session.performSearch(query: "tree", options: nil)
        try await wait { session.resultCount == 1 }
        session.highlightNextResult(in: .forward)
        #expect(session.resultCount == 1 && session.supportsReplacement)
        // An edit makes it look again.
        typist.editor.change(typist.view.blocks[0].id) { $0.text = "a tree too" }
        try await wait { session.resultCount == 2 }
        #expect(session.resultCount == 2)
        // Replacing goes on to the next.
        typist.editor.change(typist.view.blocks[0].id) { $0.text = "tree tree" }
        try await wait { session.resultCount == 3 }
        #expect(session.resultCount == 3)
        while typist.view.search.current?.range.location != 0 { session.highlightNextResult(in: .forward) }
        session.performSingleReplacement(query: "tree", replacementString: "a tree", options: nil)
        try await wait { words(typist)[0] == "a tree tree" && session.resultCount == 3 }
        #expect(words(typist)[0] == "a tree tree")
        session.highlightNextResult(in: .forward)
        #expect(typist.view.search.current?.range.location == 7, "not the one it just wrote")
        session.replaceAll(searchQuery: "tree", replacementString: "bush", options: nil)
        try await wait { words(typist).first == "a bush bush" && session.resultCount == 0 }
        #expect(words(typist).first == "a bush bush" && words(typist).contains("a pear bush") && session.resultCount == 0)
        typist.editor.run(.undo)
        try await wait { words(typist).first == "a tree tree" && session.resultCount == 3 }
        #expect(words(typist).first == "a tree tree" && session.resultCount == 3)
        session.highlightNextResult(in: .backward)
        find.dismissFindNavigator()
        for _ in 0..<40 where find.activeFindSession != nil { try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: .milliseconds(300))
        let text = typist.editor.text
        #expect(text.string.substring(with: text.selectedRange) == "tree")
        #expect(text.isFirstResponder, "it's where the find bar was, ready to write")
        #expect(typist.view.search.marks.isEmpty)
    }

    @Test func goesToWordsFarAwayAndFoldedAway() throws {
        let (typist, columns) = open(lines: 300), search = typist.view.search, tree = columns.contents[2].id
        for entry in typist.view.embedViews.values { entry.view.removeFromSuperview() }
        typist.view.embedViews = [:]
        #expect(typist.editor.text(holding: tree) == nil, "no view for it yet")
        let match = try #require(search.matches("tree", .caseInsensitive, .contains).first)
        search.decorate(foundTextRange: match, document: nil, usingStyle: .highlighted)
        search.willHighlight(foundTextRange: match, document: nil)
        search.scrollRangeToVisible(match, inDocument: nil)
        layOut(typist)
        let text = try #require(typist.editor.text(holding: tree)), words = try #require(text.visibleBlocks().first)
        #expect(typist.view.bounds.intersects(text.convert(text.frame(of: words.fragment), to: typist.view)) && mark(typist, match) != nil)
        search.finish()
        #expect(typist.editor.text === text && text.string.substring(with: text.selectedRange) == "tree" && mark(typist, match) == nil)

        // Undoing something far off goes there too.
        typist.editor.change(tree) { $0.text = "changed" }
        _ = typist.view.becomeFirstResponder()
        typist.caret(0, 0)
        typist.view.contentOffset.y = 0
        for entry in typist.view.embedViews.values { entry.view.removeFromSuperview() }
        typist.view.embedViews = [:]
        typist.view.place(.init(tree, 2), focus: false)
        #expect(typist.editor.text.isPart && typist.editor.text.selection.start.block == tree && typist.view.contentOffset.y > 1000)

        let heading = Block(.heading1, "Head"), under = Block(.paragraph, "hidden pear")
        let folded = Typist([heading, under])
        folded.editor.folded = [heading.id]
        let hidden = try #require(folded.view.search.matches("pear", [], .contains).first)
        folded.view.search.willHighlight(foundTextRange: hidden, document: nil)
        #expect(folded.editor.folded.isEmpty)
    }

    @Test func opensToggles() throws {
        func toggle() -> [Block] { [Block(.toggle, "Toggle"), Block(.toggle, "Inner", indent: 1), Block(.paragraph, "a pear", indent: 2)] }
        var columns = Block.columns(2), under = Block.columns(2)
        let first = toggle(), inside = toggle(), last = Block(.toggle, "Around columns")
        columns.setContents(inside, of: columns.parts[1].id)
        under.setContents([Block(.paragraph, "a pear")], of: under.parts[1].id)
        under.indent = 1
        let typist = Typist(first + [columns, last, under, Block(.paragraph, "after")]), search = typist.view.search
        typist.window.makeKeyAndVisible()
        layOut(typist)
        let toggles = Set((first + inside).filter { $0.kind == .toggle }.map(\.id) + [last.id])
        typist.editor.folded = toggles
        layOut(typist)
        let matches = search.matches("pear", [], .contains)
        #expect(matches.count == 3, "it finds what's folded away too")
        for (match, open) in zip(matches, [Set(first.prefix(2).map(\.id)), Set(inside.prefix(2).map(\.id)), [last.id]]) {
            let before = typist.editor.folded
            search.willHighlight(foundTextRange: match, document: nil)
            search.scrollRangeToVisible(match, inDocument: nil)
            layOut(typist)
            #expect(before.subtracting(typist.editor.folded) == open, "and opens only what it's in")
            let text = try #require(typist.editor.text(holding: match.block))
            #expect(!text.foldedAway.contains(match.block) && text.visibleBlocks().contains { $0.info.id == match.block } && mark(typist, match) != nil)
        }
    }

    @Test func replacesOneAndAll() throws {
        let (typist, _) = open(), search = typist.view.search, before = words(typist)
        let match = try #require(search.matches("pear", .caseInsensitive, .contains).first { typist.editor.text(holding: $0.block)?.isPart == true })
        search.replace(foundTextRange: match, document: nil, withText: "plum")
        #expect(words(typist) == ["first pear", "left plum", "Pear and PEAR", "a pear tree", "last pear"])
        search.replaceAll(search.matches("pear", .caseInsensitive, .contains), with: "fig")
        #expect(words(typist) == ["first fig", "left plum", "fig and fig", "a fig tree", "last fig"])
        #expect(typist.editor.document.blocks.first { $0.text.plain == "a fig tree" }?.text.runs.map(\.styles) == [[], [.bold], []], "it looks like what it replaced")
        #expect(typist.view.partTexts.map(\.blocks).flatMap(\.self).map(\.text.plain) == ["left plum", "fig and fig", "a fig tree"])
        typist.check()
        typist.editor.run(.undo)
        #expect(words(typist) == ["first pear", "left plum", "Pear and PEAR", "a pear tree", "last pear"], "one step for all of them")
        typist.editor.run(.undo)
        #expect(words(typist) == before && !typist.view.history.canUndo)
        typist.check()
    }

    /// How much of the screen is pale yellow, and how much is bright.
    private func yellow(_ typist: Typist) throws -> (pale: Int, bright: Int) {
        let host = try #require(typist.view.host), format = UIGraphicsImageRendererFormat(), width = 834, height = 400
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { host.layer.render(in: $0.cgContext) }
        var pixels = [UInt8](repeating: 0, count: width * height * 4), found = (pale: 0, bright: 0)
        let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        try #require(context).draw(#require(image.cgImage), in: CGRect(x: 0, y: 0, width: width, height: height))
        for at in stride(from: 0, to: pixels.count, by: 4) where pixels[at] > 240 && pixels[at + 1] > 180 {
            if pixels[at + 2] < 80 { found.bright += 1 } else if pixels[at + 2] < 200 { found.pale += 1 }
        }
        return found
    }

    @Test(arguments: [false, true]) func marksAreDrawnAsTheyChange(inCode: Bool) async throws {
        var typist = open().typist
        if inCode {
            // Code that's coloured is drawn another way.
            func code() -> Block { Block(.code, "let a = 1\n\tlet pear = 2 // pear", props: ["language": .string("swift")]) }
            var columns = Block.columns(2)
            columns.setContents([code()], of: columns.parts[0].id)
            typist = Typist([code(), columns])
            typist.window.makeKeyAndVisible()
            layOut(typist)
        }
        // The colours looked for are those on white.
        typist.window.overrideUserInterfaceStyle = .light
        let search = typist.view.search, matches = search.matches("pear", .caseInsensitive, .contains)
        #expect(matches.count == (inCode ? 4 : 6))
        for match in inCode ? matches : Array(matches.prefix(2)) {
            func draw(_ style: UITextSearchFoundTextStyle) async throws -> (pale: Int, bright: Int) {
                search.decorate(foundTextRange: match, document: nil, usingStyle: style)
                try await Task.sleep(for: .milliseconds(100))
                return try yellow(typist)
            }
            let found = try await draw(.found), at = try await draw(.highlighted), left = try await draw(.found), gone = try await draw(.normal)
            #expect(found.pale > 200 && found.bright == 0)
            #expect(at.bright > 200, "the one the find bar is at stands out")
            #expect(left.pale > 200 && left.bright == 0)
            #expect(gone.pale == 0 && gone.bright == 0)
        }
    }

    @Test func formulas() async throws {
        let typist = Typist([Block(.paragraph, RichText([.init("so "), .equation("x^2 + a"), .init(" is x")]))]), search = typist.view.search
        typist.window.makeKeyAndVisible()
        layOut(typist)
        let matches = search.matches("x", [], .contains)
        #expect(matches.count == 2)
        search.decorate(foundTextRange: matches[0], document: nil, usingStyle: .highlighted)
        try await Task.sleep(for: .milliseconds(100))
        #expect(try yellow(typist).bright > 200, "the formula it's in")
        search.replace(foundTextRange: matches[0], document: nil, withText: "y")
        #expect(typist.editor.document.blocks[0].text.runs.flatMap { $0.equations ?? [] } == ["y^2 + a"])
        search.replaceAll(search.matches("$y", [], .contains), with: "b")
        #expect(words(typist) == ["so b^2 + a$ is x"] && !typist.editor.document.blocks[0].text.runs.contains { $0.styles.contains(.equation) })
        typist.editor.run(.undo)
        #expect(typist.editor.document.blocks[0].text.runs.contains { $0.equations == ["y^2 + a"] })
    }

    /// The last block of a text has one line more than was written, which coloured code used to draw.
    @Test func codeAtTheEndIsDrawnOnce() throws {
        var columns = Block.columns(2)
        let code = Block(.code, "let a = 1\n\tlet pear = 2", props: ["language": .string("swift")])
        columns.setContents([code], of: columns.parts[0].id)
        let typist = Typist([columns])
        typist.window.makeKeyAndVisible()
        layOut(typist)
        let fragment = try #require(typist.view.partTexts.first?.visibleBlocks().first?.fragment)
        #expect(fragment.writtenLines.map(\.characterRange.location) == [0, 10] && fragment.writtenLines.allSatisfy { $0.typographicBounds.width > 50 })
    }

    @Test func wholeWordsAndCapitals() {
        func found(_ query: String, _ words: String, _ method: UITextSearchOptions.WordMatchMethod, _ options: NSString.CompareOptions = .caseInsensitive) -> [Int] {
            DocumentSearch.ranges(of: query, in: words, options, method).map(\.location)
        }
        #expect(found("ear", "ear pear earth Ear", .contains) == [0, 5, 9, 15])
        #expect(found("ear", "ear pear earth Ear", .startsWith) == [0, 9, 15])
        #expect(found("ear", "ear pear earth Ear", .fullWord) == [0, 15])
        #expect(found("ear", "ear pear earth Ear", .fullWord, []) == [0])
        #expect(found("cafe", "🍐 café", .fullWord, [.caseInsensitive, .diacriticInsensitive]) == [3])
        #expect(found("aa", "aaaa", .contains) == [0, 2] && found("", "a", .contains).isEmpty)
    }
}
#endif

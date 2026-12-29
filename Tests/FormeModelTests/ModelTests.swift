import Foundation
import Testing
@testable import FormeModel

private func text(_ blocks: [Block]) -> [String] { blocks.map(\.text.plain) }

struct StorageTests {
    @Test func keepsWhatItDoesNotUnderstand() throws {
        let json = #"{"format":1,"order":{},"deleted":{},"blocks":[{"id":"5AC00000-0000-0000-0000-000000000001","kind":"board","props":{"columns":["To do",{"limit":3}],"open":true}}]}"#
        let document = try JSONDecoder().decode(BlockDocument.self, from: Data(json.utf8))
        #expect(document.blocks[0].kind == BlockKind("board") && !document.blocks[0].kind.isText)
        let again = try JSONDecoder().decode(BlockDocument.self, from: JSONEncoder().encode(document))
        #expect(again == document)
        #expect(again.blocks[0].props["columns"] == .array([.string("To do"), .object(["limit": .number(3)])]))
    }

    @Test func storesStylesAndPlainText() throws {
        let rich = RichText([.init("Plain "), .init("bold", [.bold]), .init(" link", link: "https://a.com")])
        let document = BlockDocument([Block(.paragraph, "Just words"), Block(.todo, rich, indent: 2, props: ["done": .bool(true)])])
        let data = try JSONEncoder().encode(document)
        #expect(String(decoding: data, as: UTF8.self).contains(#""text":"Just words""#))
        #expect(try JSONDecoder().decode(BlockDocument.self, from: data) == document)
    }

    @Test func joinsRunsThatLookTheSame() {
        #expect(RichText([.init("a", [.bold]), .init("", [.italic]), .init("b", [.bold])]).runs == [.init("ab", [.bold])])
        #expect(RichText([.init("one\ntwo", [.bold])]).lines == [RichText([.init("one", [.bold])]), RichText([.init("two", [.bold])])])
    }
}

struct MergeTests {
    private func start(_ words: String...) -> BlockDocument {
        var document = BlockDocument()
        document.update(to: words.map { Block(.paragraph, RichText($0)) }, by: "start")
        return document
    }

    private func change(_ document: BlockDocument, by device: String, _ edit: (inout [Block]) -> Void) -> BlockDocument {
        var document = document, blocks = document.blocks
        edit(&blocks)
        document.update(to: blocks, by: device)
        return document
    }

    private func merged(_ a: BlockDocument, _ b: BlockDocument) -> BlockDocument {
        let result = BlockDocument.merge(a, b)
        #expect(result == BlockDocument.merge(b, a), "the same whichever way round")
        #expect(result == BlockDocument.merge(result, a) && result == BlockDocument.merge(b, result), "nothing new the second time")
        return result
    }

    @Test func aLaterCopyWinsOutright() {
        let base = start("one", "two", "three")
        let later = change(base, by: "mac") { $0[0].text = "ONE"; $0.remove(at: 1); $0.append(Block(.paragraph, "four")) }
        #expect(merged(base, later) == later)
    }

    @Test func changesToDifferentBlocksAreCombined() {
        let base = start("one", "two", "three")
        let mac = change(base, by: "mac") { $0[0].text = "ONE"; $0.insert(Block(.paragraph, "mac"), at: 1) }
        let pad = change(base, by: "pad") { $0[2].text = "THREE"; $0.append(Block(.paragraph, "pad")) }
        #expect(text(merged(mac, pad).blocks) == ["ONE", "mac", "two", "THREE", "pad"])
    }

    @Test func bothVersionsOfTheSameWordsAreKept() {
        let base = start("one", "two")
        let mac = change(base, by: "mac") { $0[0].text = "from the mac" }
        let pad = change(base, by: "pad") { $0[0].text = "from the ipad" }
        let result = merged(mac, pad)
        #expect(Set(text(result.blocks)) == ["from the mac", "from the ipad", "two"] && result.blocks.count == 3)
        #expect(result.blocks.last?.text.plain == "two")
        // Deleting the spare settles it for good.
        let spare = result.blocks[1].id
        let settled = change(result, by: "mac") { $0.removeAll { $0.id == spare } }
        #expect(merged(settled, result) == settled)
        #expect(merged(settled, pad).blocks.count == 2)
    }

    @Test func oneSideCarryingOnTheSentenceIsNotAClash() {
        let base = start("one")
        let mac = change(base, by: "mac") { $0[0].text = "one more" }
        let pad = change(base, by: "pad") { $0[0].text = "one more time" }
        #expect(text(merged(mac, pad).blocks) == ["one more time"])
    }

    @Test func tickingABoxDoesNotCopyIt() {
        let base = start("one")
        let mac = change(base, by: "mac") { $0[0].kind = .todo; $0[0].isDone = true }
        let pad = change(base, by: "pad") { $0[0].kind = .bullet }
        #expect(merged(mac, pad).blocks.count == 1)
    }

    /// Two devices drew on the same drawing. The app merges its file, and what's kept beside that is put together here.
    @Test func thingsWithIdsInOneFileAreAllKept() throws {
        func thing(_ id: String) -> JSONValue { .object(["id": .string(id)]) }
        let first = Block(BlockKind("drawing"), props: ["source": .string("a.ink"), "shapes": .array([thing("one")])])
        var a = BlockDocument(), b: BlockDocument
        a.update(to: [first], by: "a")
        b = a
        var mine = first, theirs = first
        mine.props["shapes"] = .array([thing("one"), thing("two")])
        theirs.props["shapes"] = .array([thing("one"), thing("three")])
        theirs.props["files"] = .array([.string("photo.png")])
        a.update(to: [mine], by: "a")
        b.update(to: [theirs], by: "b")
        let merged = BlockDocument.merge(a, b)
        #expect(merged == BlockDocument.merge(b, a) && merged.blocks.count == 1)
        let ids = Set(try #require(merged.blocks[0].props["shapes"]?.array).compactMap { $0.object?["id"]?.string })
        #expect(ids == ["one", "two", "three"] && merged.blocks[0].files == ["a.ink", "photo.png"])
    }

    @Test func aDatabaseShownTwoWaysIsStillInTheDocumentOnce() {
        let first = Block(.database, props: ["database": .string(UUID().uuidString)])
        var a = BlockDocument(), b: BlockDocument, mine = first, theirs = first
        a.update(to: [first], by: "a")
        b = a
        mine.props["view"] = .object(["layout": .string("board")])
        theirs.props["view"] = .object(["layout": .string("list")])
        a.update(to: [mine], by: "a")
        b.update(to: [theirs], by: "b")
        let merged = BlockDocument.merge(a, b)
        #expect(merged == BlockDocument.merge(b, a) && merged.blocks.count == 1)
    }

    @Test func deletedBlocksStayDeletedUnlessChangedElsewhere() {
        let base = start("one", "two", "three")
        let deleted = change(base, by: "mac") { $0.removeFirst(2) }
        let edited = change(base, by: "pad") { $0[1].text = "still wanted" }
        #expect(text(merged(deleted, edited).blocks) == ["still wanted", "three"])
        #expect(text(merged(deleted, change(base, by: "pad") { $0[2].text = "THREE" }).blocks) == ["THREE"])
    }

    @Test func undoingADeletionBringsTheBlockBackEverywhere() {
        let base = start("one", "two")
        let deleted = change(base, by: "mac") { $0.removeFirst() }
        let undone = change(deleted, by: "mac") { $0.insert(base.blocks[0], at: 0) }
        #expect(text(merged(undone, base).blocks) == ["one", "two"] && text(merged(undone, deleted).blocks) == ["one", "two"])
    }

    @Test func nothingChangingLeavesVersionsAlone() {
        var document = start("one", "two")
        let before = document
        #expect(!document.update(to: before.blocks, by: "mac") && document == before)
    }

    /// Three devices edit at random and swap copies in different orders. They must agree at the end.
    @Test func everyDeviceEndsUpTheSame() {
        var random = Seeded(state: 7)
        for _ in 0..<150 {
            var copies = Array(repeating: start("a", "b", "c", "d"), count: 3)
            for step in 0..<12 {
                let index = Int.random(in: 0..<3, using: &random)
                copies[index] = change(copies[index], by: "device\(index)") { blocks in
                    switch Int.random(in: 0..<4, using: &random) {
                    case 0: blocks.insert(Block(.paragraph, RichText("new \(index)-\(step)")), at: Int.random(in: 0...blocks.count, using: &random))
                    case 1 where !blocks.isEmpty: blocks.remove(at: Int.random(in: 0..<blocks.count, using: &random))
                    case 2 where blocks.count > 1: blocks.swapAt(0, Int.random(in: 1..<blocks.count, using: &random))
                    default: if !blocks.isEmpty { blocks[Int.random(in: 0..<blocks.count, using: &random)].text = RichText("edit \(index)-\(step)") }
                    }
                }
                if Int.random(in: 0..<4, using: &random) == 0 {
                    let other = (index + 1) % 3
                    copies[other] = merged(copies[other], copies[index])
                }
            }
            for _ in 0..<3 { for index in 0..<3 { copies[(index + 1) % 3] = BlockDocument.merge(copies[(index + 1) % 3], copies[index]) } }
            #expect(copies[0] == copies[1] && copies[1] == copies[2])
            #expect(Set(copies[0].blocks.map(\.id)).count == copies[0].blocks.count)
        }
    }

    struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }
}

struct MarkdownTests {
    @Test func readsEveryKind() {
        let blocks = Markdown.read("""
        # Title
        Some **bold** and *italic* words.

        - one
          - deeper
        - [x] done
        1. first
        2. second
        > quoted
        > again

        > [!NOTE]
        > Careful
        ```swift
        let a = 1

        # not a heading
        ```
        ---
        ![A view](view.png)
        """)
        #expect(blocks.map(\.kind) == [.heading1, .paragraph, .bullet, .bullet, .todo, .numbered, .numbered, .quote, .callout, .code, .divider, .image])
        #expect(blocks[1].text.runs == [.init("Some "), .init("bold", [.bold]), .init(" and "), .init("italic", [.italic]), .init(" words.")])
        #expect(blocks[3].indent == 1 && blocks[4].indent == 0 && blocks[4].isDone)
        #expect(blocks[7].text.plain == "quoted\nagain" && blocks[8].text.plain == "Careful")
        #expect(blocks[9].text.plain == "let a = 1\n\n# not a heading" && blocks[11].source == "view.png")
    }

    @Test func comesBackTheSame() {
        let blocks = [
            Block(.heading2, "A * tricky_ [title]"),
            Block(.paragraph, RichText([.init("a "), .init("b", [.bold]), .init("c", [.bold, .italic]), .init(" "), .init("d", [.italic]), .init(" e")])),
            Block(.paragraph, RichText([.init("two", [.underline]), .init("\n"), .init("lines", [.underline]), .init(" "), .init("x = y", [.code]), .init(" "), .init("here", [.highlight, .strikethrough], link: "https://a.com/b")])),
            Block(.paragraph, "- not a list"), Block(.paragraph, "# not a heading"), Block(.paragraph, "snake_case_name and 2 * 3 * 4"),
            Block(.numbered, "one"), Block(.numbered, "one a", indent: 1), Block(.numbered, "two"), Block(.todo, "done", props: ["done": .bool(true)]),
            Block(.quote, "a\nb"), Block(.callout, "note"), Block(.code, "a ``` b\n  c"), Block(.divider),
        ]
        let markdown = Markdown.write(blocks)
        for (read, written) in zip(Markdown.read(markdown), blocks) { #expect(read.hasSameContent(as: written), "\(markdown)") }
        #expect(Markdown.read(markdown).count == blocks.count)
        #expect(markdown.contains("1. one\n    1. one a\n2. two"))
    }

    @Test func leavesOrdinaryWritingAlone() {
        for line in ["snake_case_name", "2 * 3 * 4 = 24", "a ** b", "5 < 6", "[not a link] (really)", "~ ~", "C:\\Users", "* "] {
            #expect(Markdown.parse(line).runs.allSatisfy { $0.styles.isEmpty && $0.link == nil }, "\(line)")
        }
    }

    @Test func nestedStyles() {
        #expect(Markdown.parse("***both***").runs == [.init("both", [.bold, .italic])])
        #expect(Markdown.parse("*a **b** c*").runs == [.init("a ", [.italic]), .init("b", [.bold, .italic]), .init(" c", [.italic])])
        #expect(Markdown.parse("[**go**](https://a.com)").runs == [.init("go", [.bold], link: "https://a.com")])
    }
}

struct HTMLTests {
    @Test func readsAWebPage() {
        let blocks = HTML.read("""
        <html><head><title>No</title><style>p { color: red }</style></head><body><!-- hello -->
        <h1>A &amp; B</h1><p>Some <b>bold</b>, <i>italic</i>
           and <a href="https://a.com">a link</a>.<br>Next</p>
        <ul><li>one<ul><li><p>deeper</p></li></ul></li><li>two</li></ul><ol><li>first</li></ol>
        <blockquote><p>said</p><p>again</p></blockquote><pre><code>a
          b</code></pre><hr><script>alert(1)</script><p><a href="javascript:alert(1)">bad</a></p>
        <table><tr><th>a</th><td>b</td></tr></table></body></html>
        """)
        #expect(blocks.map(\.kind) == [.heading1, .paragraph, .bullet, .bullet, .bullet, .numbered, .quote, .code, .divider, .paragraph, .table])
        #expect(text(blocks) == ["A & B", "Some bold, italic and a link.\nNext", "one", "deeper", "two", "first", "said\nagain", "a\n  b", "", "bad", ""])
        #expect(blocks[10].table == BlockTable([["a", "b"]], hasHeader: true))
        #expect(blocks[3].indent == 1 && blocks[4].indent == 0)
        #expect(blocks[1].text.runs[1] == .init("bold", [.bold]) && blocks[1].text.runs[5].link == "https://a.com")
        #expect(blocks[9].text.runs[0].link == nil)
    }

    @Test func readsGoogleDocsAndTickBoxes() {
        let blocks = HTML.read(#"<b style="font-weight:normal;"><p><span style="font-weight:700">Bold</span><span style="font-weight:400"> not</span></p></b><ul><li><input type="checkbox" checked>done</li><li aria-checked="false">open</li></ul>"#)
        #expect(blocks[0].text.runs == [.init("Bold", [.bold]), .init(" not")])
        #expect(blocks[1].isDone && blocks[2].kind == .todo && !blocks[2].isDone)
    }

    @Test func comesBackTheSame() {
        let blocks = [
            Block(.heading1, "Title"), Block(.paragraph, RichText([.init("a <"), .init("b", [.bold, .code]), .init("c", link: "https://a.com?x=1&y=2")])),
            Block(.bullet, "one"), Block(.bullet, "two", indent: 1), Block(.numbered, "three"), Block(.todo, "done", props: ["done": .bool(true)]),
            Block(.quote, "a\nb"), Block(.callout, "c"), Block(.code, "x\n  y"), Block(.divider), Block(.paragraph, "end"),
        ]
        let again = HTML.read(HTML.write(blocks))
        #expect(again.count == blocks.count && zip(again, blocks).allSatisfy { $0.hasSameContent(as: $1) }, "\(HTML.write(blocks))")
    }

    @Test func survivesNonsense() {
        for html in ["<", "<<<>", "<p", "</p></p>", "<a href='x", "&", "&#;", "&#xZZ;", "<ul><li>", "a < b", "<p>&unknown;</p>"] { _ = HTML.read(html) }
        #expect(text(HTML.read("a < b")) == ["a < b"])
    }
}

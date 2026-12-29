import Foundation
import Testing
@testable import FormeModel

struct BlockTabsTests {
    private func page(_ contents: [[Block]] = [[Block(.paragraph, "a")], [Block(.paragraph, "b")]]) -> [Block] {
        var tabs = Block.tabs(["One", "Two", "Three", "Four"].prefix(contents.count).map { $0 })
        for (part, blocks) in zip(tabs.parts, contents) { tabs.setContents(blocks, of: part.id) }
        return [Block(.paragraph, "above"), tabs, Block(.paragraph, "below")]
    }

    /// Words, with tabs as [One: a b|Two: c].
    private func words(_ blocks: [Block]) -> String {
        BlockTree.nest(blocks).map { block in
            block.kind.isContainer ? "[" + block.parts.map { "\($0.name): " + block.contents(of: $0.id).map(\.text.plain).joined(separator: " ") }.joined(separator: "|") + "]" : block.text.plain
        }.joined(separator: " ")
    }

    private func id(_ text: String, in blocks: [Block]) -> UUID { BlockTree.flatten(blocks).first { $0.text.plain == text }!.id }

    private func change(_ document: BlockDocument, by device: String, _ edit: (inout [Block]) -> Void) -> BlockDocument {
        var document = document, tree = BlockTree.nest(document.blocks)
        edit(&tree)
        document.update(to: tree, by: device)
        return document
    }

    @Test func emptiedTabsStay() {
        var tree = page()
        tree = BlockTree.move([id("a", in: tree)], to: .after(id("below", in: tree)), in: tree)
        #expect(words(tree) == "above [One: |Two: b] below a")
        tree = BlockTree.remove([id("b", in: tree)], from: tree)
        #expect(words(tree) == "above [One: |Two: ] below a")
        tree = BlockTree.move([id("a", in: tree)], to: .after(tree[1].contents[1].id), in: tree)
        #expect(words(tree) == "above [One: |Two: a] below", "in place of the empty block")
        #expect(BlockTree.nest(BlockTree.flatten(tree)) == tree)
        BlockTree.remove(part: tree[1].parts[1].id, of: tree[1].id, in: &tree)
        #expect(words(tree) == "above [One: ] below", "one tab is still tabs")
        BlockTree.remove(part: tree[1].parts[0].id, of: tree[1].id, in: &tree)
        #expect(words(tree) == "above  below")
    }

    @Test func takingThemApartKeepsTheirNames() {
        var tree = page([[Block(.paragraph, "a"), Block(), Block(.paragraph, "c")], [Block()]])
        #expect(BlockTree.dissolve(tree).map(\.text.plain) == ["above", "One", "a", "", "c", "Two", "below"])
        BlockTree.takeApart(tree[1].id, in: &tree)
        #expect(tree.map(\.text.plain) == ["above", "One", "a", "", "c", "Two", "below"] && tree[1].kind == .heading3 && tree.allSatisfy { $0.place == nil })
    }

    @Test func namesAreFoundCountedAndWritten() {
        let tree = page(), document = BlockDocument(tree)
        #expect(document.plainText == "above\nOne\nTwo\na\nb\nbelow" && WordCount(tree).words == 6)
        for blocks in [tree, document.blocks] {
            #expect(Markdown.write(blocks) == "above\n\n### One\n\na\n\n### Two\n\nb\n\nbelow")
            #expect(HTML.write(blocks) == "<p>above</p><h3>One</h3><p>a</p><h3>Two</h3><p>b</p><p>below</p>")
        }
        var unnamed = tree
        unnamed[1].renameTab(unnamed[1].parts[1].id, to: "")
        #expect(unnamed[1].tabTitle(unnamed[1].parts[1].id) == "Tab 2" && unnamed[1].nextTabName == "Tab 3")
        unnamed[1].movePart(unnamed[1].parts[1].id, to: 0)
        #expect(words(unnamed) == "above [: b|One: a] below" && BlockTree.nest(BlockTree.flatten(unnamed)) == unnamed)
    }

    @Test func bothDevicesNamesAreKept() {
        var base = BlockDocument()
        base.update(to: page(), by: "start")
        func rename(_ document: BlockDocument, _ device: String, _ index: Int, _ name: String) -> BlockDocument { change(document, by: device) { $0[1].renameTab($0[1].parts[index].id, to: name) } }
        func merged(_ a: BlockDocument, _ b: BlockDocument) -> String {
            let merged = BlockDocument.merge(a, b)
            #expect(merged == BlockDocument.merge(b, a) && merged == BlockDocument.merge(merged, a) && merged == BlockDocument.merge(b, merged))
            return words(merged.blocks)
        }
        let mac = rename(base, "mac", 0, "Mac"), pad = rename(base, "pad", 1, "Pad")
        #expect(merged(mac, pad) == "above [Mac: a|Pad: b] below")
        #expect(merged(mac, rename(base, "pad", 0, "Pad")) == "above [Mac / Pad: a|Two: b] below")
        #expect(merged(rename(mac, "mac", 0, "Mac again"), rename(base, "pad", 0, "Pad")) == "above [Mac again: a|Two: b] below")
        // Written in on one while it's deleted on the other.
        let gone = change(base, by: "mac") { BlockTree.remove(part: $0[1].parts[1].id, of: $0[1].id, in: &$0) }
        let written = change(base, by: "pad") { let b = self.id("b", in: $0); $0[1].change(b) { $0.text = "more" } }
        #expect(merged(gone, written) == "above [One: a more] below")
    }

    /// Random edits on two devices, with a merge now and then. Nothing goes missing, and they end up the same.
    @Test func everyDeviceEndsUpTheSame() {
        var random = MergeTests.Seeded(state: 23)
        for round in 0..<200 {
            var start = BlockDocument()
            start.update(to: page() + [Block(.paragraph, "x"), Block(.paragraph, "y")], by: "start")
            var copies = [start, start]
            for step in 0..<14 {
                let index = Int.random(in: 0..<2, using: &random)
                copies[index] = change(copies[index], by: "device\(index)") { tree in
                    let words = BlockTree.flatten(tree).filter { !$0.kind.isContainer }, place = tree.firstIndex { $0.kind == .tabs }
                    let any = words.randomElement(using: &random)!.id, other = words.randomElement(using: &random)!.id
                    switch (Int.random(in: 0..<9, using: &random), place) {
                    case (0...1, _): tree = BlockTree.move([any], to: .after(other), in: tree)
                    case (2, let place?): tree[place].renameTab(tree[place].parts.randomElement(using: &random)!.id, to: "Name \(step)")
                    case (3, let place?): let part = tree[place].addPart(at: 1); tree[place].setContents([Block(.paragraph, RichText("tab \(index)-\(step)"))], of: part)
                    case (4, let place?): BlockTree.remove(part: tree[place].parts[0].id, of: tree[place].id, in: &tree)
                    case (5, let place?): tree[place].movePart(tree[place].parts[0].id, to: tree[place].parts.count - 1)
                    case (6, let place?) where step > 9: BlockTree.takeApart(tree[place].id, in: &tree)
                    default:
                        for index in tree.indices {
                            if tree[index].id == any { tree[index].text = RichText("edit \(step)") } else { tree[index].change(any) { $0.text = RichText("edit \(step)") } }
                        }
                    }
                    #expect(BlockTree.nest(BlockTree.flatten(tree)) == tree, "round \(round)")
                }
                if Int.random(in: 0..<4, using: &random) == 0 { copies[1 - index] = BlockDocument.merge(copies[1 - index], copies[index]) }
            }
            let merged = BlockDocument.merge(copies[0], copies[1])
            #expect(merged == BlockDocument.merge(copies[1], copies[0]))
            #expect(merged == BlockDocument.merge(merged, copies[0]) && merged == BlockDocument.merge(copies[1], merged))
            let tidy = BlockTree.tidy(merged.blocks)
            #expect(tidy == BlockTree.tidy(tidy) && Set(tidy.map(\.id)).count == tidy.count)
            #expect(Set(tidy.map(\.id)).isSuperset(of: merged.blocks.map(\.id)), "every block is still there")
        }
    }
}

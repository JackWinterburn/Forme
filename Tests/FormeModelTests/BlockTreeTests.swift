import Foundation
import Testing
@testable import FormeModel

struct BlockTreeTests {
    private typealias Seeded = MergeTests.Seeded

    /// Two columns between two paragraphs.
    private func page(_ left: [Block] = [Block(.paragraph, "l")], _ right: [Block] = [Block(.paragraph, "r")]) -> [Block] {
        var columns = Block.columns(2)
        columns.setContents(left, of: columns.parts[0].id)
        columns.setContents(right, of: columns.parts[1].id)
        return [Block(.paragraph, "above"), columns, Block(.paragraph, "below")]
    }

    /// Words, with columns as [a|b c].
    private func words(_ blocks: [Block]) -> String {
        BlockTree.nest(blocks).map { block in
            block.kind.isContainer ? "[" + block.parts.map { block.contents(of: $0.id).map(\.text.plain).joined(separator: " ") }.joined(separator: "|") + "]" : block.text.plain
        }.joined(separator: " ")
    }

    private func id(_ text: String, in blocks: [Block]) -> UUID { BlockTree.flatten(blocks).first { $0.text.plain == text }!.id }

    @Test func aDocumentIsOneFlatList() throws {
        let tree = page(), document = BlockDocument(tree)
        #expect(document.blocks.map(\.text.plain) == ["above", "", "l", "r", "below"] && document.blocks.allSatisfy { $0.contents.isEmpty })
        #expect(BlockTree.nest(document.blocks) == tree && document.plainText == "above\nl\nr\nbelow")
        let again = try JSONDecoder().decode(BlockDocument.self, from: JSONEncoder().encode(document))
        #expect(again == document && again.blocks[2].place == BlockPlace(container: tree[1].id, part: tree[1].parts[0].id))
        // A document without any is written just as it was.
        #expect(BlockTree.tidy([Block(.paragraph, "a")]).map(\.props) == [[:]])
    }

    @Test func tidiesWhatMergingLeavesBehind() {
        let flat = BlockTree.flatten(page([Block(.paragraph, "a"), Block(.paragraph, "b")], [Block(.paragraph, "c")]))
        func tidied(_ change: (inout [Block]) -> Void) -> String {
            var blocks = flat
            change(&blocks)
            let tidy = BlockTree.tidy(blocks)
            #expect(BlockTree.tidy(tidy) == tidy, "tidy already")
            return words(tidy)
        }
        #expect(tidied { _ in } == "above [a b|c] below")
        #expect(tidied { $0.append($0.remove(at: 2)) } == "above [b a|c] below", "one that strayed")
        #expect(tidied { $0.insert($0.remove(at: 4), at: 0) } == "above [a b|c] below", "one before its container")
        #expect(tidied { $0.insert(Block(.paragraph, "x"), at: 3) } == "above [a b|c] x below", "one that isn't in it")
        #expect(tidied { $0.remove(at: 1) } == "above a b c below", "no container")
        #expect(tidied { $0[1].parts.removeLast() } == "above a b c below", "too few columns")
        #expect(tidied { $0[1].props = [:] } == "above a b c below", "no columns at all")
        #expect(tidied { $0[1].parts.append(BlockPart()) } == "above [a b|c|] below", "an empty column")
        #expect(tidied { $0[1].addPart(at: 0); $0[1].parts.removeLast() } == "above [|a b c] below", "a column gone")
        #expect(tidied { $0[1].place = $0[2].place } == "above [a b|c] below", "a container in itself")
        // The gap is filled with the same block everywhere, and never with one that's in use.
        var gap = flat
        gap.remove(at: 4)
        let filled = BlockTree.tidy(gap)
        #expect(filled == BlockTree.tidy(gap) && filled[4].text.isEmpty)
        var elsewhere = filled
        elsewhere[4].place = nil
        elsewhere[4].text = "moved out"
        #expect(words(elsewhere) == "above [a b|] moved out below" && Set(BlockTree.tidy(elsewhere).map(\.id)).count == 7)
    }

    @Test func movingMakesAndUnmakesColumns() {
        var tree = [Block(.paragraph, "a"), Block(.bullet, "b"), Block(.bullet, "b1", indent: 1), Block(.paragraph, "c"), Block(.paragraph, "d")]
        func move(_ text: String, _ spot: BlockTree.Spot) -> String {
            tree = BlockTree.move([id(text, in: tree)], to: spot, in: tree)
            #expect(BlockTree.nest(BlockTree.flatten(tree)) == tree)
            return words(tree)
        }
        #expect(move("c", .rightOf(id("b", in: tree))) == "a [b b1|c] d")
        let columns = tree[1].id
        #expect(move("a", .part(of: columns, at: 0)) == "[a|b b1|c] d")
        #expect(tree[0].columnWidths.allSatisfy { abs($0 - 1 / 3) < 0.001 })
        #expect(move("d", .after(id("b", in: tree))) == "[a|b d b1|c]")
        #expect(move("a", .before(id("c", in: tree))) == "[b d b1|a c]", "an empty column goes")
        #expect(move("a", .part(of: columns, at: 1)) == "[b d b1|a|c]")
        #expect(move("a", .part(of: columns, at: 3)) == "[b d b1|c|a]", "a whole column moves")
        #expect(move("a", .after(columns)) == "[b d b1|c] a")
        #expect(move("c", .before(columns)) == "c b d b1 a", "one column is none")
        #expect(move("c", .leftOf(id("a", in: tree))) == "b d b1 [c|a]")
        let before = tree
        #expect(BlockTree.move([id("c", in: tree)], to: .after(id("c", in: tree)), in: tree) == before, "nowhere to go")
        #expect(BlockTree.move([id("b", in: tree)], to: .leftOf(id("c", in: tree)), in: tree) == before, "no columns in columns")
    }

    @Test func columnsInColumnsAreLaidOut() {
        var tree = page([Block(.paragraph, "a")], [Block(.paragraph, "b")]) + page([Block(.paragraph, "c")], [Block(.paragraph, "d")])
        tree = BlockTree.move([tree[4].id], to: .after(id("a", in: tree)), in: tree)
        #expect(words(tree) == "above [a c d|b] below above below")
        BlockTree.takeApart(tree[1].id, in: &tree)
        #expect(words(tree) == "above a c d b below above below" && BlockTree.flatten(tree).allSatisfy { $0.place == nil })
    }

    @Test func leavingOnlyBlanksTakesTheColumnsApart() {
        var tree = page([Block(.paragraph, "a")], [Block()])
        tree = BlockTree.move([id("a", in: tree)], to: .after(id("below", in: tree)), in: tree)
        #expect(words(tree) == "above below a")
        var only = [Block.columns(3)]
        BlockTree.remove(part: only[0].parts[0].id, of: only[0].id, in: &only)
        #expect(only[0].parts.count == 2)
        BlockTree.remove(part: only[0].parts[0].id, of: only[0].id, in: &only)
        #expect(only.count == 1 && only[0].kind == .paragraph)
    }

    @Test func copiesKeepTheirBlocksWithThem() {
        let columns = page()[1], copy = columns.renewed()
        #expect(copy.id != columns.id && copy.contents.allSatisfy { $0.place?.container == copy.id } && Set(copy.contents.map(\.id)).isDisjoint(with: columns.contents.map(\.id)))
        #expect(words([columns, copy]) == "[l|r] [l|r]")
        #expect(columns.renewed { $0 == columns.contents[0].id }.id == columns.id)
    }

    @Test func widthsAddUp() {
        var columns = Block.columns(3)
        #expect(columns.columnWidths == [1 / 3.0, 1 / 3.0, 1 / 3.0] && columns.parts.allSatisfy { $0.props.isEmpty })
        columns.columnWidths = [0.5, 0.3, 0.2]
        #expect(columns.columnWidths == [0.5, 0.3, 0.2])
        columns.removePart(columns.parts[2].id)
        #expect(zip(columns.columnWidths, [0.625, 0.375]).allSatisfy { abs($0 - $1) < 0.001 })
        columns.addPart(at: 2)
        #expect(abs(columns.columnWidths.reduce(0, +) - 1) < 0.001 && abs(columns.columnWidths[2] - 1 / 3) < 0.001)
        columns.parts[0].props["width"] = .number(-4)
        #expect(columns.columnWidths.allSatisfy { $0 > 0 })
    }

    // MARK: Two devices

    private func change(_ document: BlockDocument, by device: String, _ edit: (inout [Block]) -> Void) -> BlockDocument {
        var document = document, tree = BlockTree.nest(document.blocks)
        edit(&tree)
        document.update(to: tree, by: device)
        return document
    }

    @Test func mergingEditsInDifferentColumns() {
        var base = BlockDocument()
        base.update(to: page(), by: "start")
        let left = id("l", in: base.blocks), right = id("r", in: base.blocks)
        let mac = change(base, by: "mac") { $0[1].change(left) { $0.text = "LEFT" } }
        let pad = change(base, by: "pad") { $0[1].change(right) { $0.text = "RIGHT" }; $0[1].columnWidths = [0.7, 0.3] }
        let merged = BlockDocument.merge(mac, pad)
        #expect(merged == BlockDocument.merge(pad, mac) && words(merged.blocks) == "above [LEFT|RIGHT] below")
        #expect(BlockTree.nest(merged.blocks)[1].columnWidths == [0.7, 0.3])
        // Taken apart on one while the other goes on writing in it.
        let apart = change(base, by: "mac") { BlockTree.takeApart($0[1].id, in: &$0) }
        #expect(words(BlockDocument.merge(apart, pad).blocks).contains("RIGHT"))
        // Both add a column. Neither is lost, and there aren't two sets of columns.
        let more = change(base, by: "mac") { let part = $0[1].addPart(at: 2); $0[1].setContents([Block(.paragraph, "mac")], of: part) }
        let other = change(base, by: "pad") { let part = $0[1].addPart(at: 0); $0[1].setContents([Block(.paragraph, "pad")], of: part) }
        #expect(words(BlockDocument.merge(more, other).blocks) == "above [pad|l|r|mac] below")
    }

    /// Random edits on two devices, with a merge now and then. Nothing goes missing, and they end up the same.
    @Test func everyDeviceEndsUpTheSame() {
        var random = Seeded(state: 11)
        for round in 0..<200 {
            var start = BlockDocument()
            start.update(to: page() + [Block(.paragraph, "a"), Block(.paragraph, "b"), Block(.paragraph, "c")], by: "start")
            var copies = [start, start]
            for step in 0..<14 {
                let index = Int.random(in: 0..<2, using: &random)
                copies[index] = change(copies[index], by: "device\(index)") { tree in
                    let flat = BlockTree.flatten(tree), words = flat.filter { !$0.kind.isContainer }, containers = tree.filter(\.kind.isContainer)
                    let any = words.randomElement(using: &random)!.id, other = words.randomElement(using: &random)!.id
                    switch Int.random(in: 0..<8, using: &random) {
                    case 0: tree = BlockTree.move([any], to: .after(other), in: tree)
                    case 1: tree = BlockTree.move([any], to: .leftOf(other), in: tree)
                    case 2: if let columns = containers.randomElement(using: &random), columns.parts.count < 5 { tree = BlockTree.move([any], to: .part(of: columns.id, at: Int.random(in: 0...columns.parts.count, using: &random)), in: tree) }
                    case 3: if let columns = containers.randomElement(using: &random) { BlockTree.takeApart(columns.id, in: &tree) }
                    case 4: if let columns = containers.randomElement(using: &random) { BlockTree.remove(part: columns.parts[0].id, of: columns.id, in: &tree) }
                    case 5: tree.insert(Block(.paragraph, RichText("new \(index)-\(step)")), at: 0)
                    default:
                        for index in tree.indices {
                            if tree[index].id == any { tree[index].text = RichText("edit \(step)") } else { tree[index].change(any) { $0.text = RichText("edit \(step)") } }
                        }
                    }
                    if tree.isEmpty { tree = [Block()] }
                    #expect(BlockTree.nest(BlockTree.flatten(tree)) == tree, "round \(round)")
                }
                if Int.random(in: 0..<4, using: &random) == 0 { copies[1 - index] = BlockDocument.merge(copies[1 - index], copies[index]) }
            }
            let merged = BlockDocument.merge(copies[0], copies[1])
            #expect(merged == BlockDocument.merge(copies[1], copies[0]))
            #expect(merged == BlockDocument.merge(merged, copies[0]) && merged == BlockDocument.merge(copies[1], merged))
            let tidy = BlockTree.tidy(merged.blocks)
            #expect(tidy == BlockTree.tidy(tidy))
            #expect(Set(tidy.map(\.id)).isSuperset(of: merged.blocks.filter { !$0.kind.isContainer }.map(\.id)), "every block is still there")
            #expect(Set(tidy.map(\.id)).count == tidy.count)
            for block in BlockTree.nest(tidy) where block.kind.isContainer { #expect(block.parts.count >= 2 && block.parts.allSatisfy { !block.contents(of: $0.id).isEmpty }) }
        }
    }

    // MARK: Export

    @Test func markdownWritesOneColumnAfterAnother() {
        let blocks = page([Block(.numbered, "one"), Block(.numbered, "two")], [Block(.numbered, "one"), Block(.paragraph, "end")])
        let markdown = Markdown.write(blocks)
        #expect(markdown == "above\n\n1. one\n2. two\n\n1. one\n\nend\n\nbelow" && markdown == Markdown.write(BlockTree.flatten(blocks)))
        #expect(Markdown.write([Block(.paragraph, "a"), .columns(2), Block(.paragraph, "b")]).components(separatedBy: "\n").filter { !$0.isEmpty } == ["a", "b"])
    }

    @Test func aContentsListTakesInTheColumns() {
        let blocks = page([Block(.contents), Block(.heading2, "Left")], [Block(.heading1, "Right")])
        for blocks in [blocks, BlockTree.flatten(blocks)] {
            #expect(Markdown.write(blocks) == "above\n\n- [Left](#left)\n- [Right](#right)\n\n## Left\n\n# Right\n\nbelow")
            let html = HTML.write(blocks)
            #expect(html.contains("href=\"#right\"") && html.contains("<h1 id=\"right\">Right</h1>") && html.contains("<h2 id=\"left\">Left</h2>"))
            #expect(html.components(separatedBy: "display:flex").count == 2)
        }
    }

    @Test func removingFromAnywhere() {
        let tree = page([Block(.paragraph, "a"), Block(.paragraph, "b")], [Block(.paragraph, "c")])
        #expect(words(BlockTree.remove([id("a", in: tree), id("above", in: tree)], from: tree)) == "[b|c] below")
        #expect(words(BlockTree.remove([id("c", in: tree)], from: tree)) == "above a b below")
        #expect(words(BlockTree.remove([tree[1].id], from: tree)) == "above below")
        #expect(BlockTree.remove(Set(BlockTree.flatten(tree).map(\.id)), from: tree).map(\.kind) == [.paragraph])
    }

    @Test func htmlIsReadBackAsBlocks() {
        var blocks = page([Block(.heading2, "Title"), Block(.bullet, "one")], [Block(.paragraph, "words")])
        blocks[1].columnWidths = [0.7, 0.3]
        let html = HTML.write(blocks)
        #expect(html.contains("display:flex") && html.contains("flex:0.7"))
        #expect(HTML.read(html).map(\.text.plain) == ["above", "Title", "one", "words", "below"] && HTML.read(html).map(\.kind) == [.paragraph, .heading2, .bullet, .paragraph, .paragraph])
    }
}

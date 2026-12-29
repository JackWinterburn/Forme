#if canImport(UIKit)
import PDFKit
import Testing
import UIKit
@testable import Forme

@MainActor @Suite(.serialized)
struct ContentsEditorTests {
    private static let words = RichText(String(repeating: "Some ordinary words to fill a line or two. ", count: 5))

    /// A contents list, then headings with a few paragraphs each.
    static func book(_ count: Int, paragraphs: Int = 3) -> [Block] {
        [Block(.contents)] + (0..<count).flatMap { index in
            [Block(index % 4 == 0 ? .heading1 : index % 4 == 3 ? .heading3 : .heading2, RichText("Heading \(index)"))] + (0..<paragraphs).map { _ in Block(.paragraph, words) }
        }
    }

    private func view(_ typist: Typist, at index: Int = 0) throws -> ContentsBlockView {
        typist.settle()
        return try #require(typist.view.embedViews[typist.view.blocks[index].id]?.view as? ContentsBlockView)
    }

    private func titles(_ typist: Typist, at index: Int = 0) throws -> [String] {
        let view = try view(typist, at: index)
        view.layoutIfNeeded()
        #expect(view.rows.last.map { abs($0.frame.maxY - view.bounds.height) < 0.5 } ?? true, "as tall as its rows")
        return view.rows.map { $0.accessibilityLabel ?? "" }
    }

    @Test func followsTheHeadings() throws {
        let typist = Typist([Block(.contents), Block(.heading1, "One"), Block(.paragraph, "words"), Block(.heading2, "Two")])
        #expect(try titles(typist) == ["One", "Two"])
        typist.caret(3, 3)
        typist.type(" more")
        #expect(try titles(typist) == ["One", "Two more"])
        typist.type("\n## Three")
        #expect(try titles(typist) == ["One", "Two more", "Three"])
        typist.caret(3, 0)
        typist.editor.run(.moveUp)
        typist.editor.run(.moveUp)
        #expect(try titles(typist) == ["Two more", "One", "Three"])
        typist.editor.run(.delete)
        #expect(try titles(typist) == ["One", "Three"])
        typist.view.history.undo()
        #expect(try titles(typist) == ["Two more", "One", "Three"])
        typist.view.history.redo()
        #expect(try titles(typist) == ["One", "Three"])
        typist.caret(1, 0)
        typist.editor.run(.turnInto(.paragraph))
        #expect(try titles(typist) == ["Three"])
        typist.check()
    }

    @Test func isNoChangeOfItsOwn() throws {
        let typist = Typist(Self.book(3)), before = typist.editor.document
        var changes = 0
        typist.editor.onChange = { changes += 1 }
        _ = try titles(typist)
        typist.caret(1, 0)
        typist.type("A")
        #expect(changes == 1)
        typist.view.history.undo()
        #expect(try !typist.view.history.canUndo && titles(typist).first == "Heading 0")
        #expect(typist.editor.document.blocks[0].version == before.blocks[0].version, "the block itself never changes")
    }

    @Test func takesInHeadingsFromAnotherDevice() throws {
        let typist = Typist(Self.book(2))
        var other = typist.editor.document
        other.update(to: other.blocks + [Block(.heading1, "Theirs")], by: "other")
        typist.editor.merge(other)
        #expect(try titles(typist) == ["Heading 0", "Heading 1", "Theirs"])
        #expect(!typist.view.history.canUndo)
        #expect(typist.editor.document == other, "showing them isn't a change made here")
    }

    @Test func saysSoWhenThereAreNoHeadings() throws {
        let typist = Typist([Block(.contents), Block(.paragraph, "words")])
        #expect(try titles(typist) == [] && view(typist).bounds.height > 20)
        typist.caret(1, 0)
        typist.type("# ")
        #expect(try titles(typist) == ["words"])
    }

    @Test func aTapUnfoldsAndScrolls() throws {
        let typist = Typist(Self.book(12)), heading = typist.view.blocks[4 * 6 + 1]
        typist.editor.folded = [typist.view.blocks[4 * 4 + 1].id]
        #expect(typist.view.foldedAway.contains(heading.id))
        let row = try #require(view(typist).rows.first { $0.heading == heading.id })
        row.sendActions(for: .touchUpInside)
        typist.settle()
        #expect(!typist.view.foldedAway.contains(heading.id))
        let y = try #require(typist.top(of: heading.id))
        #expect((0..<120).contains(y), "\(y)")
    }

    @Test func movesCopiesAndGoesLikeAnyBlock() throws {
        let typist = Typist([Block(.heading1, "One"), Block(.paragraph, "")])
        typist.caret(1, 0)
        typist.type("/toc")
        #expect(typist.view.slash?.menu.shown == [.turnInto(.contents)])
        typist.type("\n")
        #expect(typist.view.blocks.map(\.kind) == [.heading1, .contents, .paragraph] && typist.editor.hasContents)
        #expect(try titles(typist, at: 1) == ["One"])
        typist.caret(1, 0)
        typist.editor.run(.moveUp)
        #expect(try titles(typist) == ["One"])
        typist.editor.run(.duplicate)
        #expect(typist.view.blocks.map(\.kind) == [.contents, .contents, .heading1, .paragraph])
        #expect(try titles(typist, at: 1) == ["One"])
        // As pasting does. The pasteboard itself would stop to ask whether that's allowed.
        let other = Typist()
        other.view.insert(try JSONDecoder().decode([Block].self, from: JSONEncoder().encode(typist.view.blocks)))
        #expect(try titles(other) == ["One"] && titles(other, at: 1) == ["One"])
        typist.editor.run(.delete)
        typist.caret(0, 0)
        typist.editor.run(.delete)
        #expect(!typist.editor.hasContents)
        typist.check()
    }

    // MARK: Staying put

    /// With the list out of sight above, what's being read doesn't move when it grows.
    @Test func growingOutOfSightMovesNothing() async throws {
        let typist = Typist(Self.book(30)), view = typist.view
        typist.settle()
        typist.editor.reveal(view.blocks[4 * 20 + 1].id)
        try await typist.wait()
        let steady = view.blocks[4 * 20 + 2].id, before = try #require(typist.top(of: steady))
        // As from another device: the text above isn't where anybody is looking.
        var other = typist.editor.document
        other.update(to: other.blocks + (0..<5).map { Block(.heading1, RichText("New \($0)")) }, by: "other")
        typist.editor.merge(other)
        try await typist.wait()
        #expect(try abs(#require(typist.top(of: steady)) - before) < 2)

        view.select(.init(view.blocks[4 * 20 + 3].id, 0))
        typist.settle()
        let above = try #require(typist.top(of: steady))
        typist.editor.run(.turnInto(.heading2))
        typist.settle()
        try await typist.wait()
        #expect(try abs(#require(typist.top(of: steady)) - above) < 2)
        view.history.undo()
        try await typist.wait()
        #expect(try abs(#require(typist.top(of: steady)) - above) < 2)
    }

    /// The same with its last rows still showing.
    @Test func growingPartlyOutOfSightMovesNothing() async throws {
        let typist = Typist(Self.book(30)), view = typist.view
        try await typist.wait()
        view.contentOffset.y = try #require(view.embedViews[view.blocks[0].id]).view.frame.maxY - 100
        try await typist.wait()
        view.select(.init(view.blocks[3].id, 0))
        try await typist.wait()
        let steady = view.blocks[2].id, before = try #require(typist.top(of: steady))
        typist.editor.run(.turnInto(.heading2))
        try await typist.wait()
        #expect(try abs(#require(typist.top(of: steady)) - before) < 2)
        view.history.undo()
        try await typist.wait()
        #expect(try abs(#require(typist.top(of: steady)) - before) < 2)
    }

    /// In full view it grows downwards, as anything would.
    @Test func growingInSightPushesTheRestDown() async throws {
        let typist = Typist([Block(.contents), Block(.heading1, "One"), Block(.paragraph, "two"), Block(.paragraph, "three")]), view = typist.view
        try await typist.wait()
        let offset = view.contentOffset.y, top = try #require(typist.top(of: view.blocks[0].id)), below = try #require(typist.top(of: view.blocks[1].id))
        typist.caret(2, 0)
        typist.editor.run(.turnInto(.heading1))
        try await typist.wait()
        #expect(try view.contentOffset.y == offset && typist.top(of: view.blocks[0].id) == top && #require(typist.top(of: view.blocks[1].id)) > below + 20)
    }

    @Test func manyHeadingsAreNotSlow() throws {
        let clock = ContinuousClock()
        var typist: Typist!
        let open = clock.measure { typist = Typist(Self.book(200)); typist.settle() }
        #expect(try titles(typist).count == 200)
        typist.caret(400, 5)
        let plain = clock.measure { typist.type("abcdefghij"); typist.settle() }
        typist.caret(1, 5)
        let heading = clock.measure { typist.type("abcdefghij"); typist.settle() }
        let revision = typist.view.format.outline.revision
        let scroll = clock.measure { for _ in 0..<100 { typist.view.contentOffset.y += 60; typist.settle() } }
        let scrolls = clock.measure { for _ in 0..<1000 { typist.view.host?.rail.follow(typist.view.visibleBlocks()) } }
        print("TIMING open \(open) plain \(plain) heading \(heading) scroll \(scroll) rail with blocks x1000 \(scrolls)")
        #expect(typist.view.format.outline.revision == revision)
        #expect(open < .seconds(3) && plain < .seconds(1.5) && heading < .seconds(2) && scroll < .seconds(2))
    }

    /// The places kept while typing elsewhere are the ones there would be if they were looked for again.
    @Test func placesKeepUpWithTyping() {
        let typist = Typist(Self.book(6)), view = typist.view
        typist.caret(3, 4)
        typist.type("some words\nand more\n- ")
        typist.delete(12)
        typist.caret(2, 3, to: (3, 2))
        typist.type("x")
        view.history.undo()
        view.history.undo()
        let outline = view.format.outline, fresh = BlockOutline()
        fresh.read(view.textStorage, readers: [])
        #expect(fresh.headings == outline.headings)
        for location in stride(from: 0, to: view.string.length, by: 7) { #expect(fresh.index(over: location) == outline.index(over: location), "\(location)") }
    }

    // MARK: Printing

    @Test func aPDFLinksToTheHeadings() throws {
        let renderer = BlockRenderer(BlockDocument(Self.book(60)), width: 483) { _ in nil }
        let slices = renderer.slices(height: 730)
        #expect(slices.allSatisfy { $0.upperBound - $0.lowerBound <= 730.5 })
        let pdf = try #require(PDFDocument(data: renderer.pdf(title: "Test")))
        #expect(pdf.pageCount == slices.count)
        let pages = (0..<pdf.pageCount).compactMap { pdf.page(at: $0) }
        #expect(pages.prefix(3).map { $0.string?.components(separatedBy: "Heading 59").count } == [1, 1, 2] || pages[0].string?.contains("Heading 59") == false, "each row is on one page")
        let links = pages.flatMap { page in page.annotations.map { (page, $0) } }
        #expect(links.count == 60)
        for index in [0, 30, 59] {
            let (page, link) = links[index]
            let words = try #require(page.selection(for: link.bounds.insetBy(dx: 0, dy: 6))?.string)
            #expect(words.hasPrefix("Heading \(index)"))
            let destination = try #require(link.destination ?? (link.action as? PDFActionGoTo)?.destination), target = try #require(destination.page)
            let found = pdf.findString("Heading \(index)", withOptions: []).filter { $0.string == "Heading \(index)" }.last
            #expect(found?.pages.first == target)
            let place = try #require(found).bounds(for: target)
            #expect(destination.point.y >= place.maxY - 6 && destination.point.y < place.maxY + 40, "\(destination.point) \(place)")
        }
    }

    // MARK: Beside the document

    @Test func theRailShowsOnlyWithRoomForIt() throws {
        let typist = Typist(Self.book(8)), rail = try #require(typist.view.host?.rail)
        typist.settle()
        #expect(rail.isHidden, "834 points is only just wider than the words")
        typist.resize(1200)
        #expect(!rail.isHidden && rail.dashed == Array(0..<8))
        let words = typist.view.textContainerInset.left + typist.view.textContainer.size.width
        #expect(rail.frame.minX >= words && rail.frame.maxX <= 1200 - 8)
        rail.open(staying: true)
        #expect(rail.frame.minX >= words + 10 && rail.frame.maxX <= 1200 - 12 && rail.isOpen)
        rail.close()
        typist.editor.set(DocumentSettings.floatingContentsKey, to: .bool(false), name: "Contents")
        typist.settle()
        #expect(rail.isHidden)
        typist.view.history.undo()
        typist.settle()
        #expect(!rail.isHidden)
        typist.editor.floatsContents = false
        typist.settle()
        #expect(rail.isHidden)
        typist.editor.floatsContents = true
        typist.editor.merge({ var other = typist.editor.document; other.update(to: Array(other.blocks.prefix(4)), by: "other"); return other }())
        typist.settle()
        #expect(rail.isHidden, "one heading is no list")
        typist.resize(375)
        #expect(rail.isHidden)
    }

    @Test func theRailFollowsThePage() async throws {
        let typist = Typist(Self.book(12, paragraphs: 5)), rail = try #require(typist.view.host?.rail)
        typist.resize(1200)
        try await typist.wait()
        rail.choose(6)
        try await typist.wait()
        #expect(try rail.current == 6 && (0..<120).contains(#require(typist.top(of: typist.view.blocks[6 * 6 + 1].id))))
        rail.choose(11)
        try await typist.wait()
        #expect(rail.current == 11)
        rail.choose(0)
        try await typist.wait()
        var seen: [Int] = []
        while typist.view.contentOffset.y < typist.view.contentSize.height - typist.view.bounds.height, seen.count < 200 {
            typist.view.contentOffset.y += 150
            typist.settle()
            if let current = rail.current { seen.append(current) }
        }
        #expect(seen == seen.sorted() && Set(seen) == Set(seen[0]...11), "\(seen)")
    }

    @Test func tooManyHeadingsForADashEach() {
        let headings = (0..<200).map { BlockHeading(id: UUID(), level: $0 % 10 == 0 ? 1 : 2, title: "\($0)") }
        #expect(ContentsRail.thinned(headings, to: 300).count == 200)
        #expect(ContentsRail.thinned(headings, to: 60) == Array(stride(from: 0, to: 200, by: 10)))
        #expect((5...8).contains(ContentsRail.thinned(headings, to: 8).count))
    }
}

extension Typist {
    /// Lets the layout catch up.
    func settle() {
        view.setNeedsLayout()
        window.layoutIfNeeded()
        view.layoutIfNeeded()
        view.host?.layoutIfNeeded()
    }

    func wait() async throws {
        for _ in 0..<3 {
            settle()
            try await Task.sleep(for: .milliseconds(60))
        }
    }

    func resize(_ width: CGFloat) {
        window.frame.size.width = width
        view.host?.frame = window.bounds
        settle()
        settle()
    }

    /// How far down the screen a block is, or nil if it isn't laid out there.
    func top(of id: UUID) -> CGFloat? {
        view.visibleBlocks().first { $0.info.id == id }.map { view.frame(of: $0.fragment).minY - view.contentOffset.y }
    }
}
#endif

#if canImport(UIKit)
import PDFKit
import Testing
import UIKit
@testable import Forme

@MainActor @Suite(.serialized)
struct HeaderAndTemplateTests {
    private func picture(_ size: CGSize, _ name: String = UUID().uuidString) throws -> URL {
        let settings = UIGraphicsImageRendererFormat()
        settings.scale = 1
        let data = UIGraphicsImageRenderer(size: size, format: settings).jpegData(withCompressionQuality: 0.8) { output in
            UIColor.systemRed.setFill()
            output.fill(CGRect(x: 0, y: 0, width: size.width, height: size.height / 2))
            UIColor.systemBlue.setFill()
            output.fill(CGRect(x: 0, y: size.height / 2, width: size.width, height: size.height / 2))
        }
        let url = URL.temporaryDirectory.appending(path: "\(name).jpg")
        try data.write(to: url)
        return url
    }

    private func typist(_ blocks: [Block], insets: CGFloat = 96) -> Typist {
        let typist = Typist(blocks)
        typist.editor.offersHeader = true
        typist.view.host?.insets = UIEdgeInsets(top: insets, left: 0, bottom: 64, right: 0)
        typist.view.layoutIfNeeded()
        return typist
    }

    private var long: [Block] { (0..<120).map { Block(.paragraph, RichText("Line \($0) of a page that is long enough to scroll.")) } }

    private func firstLine(_ typist: Typist) throws -> CGFloat {
        typist.view.layoutIfNeeded()
        return typist.view.frame(of: try #require(typist.view.visibleBlocks().first).fragment).minY
    }

    // MARK: Another width

    /// How far down the window a line is.
    private func height(of line: Int, _ typist: Typist) throws -> CGFloat {
        let view = typist.view, manager = try #require(view.textLayoutManager)
        let start = (view.text as NSString).range(of: "Line \(line) of").location
        let place = try #require(manager.location(manager.documentRange.location, offsetBy: start))
        return view.frame(of: try #require(manager.textLayoutFragment(for: place) as? BlockFragment)).minY - view.contentOffset.y
    }

    private var wrapping: [Block] { (0..<120).map { Block(.paragraph, RichText("Line \($0) of a page" + String(repeating: " with words enough to wrap", count: 12))) } }

    private func resize(_ typist: Typist, _ width: CGFloat) {
        typist.window.frame.size.width = width
        typist.view.host?.frame.size.width = width
        typist.window.layoutIfNeeded()
        typist.view.layoutIfNeeded()
    }

    @Test(arguments: [false, true]) func whatIsReadStaysInAnotherWidth(hasCover: Bool) throws {
        let typist = typist(wrapping), view = typist.view
        if hasCover { typist.editor.cover = .colors([.green, .blue]) }
        view.layoutIfNeeded()
        // The top of a paragraph where the first line in sight goes.
        view.contentOffset.y += try height(of: 60, typist) - 96
        view.layoutIfNeeded()
        let before = try height(of: 60, typist), offset = view.contentOffset.y
        #expect(abs(before - 96) < 2)
        for width in [500.0, 834, 420, 834] {
            resize(typist, width)
            #expect(abs(try height(of: 60, typist) - before) < 2, "\(width) wide")
        }
        #expect(abs(view.contentOffset.y - offset) < 2)
    }

    @Test func theCaretStaysInSightInAnotherWidth() throws {
        let typist = typist(wrapping), view = typist.view
        typist.window.makeKeyAndVisible()
        view.becomeFirstResponder()
        view.contentOffset.y += try height(of: 60, typist) - 700
        typist.caret(60, 3)
        view.layoutIfNeeded()
        let before = try height(of: 60, typist)
        #expect(view.isFirstResponder && before > 500)
        for width in [500.0, 834] {
            resize(typist, width)
            #expect(abs(try height(of: 60, typist) - before) < 2, "\(width) wide")
        }
    }

    @Test(arguments: [false, true]) func theTopStaysAtTheTopInAnotherWidth(hasContents: Bool) {
        let headings = (0..<120).map { Block(.heading1, RichText("Section \($0)")) }
        let typist = typist(hasContents ? [Block(.contents)] + headings + wrapping : wrapping)
        if hasContents { typist.editor.cover = .colors([.green, .blue]) }
        typist.view.layoutIfNeeded()
        for width in [500.0, 834] {
            resize(typist, width)
            #expect(typist.view.contentOffset.y == -96)
        }
    }

    @Test func aCoverCarriesOnPastTheSide() {
        let typist = typist([Block(.paragraph, "Pears")]), header = typist.view.header
        #expect(header.cover.beyond.isHidden)
        typist.editor.cover = .colors([.green, .blue])
        typist.view.layoutIfNeeded()
        #expect(!header.cover.beyond.isHidden && header.cover.beyond.frame == header.cover.frame.offsetBy(dx: header.cover.frame.width, dy: 0))
        #expect(!header.takes(CGPoint(x: header.cover.frame.maxX + 20, y: 0)))
    }

    // MARK: Icon and cover

    @Test func iconAndCoverMakeRoomAndUndo() throws {
        let typist = typist([Block(.paragraph, "Pears")]), view = typist.view, header = view.header
        let plain = try firstLine(typist)
        #expect(header.icon.isHidden && header.cover.isHidden && header.addIcon.isHidden)
        typist.editor.icon = "🍐"
        let iconic = try firstLine(typist)
        #expect(iconic > plain + 50 && !header.icon.isHidden && header.icon.title(for: .normal) == "🍐")
        typist.editor.cover = .colors([.green, .blue])
        #expect(try firstLine(typist) > iconic + 50 && !header.cover.isHidden)
        #expect(header.convert(header.cover.frame, to: view).minY == -96 && header.cover.frame.width == view.bounds.width)
        #expect(view.contentOffset.y == -96)
        typist.editor.run(.undo)
        typist.editor.run(.undo)
        #expect(typist.editor.icon == nil && typist.editor.cover == nil)
        #expect(try firstLine(typist) == plain)
        typist.editor.run(.redo)
        #expect(typist.editor.icon == "🍐" && typist.page == ["|Pears"])
        typist.check()
    }

    @Test func whatIsBeingReadStaysPutWhenACoverArrives() throws {
        let typist = typist(long), view = typist.view
        view.contentOffset.y = 900
        view.layoutIfNeeded()
        let top = try #require(view.topBlock)
        var other = typist.editor.document
        other.set(DocumentSettings.coverKey, to: PageCover.colors([.pink]).value, by: "other")
        typist.editor.merge(other)
        view.layoutIfNeeded()
        let now = try #require(view.topBlock)
        #expect(now.id == top.id && abs(now.distance - top.distance) < 1)
        #expect(typist.editor.cover == .colors([.pink]))
    }

    @Test func coverScrollsAwayAndStretches() {
        let typist = typist(long), view = typist.view, cover = view.header.cover
        typist.editor.cover = .colors([.blue])
        view.layoutIfNeeded()
        let height = cover.frame.height
        view.contentOffset.y = 500
        view.layoutIfNeeded()
        #expect(cover.frame.height == height && !cover.convert(cover.bounds, to: view).intersects(view.bounds))
        view.contentOffset.y = -96 - 70
        view.layoutIfNeeded()
        #expect(cover.frame.height == height + 70 && cover.convert(cover.bounds, to: view).minY == view.bounds.minY)
    }

    @Test func aBigPictureIsKeptSmallAndMovesInOneStep() async throws {
        let url = try picture(CGSize(width: 3200, height: 4800))
        defer { try? FileManager.default.removeItem(at: url) }
        let typist = typist([Block(.paragraph, "Pears")]), cover = typist.view.header.cover
        typist.editor.image = { _ in url }
        typist.editor.cover = .picture("a.jpg", position: 0.5)
        typist.view.layoutIfNeeded()
        let image = try #require(cover.subviews.first as? UIImageView)
        for _ in 0..<100 where image.image == nil { try await Task.sleep(for: .milliseconds(50)) }
        #expect(max(try #require(image.image).size.width, image.image?.size.height ?? 0) <= 2400)
        cover.layoutIfNeeded()
        #expect(image.frame.width >= cover.bounds.width && image.frame.minY < 0 && image.frame.maxY > cover.bounds.maxY)

        typist.view.header.moveCover()
        #expect(cover.isMoving)
        cover.beginMoving()
        cover.move(by: 100)
        cover.move(by: 5000)
        #expect(typist.editor.cover == .picture("a.jpg", position: 0.5))
        cover.endMoving()
        #expect(typist.editor.cover == .picture("a.jpg", position: 0))
        typist.editor.run(.undo)
        #expect(typist.editor.cover == .picture("a.jpg", position: 0.5))
        cover.accessibilityDecrement()
        #expect(typist.editor.cover == .picture("a.jpg", position: 0.6))
        _ = typist.view.becomeFirstResponder()
        #expect(!cover.isMoving)
    }

    @Test func theButtonsAreOnlyThereWhenWanted() {
        let typist = typist([Block()]), header = typist.view.header
        typist.view.layoutIfNeeded()
        #expect(!header.addIcon.isHidden && !header.addCover.isHidden)
        typist.type("P")
        typist.view.layoutIfNeeded()
        #expect(header.addIcon.isHidden && header.addCover.isHidden)
        header.pointer(at: CGPoint(x: 200, y: 10))
        #expect(!header.addIcon.isHidden && header.takes(header.convert(CGPoint(x: header.addIcon.frame.midX, y: header.addIcon.frame.midY), to: typist.view)))
        header.pointer(at: CGPoint(x: 200, y: 400))
        #expect(header.addIcon.isHidden)
        typist.editor.offersHeader = false
        header.pointer(at: CGPoint(x: 200, y: 10))
        #expect(header.addIcon.isHidden)
    }

    @Test func thePDFHasThemOnItsFirstPageOnly() throws {
        var document = BlockDocument(long)
        let plain = try #require(PDFDocument(data: BlockRenderer(document, width: 483) { _ in nil }.pdf(title: "a")))
        document.set(DocumentSettings.coverKey, to: PageCover.colors([.blue]).value, by: "a")
        document.set(DocumentSettings.iconKey, to: .string("🍐"), by: "a")
        let renderer = BlockRenderer(document, width: 483) { _ in nil }
        let pdf = try #require(PDFDocument(data: renderer.pdf(title: "a")))
        #expect(pdf.pageCount >= plain.pageCount)
        for number in 0..<120 { #expect(pdf.string?.contains("Line \(number) of") == true) }
        let slices = renderer.slices(height: 730, first: 600)
        #expect(slices[0].upperBound <= 600 && slices.dropFirst().allSatisfy { $0.upperBound - $0.lowerBound <= 730 })
        let first = try #require(pdf.page(at: 0)).thumbnail(of: CGSize(width: 595, height: 842), for: .mediaBox), second = try #require(pdf.page(at: 1)).thumbnail(of: CGSize(width: 595, height: 842), for: .mediaBox)
        #expect(!isWhite(first, at: CGPoint(x: 0.8, y: 0.03)) && isWhite(second, at: CGPoint(x: 0.8, y: 0.03)))
    }

    private func isWhite(_ image: UIImage, at point: CGPoint) -> Bool {
        guard let image = image.cgImage else { return false }
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        let size = CGSize(width: image.width, height: image.height)
        context?.draw(image, in: CGRect(x: -size.width * point.x, y: -size.height * (1 - point.y), width: size.width, height: size.height))
        return pixel[0] > 250 && pixel[1] > 250 && pixel[2] > 250
    }

    // MARK: Template buttons

    @Test func pressingAddsACopyBelowInOneStep() throws {
        let button = Block.template("Day", [Block(.heading2, "Today"), Block(.todo), .image("a.png", width: 10, height: 10)])
        let typist = Typist([Block(.paragraph, "a"), button, Block(.paragraph, "b")])
        typist.view.press(template: button.id)
        #expect(typist.page == ["a", "~", "## Today", "[] |", "img~", "b"])
        typist.view.press(template: button.id)
        #expect(typist.page.count == 9)
        typist.check()
        #expect(typist.editor.count(ofSource: "a.png") == 3)
        #expect(typist.view.blocks[1].hasSameContent(as: button))
        typist.editor.run(.undo)
        typist.editor.run(.undo)
        #expect(typist.view.blocks.map(\.kind) == [.paragraph, .template, .paragraph])
        typist.editor.run(.redo)
        #expect(typist.page == ["a", "~", "## Today", "[] |", "img~", "b"])
        typist.check()
    }

    @Test func itAddsAboveAndIndents() {
        var button = Block.template("Day", [Block(.bullet, "x"), Block(.bullet, "y", indent: 1)], above: true)
        button.indent = 1
        let typist = Typist([Block(.bullet, "a"), button])
        typist.view.press(template: button.id)
        #expect(typist.view.blocks.map(\.indent) == [0, 1, 2, 1] && typist.view.blocks[3].id == button.id)
        typist.check()
    }

    @Test func aTemplateInATemplateIsOnlyCopied() throws {
        let inner = Block.template("Inner", [Block(.paragraph, "deep")]), outer = Block.template("Outer", [inner])
        let typist = Typist([outer])
        typist.view.press(template: outer.id)
        #expect(typist.view.blocks.map(\.text.plain) == ["Outer", "Inner"])
        let copy = typist.view.blocks[1]
        #expect(copy.id != inner.id && copy.templateBlocks.map(\.text.plain) == ["deep"])
        typist.view.press(template: copy.id)
        #expect(typist.view.blocks.map(\.text.plain) == ["Outer", "Inner", "deep"])
        typist.check()
    }

    @Test func itWorksInColumnsAndWithColumns() throws {
        var inside = Block.columns(2), outside = Block.columns(2)
        inside.setContents([Block(.paragraph, "left")], of: inside.parts[0].id)
        let button = Block.template("Two", [inside])
        outside.setContents([button], of: outside.parts[0].id)
        let typist = Typist([button, Block(.paragraph, "after")])
        typist.view.press(template: button.id)
        #expect(typist.view.blocks.map(\.kind) == [.template, .columns, .paragraph])
        #expect(typist.view.blocks[1].contents.first?.text.plain == "left")
        typist.check()

        // In a column, what it adds goes one after another in that column.
        let other = Typist(BlockTree.flatten([outside, Block(.paragraph, "after")]))
        other.view.layoutIfNeeded()
        let text = try #require(other.editor.text(holding: button.id))
        #expect(text !== other.view)
        text.press(template: button.id)
        let columns = other.view.blocks[0]
        #expect(other.view.blocks.map(\.kind) == [.columns, .paragraph])
        #expect(columns.contents(of: columns.parts[0].id).map(\.kind).prefix(2) == [.template, .paragraph])
        other.editor.run(.undo)
        #expect(other.view.blocks[0].contents(of: columns.parts[0].id).map(\.kind) == [.template])
    }

    @Test func itIsEditedAsAWhole() throws {
        let button = Block.template("Day", [Block(.todo, "one")]), typist = Typist([button, Block(.paragraph, "after")])
        var drafts: [TemplateDraft] = []
        typist.editor.onEditTemplate = { drafts.append($0) }
        typist.editor.editTemplate(button.id)
        let draft = try #require(drafts.first)
        #expect(!draft.isChanged && draft.label == "Day")
        draft.save()
        #expect(!typist.editor.state.canUndo)
        draft.label = " Morning \n"
        draft.addsAbove = true
        draft.editor.insert([Block(.todo, "two")])
        #expect(draft.isChanged)
        draft.save()
        let now = try #require(typist.editor.block(button.id))
        #expect(now.text.plain == "Morning" && now.addsAbove && now.templateBlocks.map(\.text.plain).contains { $0.contains("two") })
        typist.editor.run(.undo)
        #expect(try #require(typist.editor.block(button.id)).hasSameContent(as: button))

        // One with nothing in it asks for something, and adds nothing.
        let empty = Block.template("Empty", [])
        typist.editor.insert([empty])
        drafts = []
        let count = typist.view.blocks.count
        typist.view.press(template: empty.id)
        #expect(drafts.count == 1 && typist.view.blocks.count == count)
    }

    @Test func itIsOfferedAndTakesOnlyItsOwnTouches() throws {
        #expect(BlockCommand.insertable.contains(.turnInto(.template)))
        let typist = Typist([Block()])
        typist.editor.onEditTemplate = { _ in }
        typist.editor.run(.turnInto(.template))
        typist.view.layoutIfNeeded()
        let button = try #require(typist.view.blocks.first), view = try #require(typist.view.embedViews[button.id]?.view as? TemplateView)
        view.layoutIfNeeded()
        #expect(button.kind == .template && button.templateBlocks.map(\.kind) == [.todo])
        #expect(typist.view.embed(at: view.convert(CGPoint(x: view.button.frame.midX, y: view.button.frame.midY), to: typist.view)) === view)
        #expect(typist.view.embed(at: view.convert(CGPoint(x: view.bounds.maxX - 5, y: view.bounds.midY), to: typist.view)) == nil)
        view.button.sendActions(for: .touchUpInside)
        #expect(typist.view.blocks.map(\.kind).prefix(2) == [.template, .todo])
        typist.check()
    }
}
#endif

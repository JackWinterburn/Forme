#if canImport(UIKit)
import PDFKit
import Testing
import UIKit
@testable import Forme

@MainActor @Suite(.serialized)
struct ImageTests {
    private func picture(_ size: CGSize = CGSize(width: 600, height: 300)) throws -> String {
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).png")
        try UIGraphicsImageRenderer(size: size).pngData { UIColor.red.setFill(); $0.fill(CGRect(origin: .zero, size: size)) }.write(to: url)
        return url.absoluteString
    }

    private func open(_ image: Block, width: CGFloat = 834) throws -> (Typist, ImageBlockView) {
        let typist = Typist([Block(.paragraph, "a"), image, Block(.paragraph, "b")])
        typist.window.frame.size.width = width
        typist.window.subviews.first?.frame = typist.window.bounds
        typist.window.makeKeyAndVisible()
        return (typist, view(typist))
    }

    private func view(_ typist: Typist) -> ImageBlockView {
        typist.view.superview?.layoutIfNeeded()
        typist.view.setNeedsLayout()
        typist.view.layoutIfNeeded()
        let view = typist.view.embedViews.values.compactMap { $0.view as? ImageBlockView }.first!
        view.layoutIfNeeded()
        return view
    }

    private func image(_ typist: Typist) -> Block { typist.editor.document.blocks[1] }

    @Test func sizesAreAShareOfTheColumn() {
        let plain = Block.image("x", width: 1000, height: 500)
        #expect(ImageEmbed.size(plain, width: 720) == CGSize(width: 720, height: 360) && ImageEmbed.size(.image("x", width: 40, height: 20), width: 720) == CGSize(width: 40, height: 20))
        #expect(ImageEmbed.size(.image("x", width: 1000, height: 2000), width: 720).height == 640, "as before")
        var half = plain
        half.imageScale = 0.5
        for width in [320.0, 720] { #expect(ImageEmbed.size(half, width: width) == CGSize(width: width / 2, height: width / 4)) }
        // However tall, it's never more than a page.
        var tall = Block.image("x", width: 100, height: 1000)
        tall.imageScale = 1
        #expect(abs(ImageEmbed.size(tall, width: 500).height - 700) < 0.01)
        for (align, left) in [(ImageAlignment.left, 0.0), (.center, 180), (.right, 360)] {
            half.imageAlignment = align
            #expect(abs(ImageEmbed.places(half, width: 720, theme: BlockTheme()).picture.minX - left) < 0.01)
        }
    }

    @Test func draggingAnEdgeIsOneStep() throws {
        let (typist, view) = try open(.image(try picture(), width: 1000, height: 500))
        let width = view.bounds.width
        view.beginResizing()
        for step in 1...40 { view.resize(by: -width / 80 * CGFloat(step)) }
        view.endResizing(keeping: true)
        #expect(image(typist).imageScale == 0.5)
        #expect(abs(self.view(typist).picture.frame.width - width / 2) < 1 && abs(view.frame.height - width / 4) < 1)
        typist.editor.run(.undo)
        #expect(image(typist).imageScale == nil && !typist.view.history.canUndo)
        typist.editor.run(.redo)
        #expect(image(typist).imageScale == 0.5)
        // In the middle, both edges move. Neither goes past the column, and it never disappears.
        view.align(.center)
        _ = self.view(typist)
        view.beginResizing(); view.resize(by: width / 8); view.endResizing(keeping: true)
        #expect(image(typist).imageScale == 0.75)
        _ = self.view(typist)
        view.beginResizing(); view.resize(by: 5000); view.resize(by: -5000); view.endResizing(keeping: false)
        #expect(image(typist).imageScale == 0.75)
        view.beginResizing(); view.resize(by: -5000); view.endResizing(keeping: true)
        #expect(image(typist).imageScale == 0.1)
        view.resetSize()
        #expect(image(typist).props["scale"] == nil && image(typist).imageAlignment == .center)
        typist.check()
    }

    @Test func voiceOverCanDoItAll() throws {
        let (typist, view) = try open(.image(try picture(), width: 1000, height: 500))
        #expect(view.picture.accessibilityLabel == "Image" && view.picture.accessibilityTraits.contains(.adjustable) && view.picture.accessibilityValue == "100 per cent of the width")
        view.picture.accessibilityDecrement()
        _ = self.view(typist)
        view.picture.accessibilityDecrement()
        _ = self.view(typist)
        #expect(image(typist).imageScale == 0.8 && view.picture.accessibilityValue == "80 per cent of the width")
        view.picture.accessibilityIncrement()
        #expect(image(typist).imageScale == 0.9)
        typist.editor.change(image(typist).id) { $0.caption = "Words under it" }
        _ = self.view(typist)
        #expect(view.picture.accessibilityLabel == "Words under it")
        typist.editor.change(image(typist).id) { $0.text = "A red box" }
        _ = self.view(typist)
        #expect(view.picture.accessibilityLabel == "A red box" && view.picture.accessibilityCustomActions?.map(\.name).contains("Align centre") == true)
    }

    @Test func writingACaption() async throws {
        let (typist, view) = try open(.image(try picture(), width: 1000, height: 500))
        let height = view.frame.height
        #expect(view.writeCaption() && image(typist).caption == RichText())
        let field = try #require(typist.view.field as? CaptionField)
        #expect(typist.editor.state.isEditing && !typist.editor.state.isInTable && typist.editor.state.kind == .image)
        for character in "A box" { field.insertText(String(character)) }
        field.selectedRange = NSRange(location: 2, length: 3)
        typist.editor.run(.style(.bold))
        #expect(image(typist).caption == RichText([.init("A "), .init("box", [.bold])]) && typist.editor.state.styles == [.bold])
        #expect(self.view(typist).frame.height > height + 15)
        typist.editor.insertLink("app://note", title: "unused")
        #expect(image(typist).caption?.runs.last == .init("box", [.bold], link: "app://note"))
        field.selectedRange = NSRange(location: 2, length: 3)
        field.take([Block(.paragraph, "two"), Block(.paragraph, "lines")], or: nil)
        #expect(image(typist).caption?.plain == "A two lines")
        typist.editor.run(.undo); typist.editor.run(.undo); typist.editor.run(.undo)
        _ = self.view(typist)
        #expect(image(typist).caption == "A box" && field.content == "A box" && typist.view.field === field)
        // Return goes to the block below.
        field.insertText("\n")
        for _ in 0..<20 where typist.view.field != nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(typist.view.isFirstResponder && typist.view.selection == .init(typist.view.blocks[2].id, 0))
        #expect(typist.editor.document.plainText == "a\nA box\nb")
        // Undone all the way, the caption goes, and the caret isn't lost with it.
        view.writeCaption()
        while typist.view.history.canUndo { typist.editor.run(.undo) }
        _ = self.view(typist)
        #expect(image(typist).caption == nil && view.caption == nil && typist.view.isFirstResponder)
        typist.check()
    }

    @Test func anEmptyCaptionDoesNotStay() async throws {
        let (typist, view) = try open(.image(try picture(), width: 1000, height: 500))
        view.writeCaption()
        view.caption?.deleteBackward()
        for _ in 0..<20 where image(typist).caption != nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(image(typist).props["caption"] == nil && typist.view.isFirstResponder && typist.view.selection.start.block == image(typist).id)
        #expect(self.view(typist).caption == nil)
        typist.editor.run(.undo); typist.editor.run(.redo)
        typist.check()
    }

    @Test func aTapSelectsIt() throws {
        var block = Block.image(try picture(), width: 1000, height: 500)
        block.imageScale = 0.4
        let (typist, view) = try open(block)
        #expect(view.grips[0].isHidden && view.grips[1].isHidden)
        view.choose()
        _ = self.view(typist)
        #expect(view.isChosen && !view.grips[0].isHidden && typist.view.isFirstResponder)
        func caret() throws -> CGFloat { try typist.view.caretRect(for: #require(typist.view.selectedTextRange).end).height }
        #expect(try caret() == 0, "its frame shows it's chosen")
        // The page beside a narrow image is still the page.
        #expect(typist.view.embed(at: CGPoint(x: view.frame.minX + 20, y: view.frame.midY)) === view)
        #expect(typist.view.embed(at: CGPoint(x: view.frame.maxX - 20, y: view.frame.midY)) == nil)
        typist.caret(0, 0)
        _ = self.view(typist)
        #expect(!view.isChosen && view.grips[0].isHidden)
        #expect(try caret() > 10)
        // What everything else does to a block, it does to this one, caption and all.
        typist.editor.change(block.id) { $0.caption = "c"; $0.imageAlignment = .right }
        view.choose()
        typist.editor.run(.duplicate)
        let blocks = typist.editor.document.blocks
        #expect(blocks.count == 4 && blocks[2].props == blocks[1].props && blocks[1].caption == "c")
        typist.check()
    }

    @Test func replacingKeepsTheRest() throws {
        var block = Block.image(try picture(), width: 1000, height: 500)
        block.imageScale = 0.4; block.caption = "c"; block.text = "old"
        let (typist, _) = try open(block), source = try picture()
        typist.editor.replaceImage(block.id, with: source, size: CGSize(width: 300, height: 600))
        #expect(image(typist).source == source && image(typist).imageScale == 0.4 && image(typist).caption == "c" && image(typist).text.isEmpty)
        #expect(image(typist).props["height"] == .number(600))
    }

    /// Saccade's tests open it for real, which takes an app.
    @Test func theViewerListensForEsc() throws {
        let typist = Typist(), viewer = ImageViewer(URL(filePath: "/none"), showing: nil, label: "A box", typist.editor)
        #expect(viewer.canBecomeFirstResponder)
        #expect(viewer.keyCommands?.contains { $0.input == UIKeyCommand.inputEscape && $0.wantsPriorityOverSystemBehavior } == true)
    }

    @Test func captionsArePrinted() throws {
        var block = Block.image(try picture(), width: 600, height: 300)
        block.imageScale = 0.5; block.imageAlignment = .right; block.caption = "Under the box"
        let renderer = BlockRenderer(BlockDocument([Block(.paragraph, "a"), block]), width: 451) { URL(string: $0) }
        let pdf = try #require(PDFDocument(data: renderer.pdf(title: "Test")))
        #expect(pdf.page(at: 0)?.string?.contains("Under the box") == true)
    }
}
#endif

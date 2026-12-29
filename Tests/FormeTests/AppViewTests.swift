import FormeModel
import Testing
import UIKit
@testable import Forme

/// The app's own views in a document, such as a database: the fields in them, and changes of height.
@MainActor @Suite(.serialized)
struct AppViewTests {
    private final class Fields: UIView {
        let field = UITextField(frame: CGRect(x: 0, y: 0, width: 200, height: 30))
        init() { super.init(frame: .zero); addSubview(field) }
        required init?(coder: NSCoder) { fatalError() }
    }

    private final class Size { var height: CGFloat = 60 }

    private struct Embed: BlockEmbed {
        let view = Fields(), size = Size()
        var isInteractive: Bool { true }
        func height(_ block: Block, width: CGFloat, theme: BlockTheme) -> CGFloat { size.height }
        func makeView(_ block: Block, editor: BlockEditor) -> UIView { view }
        func draw(_ block: Block, in rect: CGRect, theme: BlockTheme, image: (String) -> URL?) {}
    }

    private struct Shown {
        let editor: BlockEditor, embed: Embed, block: Block, window: UIWindow
        @MainActor init() {
            embed = Embed()
            block = Block(.database)
            editor = BlockEditor(BlockDocument([Block(.paragraph, "Above"), block, Block(.paragraph, "Below")]), device: "test", embeds: [.database: embed])
            let host = BlockEditorHost(editor.view)
            window = UIWindow(frame: CGRect(x: 0, y: 0, width: 834, height: 1194))
            window.addSubview(host)
            host.frame = window.bounds
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
        }
    }

    @Test func theDocumentCanTakeTheCaretFromAField() {
        let shown = Shown()
        #expect(shown.embed.view.field.becomeFirstResponder())
        shown.editor.focus()
        #expect(shown.editor.text.isFirstResponder && !shown.embed.view.field.isFirstResponder)
    }

    @Test func aTallerBlockMovesWhatsBeneathIt() throws {
        let shown = Shown()
        func below() throws -> CGFloat { try #require(shown.editor.text.visibleBlocks().last).fragment.layoutFragmentFrame.minY }
        let before = try below()
        shown.embed.size.height = 160
        shown.editor.remeasure([shown.block.id])
        shown.window.layoutIfNeeded()
        #expect(try below() == before + 100)
    }

    @Test func aViewOfTheAppsGoesAboveTheWords() throws {
        let shown = Shown()
        func first() throws -> CGFloat { try #require(shown.editor.text.visibleBlocks().first).fragment.layoutFragmentFrame.minY + shown.editor.text.textContainerInset.top }
        let before = try first(), view = UIView()
        shown.editor.headerView = (view, { _ in 120 })
        shown.window.layoutIfNeeded()
        let after = try first()
        #expect(view.superview != nil && view.frame.height == 120 && after >= before + 120)
    }
}

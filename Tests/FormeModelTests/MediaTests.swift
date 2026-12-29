import Foundation
import Testing
@testable import FormeModel

struct MediaTests {
    private let page = URL(string: "https://www.example.com/a/b")!

    private var bookmark: Block {
        var bookmark = Bookmark("https://www.example.com/a/b")
        (bookmark.title, bookmark.description, bookmark.site, bookmark.picture) = ("Herons", "Tall birds", "Example", "one.jpg")
        return .bookmark(bookmark)
    }

    private var film: Block {
        var file = AttachedFile("0A.mov", name: "My film (1).mov", bytes: 1200)
        (file.isInline, file.size, file.duration, file.poster) = (true, .init(width: 1920, height: 1080), 12.5, "0B.jpg")
        return .file(file)
    }

    @Test func bothComeBackTheSame() throws {
        for block in [bookmark, film] {
            let again = try JSONDecoder().decode(Block.self, from: JSONEncoder().encode(block))
            #expect(again == block && again.bookmark == block.bookmark && again.file == block.file)
        }
        #expect(bookmark.files == ["one.jpg"] && film.files == ["0A.mov", "0B.jpg"] && Block(.image, props: ["source": .string("https://a.b/c.png")]).files.isEmpty)
        // What a newer version put there stays.
        var block = film
        block.props["later"] = .bool(true)
        block.file?.isInline = false
        #expect(block.props["later"] == .bool(true) && block.props["inline"] == nil && block.file?.name == "My film (1).mov")
        #expect(film.file?.sort == .video && AttachedFile("a.pdf", name: "").sort == .pdf && AttachedFile("a.mp3", name: "").sort == .audio && AttachedFile("a.zip", name: "").sort == .other)
    }

    @Test func oddBlocksDoNoHarm() {
        let block = Block(.file, props: ["bytes": .number(.infinity), "width": .number(-4), "height": .number(0), "pages": .number(1e300), "duration": .number(.nan), "name": .number(3)])
        #expect(block.file?.bytes == 0 && block.file?.size == nil && block.file?.duration == nil && block.file?.pages == 1_000_000)
        #expect(AttachedFile("a.pdf", name: "../../etc/pass:wd").fileName == "-..-etc-pass-wd.pdf")
        #expect(AttachedFile("a.pdf", name: "").fileName == "File.pdf" && AttachedFile("a.pdf", name: "Report.pdf").fileName == "Report.pdf")
        #expect(Bookmark("javascript:alert(1)").url == nil && Bookmark("file:///etc/passwd").url == nil && Bookmark("").url == nil && Bookmark("https://a.b").url != nil)
    }

    @Test func theyAreFoundButNotCountedAsWritten() {
        let document = BlockDocument([bookmark, film])
        for word in ["Herons", "Tall birds", "Example", "My film"] { #expect(document.plainText.contains(word)) }
        #expect(WordCount(document.blocks).words == 0)
    }

    @Test func exportsLinkToThem() {
        #expect(Markdown.write([bookmark]) == "[Herons](https://www.example.com/a/b)\\\nTall birds")
        #expect(Markdown.write([film]) { _ in "files/My film (1).mov" } == "[My film (1).mov](files/My%20film%20%281%29.mov)")
        #expect(Markdown.write([film]) { _ in "" } == "My film (1).mov")
        #expect(Markdown.write([.bookmark(Bookmark("https://a.b/c_(d)"))]) == "[https://a.b/c\\_(d)](https://a.b/c_%28d%29)")
        #expect(HTML.write([bookmark]) == "<p><a href=\"https://www.example.com/a/b\">Herons</a></p>")
        #expect(HTML.write([film]) == "<p>My film (1).mov</p>" && HTML.write([film], image: { "files/\($0)" }).contains("href=\"files/0A.mov\""))
        // A link once it's read back.
        #expect(Markdown.read(Markdown.write([bookmark])).first?.text.runs.first == .init("Herons", link: "https://www.example.com/a/b"))
    }

    @Test func onlyALinkByItselfCanBeABookmark() {
        #expect(Block(.paragraph, RichText([.init("Herons", link: "https://a.b")])).onlyLink == "https://a.b")
        #expect(Block(.paragraph, RichText([.init("See "), .init("Herons", link: "https://a.b")])).onlyLink == nil)
        #expect(Block(.paragraph, RichText([.init("Mail", link: "mailto:a@b.c")])).onlyLink == nil && Block().onlyLink == nil)
    }

    @Test func aPageLookedUpOnTwoDevicesIsOneBookmark() {
        var a = BlockDocument()
        a.update(to: [.bookmark(Bookmark("https://a.b"))], by: "one")
        var b = a, first = a.blocks, second = a.blocks
        first[0].bookmark?.title = "One"
        second[0].bookmark?.title = "Two"
        a.update(to: first, by: "one")
        b.update(to: second, by: "two")
        let merged = BlockDocument.merge(a, b)
        #expect(merged.blocks.count == 1 && merged == BlockDocument.merge(b, a))
    }

    // MARK: Reading a page

    @Test func aPageSaysWhatItIs() {
        let details = PageDetails(html: """
        <!doctype html><html><head><!-- <title>No</title> --><script>var a = "<title>Nor this</title>"</script>
        <title>Plain &amp; simple</title><meta property="og:title" content="Herons &#39;n&#39; &lt;b&gt;storks&lt;/b&gt;">
        <meta name='description' content='Tall\n   birds'><META PROPERTY="og:site_name" CONTENT="Example"><meta property=og:image content="/pic.png?a=1&amp;b=2">
        </head><body><meta property="og:title" content="Late"></body></html>
        """, at: page)
        #expect(details.title == "Herons 'n' <b>storks</b>", "its tags are only words")
        #expect(details.description == "Tall birds" && details.site == "Example")
        #expect(details.picture?.absoluteString == "https://www.example.com/pic.png?a=1&b=2")
    }

    @Test func aPoorPageStillGivesWhatItHas() {
        #expect(PageDetails(html: "<title>Cut sho", at: page).title == "Cut sho")
        #expect(PageDetails(html: "", at: page) == PageDetails() && PageDetails(html: "a < b <", at: page) == PageDetails())
        #expect(PageDetails(html: "<title>\u{202E}desrever\u{0}</title><meta property='og:image' content='javascript:x'>", at: page).title == "desrever")
        #expect(PageDetails(html: "<meta property='og:image' content='file:///etc/passwd'>", at: page).picture == nil)
        #expect(PageDetails(html: "<title>\(String(repeating: "long ", count: 500))</title>", at: page).title.count <= 301)
        // Tags that never end aren't gone over again and again.
        let start = ContinuousClock.now
        _ = PageDetails(html: String(repeating: "<a b=", count: 200_000), at: page)
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test func aTemplateButtonKnowsTheFilesItWouldAdd() {
        var film = AttachedFile("a.mov", name: "Herons.mov"), bookmark = Bookmark("https://a.example")
        (film.poster, bookmark.title, bookmark.picture) = ("b.jpg", "Estuary", "c.jpg")
        let button = Block.template("Add both", [.file(film), .bookmark(bookmark)])
        #expect(button.files == ["a.mov", "b.jpg", "c.jpg"])
        #expect(button.texts.map(\.plain).contains("Herons.mov") && button.texts.map(\.plain).contains("Estuary"))
        #expect(WordCount([button]).words == 2)
    }
}

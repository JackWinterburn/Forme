import Foundation
import Testing
@testable import FormeModel

struct ColourTests {
    @Test func wordsHaveOneColourAndOneBackground() {
        var styles: Set<TextStyle> = [.bold, .highlight, TextStyle(rawValue: "color:teal")]
        styles.put(.text(.red))
        #expect(styles == [.bold, .highlight, .color(.red)], "a colour from a newer version gives way too")
        styles.put(.text(.blue)); styles.put(.background(.green))
        #expect(styles == [.bold, .color(.blue), .background(.green)], "the highlight has gone")
        styles.put(.highlight)
        #expect(styles == [.bold, .color(.blue), .highlight])
        styles.put(.text(nil)); styles.put(.background(nil))
        #expect(styles == [.bold, .highlight], "the usual background leaves a highlight alone")
    }

    @Test func choicesAreRememberedByName() {
        for choice in ColorChoice.allForTests where choice.color != nil { #expect(choice.style.flatMap { ColorChoice($0.rawValue) } == choice) }
        #expect(ColorChoice("bold") == nil && ColorChoice.text(nil).style == nil)
        #expect(ColorChoice.background(.gray).title == "Grey background" && ColorChoice.text(nil).title == "Default colour")
    }

    @Test func htmlCarriesColours() {
        var paragraph = Block(.paragraph, RichText([.init("a "), .init("red", [.color(.red), .bold]), .init("b", [.background(.yellow)]), .init("link", [.color(.green)], link: "https://a.com")]))
        paragraph.background = .blue
        var bullet = Block(.bullet, "x"), quote = Block(.quote, "said\nagain"), callout = Block(.callout, "careful"), plain = Block(.callout, "no icon")
        bullet.color = .purple
        (quote.color, quote.background) = (.gray, .pink)
        (callout.icon, callout.background) = (.emoji("⚠️"), .orange)
        plain.icon = .none
        let blocks = [paragraph, bullet, quote, Block(.paragraph, "gap"), callout, Block(.paragraph, "gap"), plain, Block(.heading2, "End")]
        let html = HTML.write(blocks), again = HTML.read(html)
        #expect(again.count == blocks.count && zip(again, blocks).allSatisfy { $0.hasSameContent(as: $1) }, "\(html)\n\(again)")
    }

    @Test func htmlTakesOnlyOurColours() {
        let blue = HTML.write([Block(.paragraph, RichText([.init("x", [.color(.blue)])]))])
        #expect(blue.contains("color:#2468A8"))
        func styles(_ css: String) -> Set<TextStyle> { HTML.read("<p><span style=\"\(css)\">x</span></p>")[0].text.runs[0].styles }
        #expect(styles("color: rgb(36, 104, 168)") == [.color(.blue)] && styles("COLOR:#2569a7; background-color: rgba(220,235,248,1)") == [.color(.blue), .background(.blue)])
        for css in ["color:#000", "color: red", "color:#0000ff", "background:url(x.png)", "color:rgba(36,104,168,0.5)", "color:#zzzzzz", "color:"] { #expect(styles(css).isEmpty, "\(css)") }
        #expect(HTML.read("<span style=\"color:#2468A8\">a<span style=\"color:#B73831\">b</span></span>")[0].text.runs.map(\.styles) == [[.color(.blue)], [.color(.red)]])
        #expect(HTML.read("<aside data-icon=\"<script>\">x</aside>")[0].icon == .symbol("<script>"), "an odd name is only a name")
    }

    @Test func markdownIsPlain() {
        let text = RichText([.init("a", [.bold, .color(.red)]), .init("b", [.bold]), .init("c", [.code, .color(.red)]), .init("d", [.code, .background(.blue)])])
        #expect(Markdown.write([Block(.paragraph, text, props: ["background": .string("red")])]) == "**ab**`cd`")
    }

    @Test func calloutIcons() throws {
        var block = Block(.callout, "x")
        #expect(block.icon == .usual && block.props.isEmpty)
        for icon in [CalloutIcon.none, .symbol("star"), .emoji("👩🏽‍🔬")] {
            block.icon = icon
            #expect(try JSONDecoder().decode(Block.self, from: JSONEncoder().encode(block)).icon == icon)
        }
        block.icon = .symbol("lightbulb")
        #expect(block.props.isEmpty, "the usual one isn't written down")
    }

    @Test func everythingCanBeRead() {
        func light(_ hex: Int) -> Double {
            let parts = [16, 8, 0].map { shift -> Double in
                let value = Double(hex >> shift & 0xFF) / 255
                return value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]
        }
        func contrast(_ a: Int, _ b: Int) -> Double { (max(light(a), light(b)) + 0.05) / (min(light(a), light(b)) + 0.05) }
        for color in BlockColor.allCases {
            #expect(contrast(color.text.light, 0xFFFFFF) >= 4.5 && contrast(color.text.dark, 0) >= 4.5, "\(color) on the page")
            for behind in BlockColor.allCases {
                #expect(contrast(color.text.light, behind.backgroundShades.light) >= 4.5 && contrast(color.text.dark, behind.backgroundShades.dark) >= 4.5, "\(color) on \(behind)")
            }
        }
    }
}

extension ColorChoice {
    static var allForTests: [ColorChoice] { BlockColor.allCases.flatMap { [.text($0), .background($0)] } }
}

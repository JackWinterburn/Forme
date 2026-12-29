import Foundation
import Testing
@testable import FormeModel

struct SettingsTests {
    @Test func differentSettingsAreCombinedEitherWayRound() {
        var a = BlockDocument([Block(.paragraph, "One")])
        a.set("font", to: .string("serif"), by: "a")
        var b = a
        a.set("wide", to: .bool(true), by: "a")
        b.set("font", to: .string("mono"), by: "b")
        let merged = BlockDocument.merge(a, b)
        #expect(merged.settings["wide"] == .bool(true))
        #expect(merged.settings["font"] == .string("mono"))
        #expect(merged == BlockDocument.merge(b, a))
    }

    @Test func theSameSettingChangedApartIsSettledAlikeEverywhere() {
        var a = BlockDocument(), b = BlockDocument()
        a.set("font", to: .string("serif"), by: "a")
        b.set("font", to: .string("mono"), by: "b")
        #expect(BlockDocument.merge(a, b).settings == BlockDocument.merge(b, a).settings)
    }

    @Test func goingBackToTheUsualIsRemembered() {
        var a = BlockDocument()
        a.set("font", to: .string("serif"), by: "a")
        let old = a
        a.set("font", to: nil, by: "a")
        #expect(a.settings["font"] == nil)
        #expect(BlockDocument.merge(old, a).settings["font"] == nil)
    }

    @Test func savesAndReadsOlderDocuments() throws {
        var document = BlockDocument([Block(.paragraph, "One")])
        let plain = try JSONEncoder().encode(document)
        #expect(!String(decoding: plain, as: UTF8.self).contains("settings"))
        #expect(try JSONDecoder().decode(BlockDocument.self, from: plain) == document)
        document.set("font", to: .string("serif"), by: "a")
        #expect(try JSONDecoder().decode(BlockDocument.self, from: JSONEncoder().encode(document)) == document)
    }

    @Test func coloursAreStyles() {
        #expect(TextStyle.color(.red).color == .red)
        #expect(TextStyle.background(.blue).background == .blue)
        #expect(TextStyle.bold.color == nil && TextStyle.color(.red).background == nil)
    }
}

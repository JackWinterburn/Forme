import Foundation
import Testing
@testable import FormeModel

/// A device with a few documents, doing with synced blocks what an editor and an app do, and a folder of files that others see.
@MainActor
private final class Device {
    struct Folder: Equatable {
        var documents: [Int: BlockDocument] = [:]
        var synced: [UUID: BlockDocument] = [:]

        mutating func merge(_ other: Folder) {
            documents.merge(other.documents, uniquingKeysWith: BlockDocument.merge)
            synced.merge(other.synced, uniquingKeysWith: BlockDocument.merge)
        }
    }

    let name: String
    var synced: SyncedBlocks
    var documents: [Int: BlockDocument] = [:]
    var folder = Folder()

    init(_ name: String, _ folder: Folder = Folder()) {
        (self.name, self.folder) = (name, folder)
        synced = SyncedBlocks(device: name)
        read()
    }

    func tree(_ index: Int) -> [Block] { BlockTree.nest(documents[index]?.blocks ?? []) }

    func edit(_ index: Int, _ change: (inout [Block]) -> Void) {
        let old = tree(index)
        var new = old
        change(&new)
        let shown = synced.changed(old, to: new, by: nil)
        for place in new.indices { if let blocks = shown[new[place].id] { new[place].sharedBlocks = blocks } }
        documents[index, default: BlockDocument()].update(to: new, by: name)
        settle()
    }

    func sync(_ index: Int, _ ids: Set<UUID>) -> UUID? {
        let id = UUID()
        var isDone = false
        edit(index) { tree in
            isDone = BlockTree.sync(ids, as: id, in: &tree)
            if isDone, let place = tree.first(where: { $0.syncedID == id }) { synced.add(id, place.sharedBlocks, by: nil) }
        }
        return isDone ? id : nil
    }

    private func settle() { for index in documents.keys.sorted() { synced.settle(&documents[index]!) } }

    func read() {
        for (id, file) in folder.synced { synced.merge(id, file) }
        for (index, file) in folder.documents { documents[index] = documents[index].map { BlockDocument.merge($0, file) } ?? file }
        settle()
        settle()
    }

    func write() {
        read()
        for id in synced.unsaved {
            guard let document = synced.document(id) else { continue }
            folder.synced[id] = folder.synced[id].map { BlockDocument.merge(document, $0) } ?? document
            synced.saved(id, folder.synced[id]!)
        }
        folder.documents = documents
    }

    /// As the other device's folder arrives.
    func receive(_ other: Folder) {
        folder.merge(other)
        read()
        write()
    }

    var everything: String { (documents.values.map(\.plainText) + synced.documents.values.map(\.plainText)).joined(separator: "\n") }
}

@MainActor
struct BlockSyncedTests {
    private func words(_ blocks: [Block]) -> String {
        BlockTree.nest(blocks).map { $0.kind.isContainer ? "[" + $0.contents.map(\.text.plain).joined(separator: " ") + "]" : $0.text.plain }.joined(separator: " ")
    }

    private func id(_ text: String, in blocks: [Block]) -> UUID { BlockTree.flatten(blocks).first { $0.text.plain == text }!.id }
    private func paragraphs(_ texts: String...) -> [Block] { texts.map { Block(.paragraph, RichText($0)) } }

    private func start() -> (Device, UUID) {
        let mac = Device("mac")
        mac.edit(0) { $0 = paragraphs("a", "b", "c", "d") }
        mac.edit(1) { $0 = paragraphs("other") }
        let id = mac.sync(0, [id("b", in: mac.tree(0)), id("c", in: mac.tree(0))])!
        mac.edit(1) { $0.append(mac.tree(0)[1].renewed()) }
        mac.write()
        return (mac, id)
    }

    @Test func oneChangeIsEverywhere() {
        let (mac, id) = start()
        #expect(words(mac.documents[0]!.blocks) == "a [b c] d" && words(mac.documents[1]!.blocks) == "other [b c]")
        mac.edit(1) { let inner = self.id("b", in: $0); $0[1].change(inner) { $0.text = "B" } }
        #expect(words(mac.documents[0]!.blocks) == "a [B c] d" && mac.synced.document(id)?.plainText == "B\nc")
        // Twice in one document, changed in one of them.
        mac.edit(0) { $0.append($0[1].renewed()) }
        mac.edit(0) { $0[3].sharedBlocks += self.paragraphs("e") }
        #expect(words(mac.documents[0]!.blocks) == "a [B c e] d [B c e]" && words(mac.documents[1]!.blocks) == "other [B c e]")
        #expect(Set(mac.documents[0]!.blocks.map(\.id)).count == mac.documents[0]!.blocks.count)
        // From one of them to the other.
        mac.edit(0) { $0 = BlockTree.move([$0[1].contents[0].id], to: .after($0[3].contents[2].id), in: $0) }
        #expect(words(mac.documents[0]!.blocks) == "a [c e B] d [c e B]")
        // Out, and back in.
        mac.edit(0) { $0 = BlockTree.move([$0[1].contents[0].id], to: .before(self.id("a", in: $0)), in: $0) }
        #expect(words(mac.documents[0]!.blocks) == "c a [e B] d [e B]")
        mac.edit(0) { $0 = BlockTree.move([$0[0].id], to: .before($0[2].contents[0].id), in: $0) }
        #expect(words(mac.documents[0]!.blocks) == "a [c e B] d [c e B]" && words(mac.documents[1]!.blocks) == "other [c e B]")
    }

    @Test func goingInAndOutKeepsTrackOfABlock() {
        let (mac, _) = start()
        let inside = mac.tree(0), b = id("b", in: inside)
        var apart = inside
        BlockTree.takeApart(apart[1].id, in: &apart)
        #expect(words(apart) == "a b c d" && apart.allSatisfy { $0.place == nil })
        #expect(BlockTree.follow(b, from: inside, to: apart) == apart[1].id && BlockTree.follow(apart[1].id, from: apart, to: inside) == b)
        mac.edit(0) { $0 = apart }
        #expect(words(mac.documents[1]!.blocks) == "other [b c]", "the others stay")
        // Never one inside another, or a container in one.
        var tree = inside
        #expect(!BlockTree.sync([tree[1].id], in: &tree) && !BlockTree.sync([tree[0].id, tree[2].id], in: &tree) && tree == inside)
        let nested = BlockTree.move([tree[1].id], to: .after(tree[1].contents[0].id), in: tree)
        #expect(nested == tree)
        let two = inside + [inside[1].renewed()], itself = BlockTree.move([two[3].id], to: .after(two[1].contents[0].id), in: two)
        #expect(words(itself) == "a [b b c c] d" && Set(BlockTree.flatten(itself).map(\.id)).count == 7)
        #expect(BlockTree.nest(BlockTree.flatten(itself)) == itself)
    }

    @Test func documentsWithoutAnyAreAsTheyWere() throws {
        var plain = BlockDocument()
        plain.update(to: paragraphs("a", "b"), by: "mac")
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let before = try encoder.encode(plain)
        plain.show { _ in nil }
        #expect(try encoder.encode(plain) == before && plain.copies.isEmpty)
        // To an app that doesn't know them the words are ordinary blocks.
        let (mac, _) = start()
        let read = try JSONDecoder().decode([Block].self, from: encoder.encode(mac.documents[0]!.blocks))
        #expect(read.map(\.text.plain) == ["a", "", "b", "c", "d"])
        #expect(Markdown.write(mac.documents[0]!.blocks) == "a\n\nb\n\nc\n\nd" && HTML.write(mac.documents[0]!.blocks) == "<p>a</p><p>b</p><p>c</p><p>d</p>")
        #expect(mac.documents[0]!.plainText == "a\nb\nc\nd")
    }

    @Test func devicesMergeInsideThem() {
        let (mac, _) = start(), pad = Device("pad", mac.folder)
        #expect(words(pad.documents[1]!.blocks) == "other [b c]")
        // Each in another document.
        mac.edit(0) { let b = self.id("b", in: $0); $0[1].change(b) { $0.text = "b mac" } }
        pad.edit(1) { let c = self.id("c", in: $0); $0[1].change(c) { $0.text = "c pad" }; $0[1].sharedBlocks += self.paragraphs("new") }
        mac.write(); pad.write()
        mac.receive(pad.folder); pad.receive(mac.folder)
        for device in [mac, pad] { #expect(words(device.documents[0]!.blocks) == "a [b mac c pad new] d" && words(device.documents[1]!.blocks) == "other [b mac c pad new]") }
        // The same words, so both are kept.
        mac.edit(0) { let b = $0[1].contents[0].id; $0[1].change(b) { $0.text = "one" } }
        pad.edit(1) { let b = $0[1].contents[0].id; $0[1].change(b) { $0.text = "two" } }
        mac.write(); pad.write()
        mac.receive(pad.folder); pad.receive(mac.folder); mac.receive(pad.folder)
        #expect(mac.documents == pad.documents && mac.synced.documents == pad.synced.documents)
        #expect(mac.documents[0]!.plainText.contains("one") && mac.documents[0]!.plainText.contains("two") && mac.documents[1]!.plainText.contains("two"))
        // Taken out on one is out on both.
        mac.edit(0) { $0 = BlockTree.remove([self.id("new", in: $0)], from: $0) }
        mac.write(); pad.receive(mac.folder)
        #expect(!pad.everything.contains("new"))
    }

    @Test func deletingThePlacesNeverDeletesTheWords() {
        let (mac, shared) = start(), pad = Device("pad", mac.folder)
        mac.edit(0) { $0.remove(at: 1) }
        mac.edit(1) { $0.remove(at: 1) }
        mac.write()
        #expect(mac.documents.values.allSatisfy { $0.syncedIDs.isEmpty } && mac.folder.synced[shared]?.plainText == "b\nc")
        // Meanwhile someone writes in it.
        pad.edit(1) { let b = self.id("b", in: $0); $0[1].change(b) { $0.text = "b more" } }
        pad.write()
        mac.receive(pad.folder); pad.receive(mac.folder)
        #expect(mac.documents == pad.documents && words(mac.documents[1]!.blocks) == "other [b more c]", "it was still wanted")
        mac.edit(1) { $0.remove(at: 1) }
        mac.write(); pad.receive(mac.folder); mac.receive(pad.folder)
        #expect(words(pad.documents[1]!.blocks) == "other" && mac.documents == pad.documents)
    }

    @Test func aLostFileComesBackFromTheCopies() {
        let (mac, shared) = start()
        var folder = mac.folder
        folder.synced = [:]
        let pad = Device("pad", folder)
        #expect(pad.synced.document(shared)?.plainText == "b\nc")
        pad.edit(0) { let b = self.id("b", in: $0); $0[1].change(b) { $0.text = "pad" } }
        pad.write()
        #expect(words(pad.documents[1]!.blocks) == "other [pad c]" && pad.folder.synced[shared]?.plainText == "pad\nc")
        // The file turns up after all, and had been changed.
        mac.edit(0) { let b = self.id("b", in: $0); $0[1].change(b) { $0.text = "mac" } }
        mac.write(); pad.receive(mac.folder); mac.receive(pad.folder)
        #expect(mac.documents == pad.documents && mac.documents[0]!.plainText.contains("pad") && mac.documents[0]!.plainText.contains("mac"))
    }

    @Test func whatAnOlderAppWritesIsKept() {
        let (mac, shared) = start()
        var folder = mac.folder, old = folder.documents[0]!
        // It takes what's in them for ordinary blocks.
        var blocks = old.blocks
        blocks[2].text = "b from the old app"
        old.update(to: blocks, by: "old")
        folder.documents[0] = old
        mac.edit(1) { let c = self.id("c", in: $0); $0[1].change(c) { $0.text = "c mac" } }
        mac.write(); mac.receive(folder)
        #expect(mac.synced.document(shared)?.plainText == "b from the old app\nc mac")
        #expect(words(mac.documents[1]!.blocks) == "other [b from the old app c mac]")
    }

    /// One that knows columns, and not this, takes the blocks out of a container it can't place. Then the words are there twice,
    /// and what it wrote is only in the ordinary ones.
    @Test func anAppThatOnlyKnowsColumnsLosesNothing() {
        let (mac, shared) = start()
        var folder = mac.folder, old = folder.documents[0]!, blocks = old.blocks
        for index in blocks.indices { blocks[index].props["in"] = nil }
        blocks[2].text = "b from the old app"
        old.update(to: blocks, by: "old")
        folder.documents[0] = old
        mac.receive(folder)
        #expect(mac.synced.document(shared)?.plainText == "b\nc")
        #expect(words(mac.documents[0]!.blocks) == "a [b c] b from the old app c d")
        #expect(words(mac.documents[1]!.blocks) == "other [b c]")
    }

    /// Two devices, two documents and any number of synced blocks. Every word typed is still somewhere at the end, every place
    /// says what its synced block does, and the devices agree.
    @Test func everyDeviceEndsUpTheSame() {
        var random = MergeTests.Seeded(state: 41)
        for round in 0..<120 {
            let mac = Device("mac")
            mac.edit(0) { $0 = paragraphs("a", "b", "c", "d") }
            mac.edit(1) { $0 = paragraphs("x", "y") }
            _ = mac.sync(0, [mac.tree(0)[1].id, mac.tree(0)[2].id])
            mac.write()
            let devices = [mac, Device("pad", mac.folder)]
            var typed = ["a", "b", "c", "d", "x", "y"], count = 0, log: [String] = []
            func write() -> String { count += 1; typed.append("w\(count)."); return "w\(count)." }
            for _ in 0..<24 {
                let which = Int.random(in: 0..<2, using: &random), device = devices[which], index = Int.random(in: 0..<2, using: &random)
                let tree = device.tree(index), list = BlockTree.flatten(tree).filter { !$0.kind.isContainer }
                let any = list.randomElement(using: &random)!.id, other = list.randomElement(using: &random)!.id
                let place = tree.indices.filter { tree[$0].kind == .synced }.randomElement(using: &random)
                switch (Int.random(in: 0..<11, using: &random), place) {
                case (0...2, _):
                    let word = write()
                    log.append("\(device.name) \(index) type \(word)")
                    device.edit(index) { tree in
                        for index in tree.indices { if tree[index].id == any { tree[index].text.append(RichText(" " + word)) } else { tree[index].change(any) { $0.text.append(RichText(" " + word)) } } }
                    }
                case (3, _): log.append("\(device.name) \(index) move"); device.edit(index) { $0 = BlockTree.move([any], to: .after(other), in: $0) }
                case (4, _): log.append("\(device.name) \(index) sync"); _ = device.sync(index, [any])
                case (5, let place?): log.append("\(device.name) \(index) copy"); if tree.count < 14 { device.edit(1 - index) { $0.append(tree[place].renewed()) } }
                case (6, let place?): log.append("\(device.name) \(index) twice"); if tree.count < 14 { device.edit(index) { $0.append(tree[place].renewed()) } }
                case (7, let place?): log.append("\(device.name) \(index) unsync"); device.edit(index) { BlockTree.takeApart($0[place].id, in: &$0) }
                case (8, let place?): log.append("\(device.name) \(index) delete"); device.edit(index) { $0.remove(at: place); if $0.isEmpty { $0 = [Block()] } }
                case (9, let place?): let word = write(); log.append("\(device.name) \(index) add \(word)"); device.edit(index) { $0[place].sharedBlocks += [Block(.paragraph, RichText(word))] }
                default: log.append("\(device.name) saves"); device.write(); if Bool.random(using: &random) { log.append("and it arrives"); devices[1 - which].receive(device.folder) }
                }
                for (_, document) in device.documents {
                    #expect(Set(document.blocks.map(\.id)).count == document.blocks.count, "round \(round) \(log)")
                    for (id, copy) in document.copies { #expect(SyncedBlocks.same(copy.blocks, device.synced.document(id)?.blocks ?? []), "round \(round) \(log)") }
                }
            }
            for device in devices { device.write() }
            for _ in 0..<3 { devices[0].receive(devices[1].folder); devices[1].receive(devices[0].folder) }
            #expect(devices[0].documents == devices[1].documents, "round \(round) \(log)")
            #expect(devices[0].synced.documents == devices[1].synced.documents, "round \(round) \(log)")
            let all = devices[0].everything
            #expect(typed.allSatisfy(all.contains), "round \(round): lost \(typed.filter { !all.contains($0) }) \(log)")
        }
    }
}

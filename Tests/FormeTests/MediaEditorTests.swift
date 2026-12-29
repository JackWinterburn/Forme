#if canImport(UIKit)
import AVFoundation
import PDFKit
import Testing
import UIKit
@testable import Forme

/// Small files made on the spot.
enum Samples {
    static func folder() -> URL {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func pdf(_ pages: Int, in folder: URL) -> URL {
        let url = folder.appending(path: "\(UUID().uuidString).pdf"), box = CGRect(x: 0, y: 0, width: 300, height: 400)
        try? UIGraphicsPDFRenderer(bounds: box).writePDF(to: url) { output in
            for page in 1...pages {
                output.beginPage()
                UIColor.systemTeal.setFill()
                UIRectFill(CGRect(x: 0, y: 0, width: 300, height: 90))
                ("Leaf \(page)" as NSString).draw(at: CGPoint(x: 30, y: 120), withAttributes: [.font: UIFont.systemFont(ofSize: 40)])
            }
        }
        return url
    }

    static func sound(_ seconds: Double, in folder: URL) throws -> URL {
        let url = folder.appending(path: "\(UUID().uuidString).wav"), format = AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 1)!
        let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 8000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16])
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(8000 * seconds))!
        buffer.frameLength = buffer.frameCapacity
        try file.write(from: buffer)
        return url
    }

    static func film(in folder: URL) async throws -> URL {
        let url = folder.appending(path: "\(UUID().uuidString).mov"), writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 180])
        let frames = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 180])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<20 {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, nil, &buffer)
            guard let buffer else { continue }
            CVPixelBufferLockBaseAddress(buffer, [])
            memset(CVPixelBufferGetBaseAddress(buffer), 0x90, CVPixelBufferGetDataSize(buffer))
            CVPixelBufferUnlockBaseAddress(buffer, [])
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            frames.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10))
        }
        input.markAsFinished()
        await writer.finishWriting()
        return url
    }

    static func picture(in folder: URL) -> String {
        let name = "\(UUID().uuidString).png"
        let data = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 260)).pngData { UIColor.systemOrange.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 400, height: 260)); UIColor.systemIndigo.setFill(); $0.fill(CGRect(x: 120, y: 60, width: 160, height: 140)) }
        try? data.write(to: folder.appending(path: name))
        return name
    }
}

@MainActor @Suite(.serialized)
struct BookmarkEditorTests {
    private struct Offline: LocalizedError { var errorDescription: String? { "You’re offline." } }

    private final class Pages {
        var asked: [String] = [], fails = false, title = "Herons"
    }

    private func typist(_ blocks: [Block] = []) -> (Typist, Pages) {
        let typist = Typist(blocks), pages = Pages()
        typist.editor.media.lookUp = { url in
            pages.asked.append(url.absoluteString)
            if pages.fails { throw Offline() }
            var bookmark = Bookmark(url.absoluteString)
            (bookmark.title, bookmark.description, bookmark.site) = (pages.title, "Tall birds", "Example")
            return bookmark
        }
        return (typist, pages)
    }

    private func settle(_ typist: Typist) async throws {
        for _ in 0..<100 where !typist.editor.media.loading.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        typist.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(30))
    }

    @Test func aBookmarkIsLookedUpOnceAndUndoneOnce() async throws {
        let (typist, pages) = typist()
        let id = try #require(typist.editor.insertBookmark("https://a.example/one"))
        #expect(typist.editor.block(id)?.bookmark?.hasDetails == false, "the card is there before the page has answered")
        try await settle(typist)
        #expect(typist.editor.block(id)?.bookmark?.title == "Herons" && pages.asked == ["https://a.example/one"])
        typist.check()
        typist.editor.run(.undo)
        #expect(typist.page == ["|"], "\(typist.page)")
        typist.editor.run(.redo)
        try await settle(typist)
        try await Task.sleep(for: .milliseconds(50))
        #expect(typist.editor.block(id)?.bookmark?.title == "Herons" && pages.asked.count == 1, "what was found is remembered, not asked for again")
        #expect(typist.editor.insertBookmark("mailto:a@b.c") == nil && typist.editor.insertBookmark("file:///etc/passwd") == nil)
    }

    @Test func openingADocumentAsksForNothing() async throws {
        var known = Bookmark("https://a.example")
        known.title = "Known"
        let (typist, pages) = typist([.bookmark(Bookmark("https://b.example")), .bookmark(known), Block()])
        typist.view.layoutIfNeeded()
        _ = BlockRenderer(typist.editor.document, width: 480) { _ in nil }.pdf(title: "")
        typist.editor.merge(BlockDocument([.bookmark(Bookmark("https://c.example"))]))
        typist.view.layoutIfNeeded()
        try await settle(typist)
        #expect(pages.asked.isEmpty)
    }

    @Test func refreshingCanFailWithoutLosingAnything() async throws {
        let (typist, pages) = typist()
        let id = try #require(typist.editor.insertBookmark("https://a.example"))
        try await settle(typist)
        pages.fails = true
        typist.editor.media.look(up: id, again: true)
        try await settle(typist)
        #expect(typist.editor.block(id)?.bookmark?.title == "Herons" && typist.editor.media.told?.contains("offline") == true)
        (pages.fails, pages.title) = (false, "Storks")
        typist.editor.media.look(up: id, again: true)
        try await settle(typist)
        #expect(typist.editor.block(id)?.bookmark?.title == "Storks")
        typist.editor.run(.undo)
        #expect(typist.editor.block(id)?.bookmark?.title == "Herons")
        // Never found at all: still a card, with its address.
        pages.fails = true
        let other = try #require(typist.editor.insertBookmark("https://b.example/x"))
        try await settle(typist)
        #expect(typist.editor.block(other)?.bookmark == Bookmark("https://b.example/x"))
        typist.check()
    }

    @Test func aPastedAddressIsALinkUnlessChosen() async throws {
        let (typist, pages) = typist()
        #expect(typist.view.insert(address: " https://a.example/one\n"))
        #expect(typist.view.blocks.map(\.onlyLink) == ["https://a.example/one"] && pages.asked.isEmpty)
        typist.view.layoutIfNeeded()
        let offer = try #require(typist.view.offer)
        #expect(offer.superview === typist.view && offer.frame.minY > 0 && offer.frame.maxX <= typist.view.bounds.width)
        offer.sendActions(for: .touchUpInside)
        try await settle(typist)
        #expect(typist.view.blocks.map(\.kind) == [.bookmark, .paragraph] && typist.view.offer == nil)
        #expect(typist.view.blocks[0].bookmark?.title == "Herons")
        typist.check()
        typist.editor.run(.undo)
        #expect(typist.view.blocks.map(\.onlyLink) == ["https://a.example/one"], "one undo takes it back")
        typist.editor.run(.undo)
        #expect(typist.page == ["|"])
    }

    @Test func theOfferGoesWhenAnythingElseIsDone() {
        for act in [{ $0.type(" and") }, { $0.type("\n") }, { $0.delete() }, { $0.editor.run(.undo) }] as [(Typist) -> Void] {
            let (typist, _) = typist()
            #expect(typist.view.insert(address: "https://a.example/one"))
            typist.view.layoutIfNeeded()
            #expect(typist.view.offer != nil)
            act(typist)
            typist.view.layoutIfNeeded()
            #expect(typist.view.offer == nil)
        }
        let (typist, _) = typist([Block(.bullet), Block(.paragraph, "Words")])
        #expect(!typist.view.insert(address: "https://a.example"), "a list keeps its item")
        typist.caret(1, 5)
        #expect(!typist.view.insert(address: "https://a.example"), "not in the middle of words")
        let (empty, _) = self.typist()
        for text in ["words", "two https://a.example", "ftp://a.example", "example.com", ""] { #expect(!empty.view.insert(address: text), "\(text)") }
    }

    @Test func itTurnsBackIntoALink() async throws {
        let (typist, _) = typist()
        let id = try #require(typist.editor.insertBookmark("https://a.example/one"))
        try await settle(typist)
        typist.view.turnIntoLink(id)
        #expect(typist.view.blocks[0].text == RichText([.init("Herons", link: "https://a.example/one")]) && typist.view.blocks[0].props.isEmpty)
        typist.check()
        typist.view.showAsBookmark(id)
        try await settle(typist)
        #expect(typist.view.blocks[0].bookmark?.address == "https://a.example/one")
        typist.editor.run(.undo)
        typist.editor.run(.undo)
        #expect(typist.view.blocks[0].bookmark?.title == "Herons")
    }

    @Test func theyWorkInColumns() async throws {
        let (typist, pages) = typist([.columns(2), Block(.paragraph, "After")])
        typist.view.layoutIfNeeded()
        let column = try #require(typist.view.partTexts.last)
        column.takeFocus()
        try #require(typist.editor.text === column)
        #expect(column.insert(address: "https://a.example/one"))
        typist.view.layoutIfNeeded()
        let offer = try #require(typist.view.offer)
        #expect(offer.superview === typist.view && offer.frame.minX > typist.view.bounds.midX - 40, "beneath the link, in its column: \(offer.frame)")
        offer.sendActions(for: .touchUpInside)
        try await settle(typist)
        func card() -> Block? { typist.editor.document.blocks.first { $0.kind == .bookmark } }
        let id = try #require(card()?.id)
        #expect(card()?.bookmark?.title == "Herons" && card()?.place != nil && pages.asked.count == 1)
        let view = try #require(typist.editor.text(holding: id)?.embedViews[id]?.view as? BookmarkBlockView)
        #expect(view.face.accessibilityLabel?.contains("Herons") == true, "it's shown at once")
        typist.editor.text(holding: id)?.turnIntoLink(id)
        #expect(card() == nil && typist.editor.document.blocks.contains { $0.onlyLink == "https://a.example/one" && $0.place != nil })
        // A file that took a while goes where it was asked for.
        let place = typist.editor.caretBlock
        typist.view.select(.init(typist.view.blocks[1].id, 0))
        typist.editor.insertFiles([AttachedFile("a.zip", name: "a.zip")], after: place)
        #expect(typist.editor.document.blocks.first { $0.kind == .file }?.place != nil)
        #expect(typist.editor.document.blocks.flatMap(\.texts).contains { $0.plain == "a.zip" })
    }

    @Test func pressingItOpensThePage() throws {
        let (typist, _) = typist([.bookmark(Bookmark("https://a.example/one")), .bookmark(Bookmark("javascript:alert(1)")), Block()])
        var opened: [String] = []
        typist.editor.onOpenLink = { opened.append($0.absoluteString) }
        typist.view.layoutIfNeeded()
        for block in typist.view.blocks.prefix(2) { try #require(typist.view.embedViews[block.id]?.view as? BookmarkBlockView).open() }
        #expect(opened == ["https://a.example/one"])
        let titles = typist.view.host?.options(typist.view.blocks[0].id, typist.view.paragraph(at: 0), in: typist.view).children.flatMap { ($0 as? UIMenu)?.children ?? [$0] }.map(\.title) ?? []
        for title in ["Open link", "Refresh", "Turn into link", "Duplicate", "Delete"] { #expect(titles.contains(title), "\(titles)") }
    }
}

@MainActor @Suite(.serialized)
struct FileEditorTests {
    private func typist(_ blocks: [Block], _ folder: URL) -> Typist {
        let typist = Typist([Block()])
        typist.editor.image = { folder.appending(path: $0) }
        typist.editor.insert(blocks)
        typist.view.layoutIfNeeded()
        return typist
    }

    private func view(_ index: Int, _ typist: Typist) throws -> FileBlockView { try #require(typist.view.embedViews[typist.view.blocks[index].id]?.view as? FileBlockView) }

    @Test func filesSayWhatTheyAre() async throws {
        let folder = Samples.folder()
        let paper = await AttachedFile.reading(Samples.pdf(3, in: folder), name: "Paper.pdf").file
        #expect(paper.pages == 3 && paper.size == .init(width: 300, height: 400) && paper.bytes > 0 && !paper.isInline && paper.canBeInline)
        #expect(paper.facts.hasPrefix("PDF, 3 pages, "))
        let sound = await AttachedFile.reading(try Samples.sound(2, in: folder), name: "Song.wav").file
        #expect(sound.duration == 2 && sound.isInline && sound.sort == .audio && sound.facts.hasPrefix("Audio, 0:02"))
        let film = await AttachedFile.reading(try await Samples.film(in: folder), name: "Film.mov")
        #expect(film.file.size == .init(width: 320, height: 180) && film.file.isInline && film.poster.flatMap(UIImage.init(data:)) != nil)
        // Not what its name says.
        let odd = folder.appending(path: "odd.mov")
        try Data("not a film".utf8).write(to: odd)
        let none = await AttachedFile.reading(odd, name: "odd.mov")
        #expect(none.poster == nil && !none.file.isInline && !none.file.canBeInline && none.file.bytes == 10)
        #expect(PlayTime.text(3729) == "1:02:09" && PlayTime.text(5) == "0:05" && PlayTime.text(.nan) == "0:00")
    }

    @Test func pagesTurnWithoutChangingTheDocument() async throws {
        let folder = Samples.folder()
        var file = await AttachedFile.reading(Samples.pdf(3, in: folder), name: "Paper.pdf").file
        let typist = typist([.file(file)], folder)
        #expect(try view(0, typist).content == nil && view(0, typist).bounds.height < 80, "only its name")
        file.isInline = true
        typist.editor.change(typist.view.blocks[0].id, name: "Show") { $0.file = file }
        typist.view.layoutIfNeeded()
        let pager = try #require(try view(0, typist).content as? PDFPager), before = typist.editor.document
        #expect(pager.bounds.height > 400)
        pager.turn(-1)
        #expect(pager.index == 0)
        pager.turn(1); pager.turn(1); pager.turn(1)
        #expect(pager.index == 2 && typist.editor.document == before)
        typist.editor.run(.undo)
        typist.view.layoutIfNeeded()
        #expect(try view(0, typist).content == nil)
        typist.check()
    }

    @Test func nothingPlaysUntilAskedAndAllOfItStops() async throws {
        let folder = Samples.folder()
        let files = [await AttachedFile.reading(try Samples.sound(30, in: folder), name: "One.wav").file, await AttachedFile.reading(try Samples.sound(30, in: folder), name: "Two.wav").file]
        let typist = typist(files.map(Block.file), folder)
        let one = try #require(try view(0, typist).content as? AudioPlayerView), two = try #require(try view(1, typist).content as? AudioPlayerView)
        #expect(one.player == nil && two.player == nil, "not even opened")
        one.toggle()
        #expect((one.player?.rate ?? 0) > 0)
        two.toggle()
        #expect(one.player?.rate == 0 && (two.player?.rate ?? 0) > 0, "one at a time")
        typist.editor.media.stop()
        #expect(one.player == nil && two.player == nil)
        // Closing takes the view away.
        one.toggle()
        typist.window.subviews.forEach { $0.removeFromSuperview() }
        #expect(one.player == nil)
    }

    @Test func aFilmIsOnlyAPictureUntilItsPlayed() async throws {
        let folder = Samples.folder(), typist = typist([.file(await AttachedFile.reading(try await Samples.film(in: folder), name: "Film.mov").file)], folder)
        let film = try #require(try view(0, typist).content as? VideoPlayerView)
        #expect(film.controller == nil)
        film.play()
        #expect(film.controller?.player != nil && film.controller?.allowsPictureInPicturePlayback == false)
        typist.editor.media.stop()
        #expect(film.controller == nil)
        film.play()
        typist.editor.run(.undo)
        typist.view.layoutIfNeeded()
        #expect(film.controller == nil && film.window == nil, "it goes with its block")
    }

    @Test func aFileThatIsntHereSaysSo() async throws {
        let folder = Samples.folder(), url = Samples.pdf(2, in: folder)
        var file = await AttachedFile.reading(url, name: "Paper.pdf").file
        file.isInline = true
        let away = folder.appending(path: "away")
        try FileManager.default.moveItem(at: url, to: away)
        let typist = typist([.file(file)], folder), card = try view(0, typist)
        #expect(card.state == .missing && card.content == nil && card.face.accessibilityLabel == "Paper.pdf, This file is missing")
        card.open()
        #expect(typist.editor.media.told?.hasPrefix("“Paper.pdf” is missing") == true)
        var asked: [String] = []
        typist.editor.media.state = { _ in .away }
        typist.editor.media.download = { asked.append($0) }
        typist.editor.media.filesChanged()
        #expect(card.face.accessibilityLabel?.contains("Tap to download") == true)
        card.open()
        #expect(asked == [file.source] && card.face.accessibilityLabel?.contains("Downloading") == true)
        // It arrives.
        try FileManager.default.moveItem(at: away, to: url)
        typist.editor.media.state = { _ in .ready }
        typist.editor.media.filesChanged()
        #expect(card.content is PDFPager)
        typist.editor.media.state = { _ in .unsynced }
        card.open()
        #expect(typist.editor.media.told?.contains("hasn’t arrived yet") == true)
    }

    @Test func largeFilesAreNotCarriedOnTheClipboard() throws {
        let folder = Samples.folder(), picture = Samples.picture(in: folder), large = folder.appending(path: "large.mov")
        try Data().write(to: large)
        let handle = try FileHandle(forWritingTo: large)
        try handle.truncate(atOffset: 40_000_000)
        try handle.close()
        var film = AttachedFile("large.mov", name: "Film.mov")
        film.poster = picture
        let typist = typist([.file(film)], folder), (files, places) = typist.view.carried(typist.view.blocks)
        #expect(Set(files.keys) == [picture] && places == ["large.mov": large.path])
        // Pasted elsewhere, both are asked for. Pasted here, neither.
        let other = Typist()
        other.editor.image = { [other = Samples.folder()] in other.appending(path: $0) }
        var kept: [String] = []
        other.editor.onImageFile = { name, _ in kept.append(name) }
        other.editor.media.copy = { name, url in kept.append(name); #expect(url.path == large.path) }
        other.view.take(files, places)
        typist.editor.onImageFile = { _, _ in Issue.record("already here") }
        typist.view.take(files, places)
        #expect(Set(kept) == [picture, "large.mov"])
    }

    @Test func filesAreToldFromWordsAndPictures() async throws {
        for types in [["com.adobe.pdf"], ["public.mpeg-4"], ["public.mp3"], ["public.zip-archive"], ["public.file-url"], ["public.file-url", "public.utf8-plain-text"], ["public.file-url", "com.apple.icns"], ["org.openxmlformats.wordprocessingml.document"]] {
            #expect(FileIntake.isFile(types), "\(types)")
        }
        for types in [["public.png"], ["public.utf8-plain-text"], ["public.url", "public.utf8-plain-text"], ["public.html"], ["public.rtf"], ["public.folder"], []] {
            #expect(!FileIntake.isFile(types), "\(types)")
        }
        let url = Samples.pdf(1, in: Samples.folder()), provider = try #require(NSItemProvider(contentsOf: url))
        provider.suggestedName = "My paper"
        let taken: [URL] = await withCheckedContinuation { done in FileIntake.load([provider]) { done.resume(returning: $0) } }
        #expect(taken.map(\.lastPathComponent) == ["My paper.pdf"] && taken.first.flatMap(PDFDocument.init(url:))?.pageCount == 1)
        #expect(FileManager.default.fileExists(atPath: url.path), "the original stays")
    }

    @Test func theyGoWhereTheCaretWas() throws {
        let typist = Typist([Block(.paragraph, "One"), Block(.paragraph, "Two")]), first = typist.view.blocks[0].id
        typist.caret(1, 1)
        typist.editor.insertFiles([AttachedFile("a.zip", name: "a.zip")], after: first)
        #expect(typist.page == ["One", "~", "T|wo"], "a large file took its time, and writing went on elsewhere")
        typist.check()
        typist.editor.run(.undo)
        #expect(typist.page == ["One", "T|wo"])
        typist.editor.run(.redo)
        typist.caret(1, 0)
        typist.editor.run(.duplicate)
        #expect(typist.view.blocks.compactMap(\.file?.name) == ["a.zip", "a.zip"])
        typist.check()
    }

    @Test func aPDFShowsThemAll() async throws {
        let folder = Samples.folder()
        var paper = await AttachedFile.reading(Samples.pdf(3, in: folder), name: "Paper.pdf").file, bookmark = Bookmark("https://a.example/one")
        paper.isInline = true
        (bookmark.title, bookmark.picture) = ("Herons", Samples.picture(in: folder))
        let sound = await AttachedFile.reading(try Samples.sound(2, in: folder), name: "Song.wav").file
        let blocks = [Block.bookmark(bookmark), .file(sound), .file(paper), .file(AttachedFile("gone.pdf", name: "Gone.pdf"))]
        let data = BlockRenderer(BlockDocument(blocks), width: 480) { folder.appending(path: $0) }.pdf(title: "")
        let pdf = try #require(PDFDocument(data: data)), text = pdf.string ?? ""
        for words in ["Herons", "Song.wav", "Paper.pdf", "Leaf 1", "Page 1 of 3", "Gone.pdf"] { #expect(text.contains(words), "\(words) in \(text)") }
        #expect((0..<pdf.pageCount).compactMap(pdf.page).flatMap(\.annotations).compactMap(\.url?.absoluteString) == ["https://a.example/one"])
    }
}
#endif

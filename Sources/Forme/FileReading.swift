#if canImport(UIKit)
import AVFoundation
import FormeModel
import PDFKit
import UIKit
import UniformTypeIdentifiers

extension AttachedFile {
    /// Works out what there is to say about a file: its size, its pages, how long it lasts. Nothing is read whole.
    /// - Parameters:
    ///   - url: Where it's kept, under the name in `source`.
    ///   - name: The name it came with.
    /// - Returns: A picture from it as well, if it's a video. Keep that as a file of its own and put its name in `poster`.
    public static func reading(_ url: URL, name: String) async -> (file: AttachedFile, poster: Data?) {
        var file = AttachedFile(url.lastPathComponent, name: name, bytes: (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        switch file.sort {
        case .pdf:
            guard let document = PDFDocument(url: url), !document.isLocked, let page = document.page(at: 0) else { return (file, nil) }
            let box = page.bounds(for: .cropBox), isTurned = page.rotation % 180 != 0
            file.pages = document.pageCount
            if box.width > 0, box.height > 0 { file.size = isTurned ? Size(width: box.height, height: box.width) : Size(width: box.width, height: box.height) }
        case .audio, .video:
            let asset = AVURLAsset(url: url)
            guard (try? await asset.load(.isPlayable)) == true, let length = try? await asset.load(.duration).seconds, length.isFinite, length > 0 else { return (file, nil) }
            file.duration = (length * 100).rounded() / 100
            file.isInline = true
            guard file.sort == .video || file.type?.conforms(to: .movie) == true, let track = try? await asset.loadTracks(withMediaType: .video).first,
                  let (natural, turn) = try? await track.load(.naturalSize, .preferredTransform) else { return (file, nil) }
            let shown = CGRect(origin: .zero, size: natural).applying(turn)
            if shown.width > 0, shown.height > 0 { file.size = Size(width: shown.width, height: shown.height) }
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 1280, height: 1280)
            // The very first frame is often black.
            let moment = CMTime(seconds: min(1, length / 10), preferredTimescale: 600)
            return (file, (try? await generator.image(at: moment).image).flatMap { UIImage(cgImage: $0).jpegData(compressionQuality: 0.8) })
        case .other: break
        }
        return (file, nil)
    }
}

/// Files that arrive by dragging or pasting.
public enum FileIntake {
    /// Whether what's on offer is a file, going by its types, and not words, a picture or a link, which are taken in as such.
    static func isFile(_ types: [String]) -> Bool {
        let known = types.compactMap { UTType($0) }
        // First, because Finder puts a picture of the file's icon beside it.
        if known.contains(where: { $0.conforms(to: .fileURL) }) { return true }
        if known.contains(where: { $0.conforms(to: .image) }) { return false }
        if known.contains(where: { $0.conforms(to: .plainText) || $0.conforms(to: .html) || $0.conforms(to: .rtf) || $0.conforms(to: .url) }) { return false }
        return known.contains(where: isContent)
    }

    private static func isContent(_ type: UTType) -> Bool {
        type.conforms(to: .data) && ([UTType.content, .archive, .audiovisualContent, .font, .diskImage].contains { type.conforms(to: $0) } || type.isDynamic)
    }

    /// Copies files to a folder of their own, one at a time and without reading them into memory, and hands over those that came.
    public static func load(_ providers: [NSItemProvider], then done: @escaping @MainActor ([URL]) -> Void) {
        let group = DispatchGroup(), lock = NSLock()
        var found: [Int: URL] = [:]
        for (index, provider) in providers.enumerated() {
            group.enter()
            load(provider) { url in
                lock.withLock { found[index] = url }
                group.leave()
            }
        }
        group.notify(queue: .main) { MainActor.assumeIsolated { done(found.sorted { $0.key < $1.key }.map(\.value)) } }
    }

    private static func load(_ provider: NSItemProvider, then done: @escaping (URL?) -> Void) {
        let suggested = provider.suggestedName, types = provider.registeredTypeIdentifiers, hasAddress = types.contains(UTType.fileURL.identifier)
        func load() {
            guard let type = types.first(where: { type in UTType(type).map { isContent($0) && !(hasAddress && $0.conforms(to: .image)) } ?? false }) else { return done(nil) }
            provider.loadFileRepresentation(forTypeIdentifier: type) { url, _ in done(url.flatMap { keep($0, named: suggested) }) }
        }
        guard hasAddress else { return load() }
        // The file itself, unless that's out of reach from here.
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            if let url, url.isFileURL, let copy = keep(url, named: suggested) { done(copy) } else { load() }
        }
    }

    /// The system takes its copy away as soon as this returns.
    static func keep(_ url: URL, named suggested: String?) -> URL? {
        let files = FileManager.default, ending = url.pathExtension
        var name = suggested.map { ($0 as NSString).lastPathComponent } ?? url.lastPathComponent
        if !ending.isEmpty, (name as NSString).pathExtension.lowercased() != ending.lowercased() { name += ".\(ending)" }
        let folder = URL.temporaryDirectory.appending(path: "FormeTaken/\(UUID().uuidString)", directoryHint: .isDirectory), place = folder.appending(path: name)
        var isFolder: ObjCBool = false
        guard files.fileExists(atPath: url.path, isDirectory: &isFolder), !isFolder.boolValue else { return nil }
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            try files.copyItem(at: url, to: place)
            return place
        } catch { return nil }
    }
}
#endif

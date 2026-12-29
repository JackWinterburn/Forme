#if canImport(UIKit)
import FormeModel
import QuickLook
import UIKit

/// The system's own view of a file. It only looks: the file can't be changed from here.
final class FilePreview: QLPreviewController, QLPreviewControllerDataSource {
    private final class Item: NSObject, QLPreviewItem {
        let previewItemURL: URL?, previewItemTitle: String?
        init(_ url: URL, _ title: String) { (previewItemURL, previewItemTitle) = (url, title.isEmpty ? nil : title) }
    }

    private let item: Item

    init(_ url: URL, title: String) {
        item = Item(url, title)
        super.init(nibName: nil, bundle: nil)
        dataSource = self
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { item }
}

@MainActor
enum FileSharing {
    #if targetEnvironment(macCatalyst)
    static let title = "Save a copy…", symbol = "square.and.arrow.down"
    #else
    static let title = "Share or save…", symbol = "square.and.arrow.up"
    #endif

    private static var folder: URL { URL.temporaryDirectory.appending(path: "FormeShared", directoryHint: .isDirectory) }

    /// A copy under the name people know it by. On the same disk that takes no time and no room, however big the file is.
    nonisolated static func copy(_ url: URL, as name: String, in folder: URL) throws -> URL {
        let files = FileManager.default, place = folder.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try files.createDirectory(at: place, withIntermediateDirectories: true)
        let copy = place.appending(path: name)
        try files.copyItem(at: url, to: copy)
        return copy
    }

    static func share(_ url: URL, as name: String, from source: UIView, _ editor: BlockEditor) {
        let folder = folder
        Task { [weak editor, weak source] in
            let result = await Task.detached { () -> Result<URL, Error> in
                // Whatever was shared last has been dealt with.
                try? FileManager.default.removeItem(at: folder)
                return Result { try copy(url, as: name, in: folder) }
            }.value
            guard let editor, let source else { return }
            switch result {
            case .success(let copy):
                #if targetEnvironment(macCatalyst)
                editor.view.present(UIDocumentPickerViewController(forExporting: [copy], asCopy: true))
                #else
                let sheet = UIActivityViewController(activityItems: [copy], applicationActivities: nil)
                sheet.popoverPresentationController?.sourceView = source
                sheet.popoverPresentationController?.sourceRect = source.bounds
                editor.view.present(sheet)
                #endif
            case .failure(let error): editor.media.tell("That file couldn’t be shared", error.localizedDescription)
            }
        }
    }
}
#endif

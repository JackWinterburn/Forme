# Forme

A block editor for iPad, iPhone and Mac (Catalyst), written in Swift. Everything is a block that can be moved, indented or turned into another kind, as in Notion, but typing, selection, dictation and autocorrect are the system's own.

Built for [Saccade](https://github.com/JackWinterburn/Saccade). It has no dependencies.

**Status:** early. The API may still change.

## What it does

- **Blocks:** text, four sizes of heading, bulleted, numbered, to-do and toggle lists, quotes, callouts, code, tables, dividers, images, web bookmarks and files
- **Styles:** bold, italic, underline, strikethrough, highlight, inline code, links, and nine colours for words or what's behind them, on a few words or whole blocks
- **Page style:** a serif or monospaced font, smaller text and full width, for each document
- **Icon and cover:** an emoji and a colour or picture at the top of a document
- **Template buttons:** press one to add a copy of the blocks it holds
- **Adding blocks:** press `/`, or type Markdown such as `# `, `- `, `[] ` or `> `
- **Code:** coloured for 18 languages, with a button to copy it
- **Dates and emoji:** `@friday` or `@3 March`, and `:rocket`
- **Moving blocks:** drag the handle beside a block, or use the keyboard. What is indented beneath a block goes with it.
- **Columns:** drag a block to the side of another, or choose "2 columns" from the `/` menu. Drag the gap to change the widths. On a narrow screen they go one under another.
- **Tabs:** choose "Tabs" from the `/` menu for named tabs that each hold blocks. PDFs, Markdown and HTML have all of them, one after another.
- **Synced blocks:** the same blocks in several places, in one document or many. A change in one is in all of them. To share them between documents, give each editor the same `SyncedBlocks` and save what it says is `unsaved`.
- **Images:** drag their sides to resize them, align them, write a caption, or see them full screen
- **Bookmarks:** a link as a card, with the page's title, description and picture
- **Files:** any file, opened with Quick Look. PDFs can be read in place, and audio and video played there.
- **Tables:** column widths, header rows and columns, coloured cells and merged cells
- **Equations:** LaTeX maths, on a line of its own or among the words, with nothing to download
- **Folding:** a heading or a toggle can hide everything beneath it
- **Contents:** a table of contents that keeps itself up to date, and the headings beside the document when there's room
- **Copy and paste:** formatting survives from websites, Notion, Markdown and rich text
- **Undo:** covers every change, a few words at a time
- **Export:** PDF, Markdown and HTML
- **Merging:** two copies of a document edited apart can be combined without losing words
- **Your own blocks:** any view can be a block

## Use it

Requires iOS or iPadOS 18, or macOS 15 through Mac Catalyst. Add the package in Xcode, then:

```swift
import Forme
import SwiftUI

struct Page: View {
    @State private var editor = BlockEditor(BlockDocument(), device: "my-ipad")

    var body: some View {
        BlockEditorView(editor)
            .safeAreaInset(edge: .bottom) { FormatBar(editor) }
            .onAppear {
                editor.onChange = { /* wait for a pause, then save editor.document */ }
            }
    }
}
```

`BlockDocument` is `Codable`. `device` must always be the same on one device and different on every other, because merging depends on it.

**Images.** The app looks after the files. Set `onAddImage` to show a picker and `onImageData` to take in pasted pictures, then call `insertImage`. Set `image` to find a file from its name. To offer **Replace**, set `onReplaceImage` and call `replaceImage`.

**Bookmarks and files.** `editor.media` holds what these need from your app, and `BlockInsert.bookmark`, `.file`, `.pdf` and `.recording` go in `editor.inserts` to offer them. Forme never uses the network: set `lookUp` to fetch a page's details, which is called only when someone makes or refreshes a bookmark. Set `choose` to show a picker, `take` for files dropped or pasted, and `copy` for large ones pasted from another document. Keep the file, describe it with `AttachedFile.reading`, and call `insertFiles`. Call `stop` when the document closes. `state` says whether a file has arrived, and `filesChanged` has it looked at again.

**Folding.** `editor.headings` lists the headings for an outline, and `editor.reveal(id)` goes to one. `editor.folded` holds what is folded, and `editor.foldable` everything that can be: the headings, and the toggles. It isn't part of the document; to remember it, save it when `onFold` is called.

**Contents.** With room beside the words, the headings are listed at the edge of the window. Set `floatsContents` to false to leave them out, or the document's own setting `floatingContents` for one document. `insert([Block(.contents)])` puts a table of contents in the text.

**Equations.** `insert([.equation("x^2")])` puts one on a line of its own, and `run(.inlineEquation)` makes one of the words selected. People can type `$x^2$` in a line, or `$$` on an empty one. `Equation(source).problem` says why something can't be shown. See [Design](docs/design.md#equations) for what it covers.

**Links of your own.** Add your app's scheme to `linkSchemes` and handle it in `onOpenLink`. `insertLink` puts one in the text.

**Page style.** `editor.pageStyle` is the document's font, size and width. To start new documents with one, use `document.set(style, by: device)`.

**Icon and cover.** Set `offersHeader` to offer them above the words, and `coverSources` for your ways to choose a picture. Keep the file, then set `editor.cover`. `chooseIcon()` and `chooseCover()` open the choices from a menu of yours.

**Template buttons.** Forme shows a sheet to change one. To have images in them, set `onEditTemplate` and show a `TemplateEditor` yourself.

**Counting.** `editor.wordCount` and `editor.selectionWordCount` give words, characters and a rough reading time. They read everything, so ask when a menu opens and not with each change. A SwiftUI menu that reads `editor.revision` counts afresh each time it opens.

**The menu beside a block.** `blockActions` adds items of your own, such as copying a link to it. `editor.reveal(id, flashing: true)` goes to a block and lights it up, and `editor.remove` takes blocks away.

**Menu bar.** Call `BlockMenu.install(in: builder)` from your app delegate's `buildMenu(with:)`. Without it the shortcuts still work.

**Export.** `BlockRenderer(document, width: 475) { … }.pdf(title:)` makes a PDF. `Markdown.write` and `HTML.write` take `document.blocks`.

**Merging.** `BlockDocument.merge(a, b)` combines two copies. `editor.merge(other)` does it while the document is open.

To add your own kind of block, see [Design](docs/design.md#your-own-blocks).

## Shortcuts

| Keys | |
| --- | --- |
| ⌘B ⌘I ⌘U | Bold, italic, underline |
| ⇧⌘X ⇧⌘H ⌘E | Strikethrough, highlight, inline code |
| ⇧⌘C | Last colour used |
| ⌘K | Link |
| ⌥⌘E | Inline equation |
| ⌥⌘0 | Text |
| ⌥⌘1 ⌥⌘2 ⌥⌘3 | Headings 1 to 3 |
| ⌥⌘4 ⌥⌘5 ⌥⌘6 | To-do, bulleted and numbered lists |
| ⌥⌘7 ⌥⌘8 ⌥⌘9 | Quote, code, callout |
| Tab ⇧Tab, or ⌘] ⌘[ | Indent, outdent |
| ⌥⌘↑ ⌥⌘↓ | Move the block |
| ⌘D | Duplicate |
| ⌘↩ | Mark a to-do as done |
| ⌥⌘T | Fold or unfold the section or toggle |
| ⇧↩ | New line in the same block |
| Tab, ↩ in a table | Next cell, next row. Both add a row at the end. |
| ⇧ and an arrow, at the edge of a cell's words | Select several cells |
| Tab, on an image with a caption | Write in the caption |
| Esc | Select the block |

## Work on it

```bash
swift test --filter FormeModelTests
```

```bash
xcodebuild -scheme Forme-Package -derivedDataPath build -destination 'platform=iOS Simulator,name=iPad Pro 11-inch (M4)' test
```

The first runs the model's tests on the Mac in about a second. The second also runs the editor's, which need a simulator; use any you have.

| Folder | Holds |
| --- | --- |
| `Sources/FormeModel` | Blocks, rich text, tables, merging, Markdown and HTML. No UIKit. |
| `Sources/Forme` | The editor, menus, format bar and PDF |

[Design](docs/design.md) explains how it works and why.

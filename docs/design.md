# Design

## One text view

The whole document is one `UITextView`, not a view for each block. That is what lets a selection, a dictated sentence or an autocorrection cross from one block to the next, and it is where editors built from many small text views usually fall down.

Each block is one paragraph. Its details (`BlockInfo`: id, kind, indent and so on) are an attribute on the newline that ends it. Line breaks inside a block are U+2028, so they don't end the paragraph.

`BlockFragment` draws what goes with a kind: bullets, numbers, tick boxes, quote bars and panels. None of it is in the text, so none of it can be selected or copied by accident. The same fragments draw the PDF, so export matches the screen.

`BlockText` converts between blocks and attributed text.

## Changes

- **Typing within a block** is left to the system.
- **Anything that adds, removes or changes blocks** goes through `BlockTextView.edit`, which rewrites whole paragraphs as one step.
- **Return, Markdown and Backspace** are handled in `insertText` and `deleteBackward`. Don't handle them by returning false from `shouldChangeTextIn`: the on-screen keyboard loses its place and deletes words when a key it has already counted is refused.
- **`repair`** runs after changes the system made by itself, and makes sure every paragraph is still a block and no two share an id.

## Undo

The text system's undo remembers positions, and crashes when blocks have changed around it. `History` is an `UndoManager` that ignores what the system registers and records every change to the text itself. Typing is grouped into a few words at a time. Merging in another device's changes clears it.

Changes that leave the document the same, such as the system adjusting a font, aren't recorded.

## Merging

Each block carries a `Version`: how many times each device has changed it. Comparing two versions says whether one follows the other or they were changed apart.

| What happened | Result |
| --- | --- |
| Different blocks changed | Both changes are kept |
| The same block changed on both | Both copies are kept, one after the other |
| Deleted on one, untouched on the other | Deleted |
| Deleted on one, changed on the other | Kept |

Merging gives the same answer whichever way round the copies are, so devices agree without talking to each other. It works by block, not by letter: two people typing in the same paragraph at once would get two paragraphs. Live collaboration would need something finer.

## A document's settings

`DocumentSettings` holds how one document looks, such as its font: named values, each with a `Version` of its own, so two settings changed on two devices are both kept. `BlockEditor.set` changes one as a step that can be undone. `BlockTheme.applying` turns the app's theme into the document's, for the screen and for PDFs alike, and `BlockEditor.restyle` shows the document afresh when either changes.

`PageStyle` is the first three: `font` ("serif" or "mono"), `small` and `wide`. Each is absent when it's as usual, so an ordinary document has no settings at all. A PDF takes the font and size, and has a width of its own.

An app from before there were settings leaves them out when it saves.

## Colours

`BlockColor` is a name, with a shade for light and one for dark (`BlockColor.Shades`, which `BlockTheme` turns into colours). On words it's a `TextStyle`, `.color(_)` or `.background(_)`. On a whole block it's `Block.color` and `Block.background`.

`ColorChoice` is one or the other, or the usual. Use `put` to add one to a set of styles: words have one colour and one thing behind them, so a background takes the place of the highlight and the other way round.

`BlockFragment` draws a block's background as a band across the column. Neighbours with the same background are drawn as one. Each says which they are in an attribute, `.joins`, kept up to date with the list numbers, because a paragraph is only drawn again when something about it has changed. Code and callouts fill their own panel instead, and don't join.

HTML has the light shades as inline styles. When reading, only colours that are ours are taken, or every pasted page would bring its own black along. Markdown has no colours, so they're left out.

A callout's `icon` is an emoji, the name of a system symbol, or empty for none. Without the prop it's the lightbulb.

## Newer documents

A kind this version doesn't know is kept as it is and shown as a placeholder, so editing a document in an older app doesn't lose it. `BlockDocument.format` is for changes too large for that. Apps should refuse to save over a document whose `format` is higher than `BlockDocument.format`.

## Your own blocks

A block that isn't words is an *embed*. The text holds one character for it, as tall as the embed asks, and the editor keeps a view over that place. Dividers, images and tables are made this way. Drawings, boards and calendars can be too.

```swift
struct BoardEmbed: BlockEmbed {
    var isInteractive: Bool { true }

    func height(_ block: Block, width: CGFloat, theme: BlockTheme) -> CGFloat { 320 }
    func makeView(_ block: Block, editor: BlockEditor) -> UIView { BoardView(block) }
    func update(_ view: UIView, _ block: Block, editor: BlockEditor) { (view as? BoardView)?.show(block) }
    func draw(_ block: Block, in rect: CGRect, theme: BlockTheme, image: (String) -> URL?) { /* for PDFs */ }
}

BlockEditor(document, device: id, embeds: [BlockKind("board"): BoardEmbed()])
```

Keep small details in `block.props`. Anything large, or shared between documents, belongs in its own file, with only its id in `props`: a board whose cards all lived in one block would be merged as one block.

From its view, change the block with `editor.change(id, name: "Move Card") { $0.props[…] = … }`, which can be undone. If what changed is in a file of your own, use `editor.recordUndo` to put it in the same undo history. Return true from `focus` if the view can take the keyboard, and the arrow keys will lead into it.

To put something of your own in the menu beside a block, add a `BlockAction` to `editor.blockActions`. It's given the blocks, with those indented beneath them.

To offer it in the `/` and **+** menus, add a `BlockInsert` to `editor.inserts`. With `typed`, writing something such as `[[` chooses it too.

## Contents

A table of contents is an embed whose block holds nothing. What it lists comes from `BlockOutline`, the document's headings, which the editor and the PDF each keep for themselves.

An embed made from the headings returns itself from `BlockEmbed.reading`, holding the outline it's given. When a heading changes, the editor measures its blocks again and calls `update`. It isn't an edit, so there's nothing to undo, save or merge. If the block's top is out of sight above, the page is moved by as much as the block grew, so what's being read stays still.

`History.onReplace` says what each change replaced. If neither the old text nor the new has a heading in it, the headings aren't read again, only their places moved along. `BlockOutline.revision` goes up when they really change, and the layout is kept until then.

`ContentsRail` is the same list beside the document. It's shown when a list fits between the words and the edge of the window, by measuring and not by the size of the window. With every scroll it only looks up which heading the block near the top of the screen comes under.

In a PDF, `BlockEmbed.links` says which parts of an embed lead to which blocks. In Markdown and HTML a table of contents is written as a list of links.

## Tables

A table is an embed whose cells are small text views. Its rows are in the block's `props`, so a table is merged as one block. While a cell has the keyboard, `BlockTextView.field` points to it, and the format bar and shortcuts go there instead of to the document.

Moving to another cell waits until the keyboard has finished with Tab or Return. Moving at once makes it carry on with what it knew about the old cell, such as a capital that was due.

## Folding

Folded blocks stay in the text. `NSTextContentStorageDelegate` tells the layout to pass over their paragraphs, so nothing about the document changes, and folding is not saved in it.

Only folding hides things. If an edit puts blocks that were in sight under a folded heading, the heading unfolds. Moving a folded heading takes its section along, and moves past whole sections.

A toggle folds in the same way. It's a block of words whose contents are the blocks after it that are indented further. `BlockSections` goes through the blocks and says which headings and toggles each comes under. What's in a toggle stays in it: a heading in one ends where the toggle does, and doesn't end the section that the toggle is in.

So that a toggle isn't cut in two, blocks put in or dropped among its contents are indented to match. An open one with nothing in it has an attribute, `.hollow`, which keeps room beneath it for a hint. Like the list numbers, it's worked out and not saved.

## Code

The language is the block's `language` prop. Without one it's plain text, and is stored as it was before there were languages. A name this version doesn't know is kept.

The colours aren't in the text. `CodeLanguage.tokens` says which parts are what, and `BlockFragment` uses that only when it draws a line. Thousands of coloured words in one paragraph take TextKit over a second to lay out, and this takes no longer than plain text. `CodePainter` remembers the last reading of each block.

The space above for the buttons is only on screen (`BlockTheme.hasControls`), so a PDF is laid out as if they weren't there.

## Menus at the caret

`PickMenu` is a list that narrows as you type. The slash menu, dates and emoji are each a small subclass that says what matches. While one has nothing to offer it's out of sight and leaves Return, Tab, Esc and the arrows alone, so an ordinary `@` or `:` isn't in the way.

## Dates

A date is ordinary words with a `TextStyle`, `.date(_)`, that holds the day: `date:2027-01-05`, with a time if it has one, and no time zone. An older version keeps a style it doesn't know and shows the words. A link would have been opened by it as an address.

Changing the words by hand makes them ordinary words again, as they may no longer say what the style does. HTML has `<time datetime>`, and Markdown only the words.

## Limits

- Blocks are in one column. Side-by-side columns don't fit a single text view and would need an embed.
- Dragging words from one place to another is off, because it would carry the ends of paragraphs with it.
- `@` and `:` don't offer dates and emoji in a table's cells.

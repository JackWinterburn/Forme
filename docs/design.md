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

## Icon and cover

Both are settings: `icon` is an emoji, and `cover` is either `{"colors": ["blue", "green"]}` or `{"source": …, "position": 0.5}`, where the position is how far down the picture the band is. A picture's file is the app's to keep, like an image's. **A clean-up of unused files must count `settings.cover?.source`** as well as `Block.sources`.

`PageHeader` is a view in the text view, above the words, which `textContainerInset` makes room for. So it scrolls with them and costs nothing while it does: the picture is decoded once, off the main thread and no larger than needed. Changing either setting leaves the words alone (`differsBelowHeader`), and if the page is scrolled, what's being read stays where it is. `PrintedHeader` draws the same for PDFs, where the first page has less room for words.

The buttons to add them show only in an empty document or with the pointer above the words, in a gap that's there anyway, so nothing moves when they come and go.

## Template buttons

A button's label is its block's `text`. What it adds is in its `props["blocks"]`, whole blocks without versions, and it's merged as one: a template is changed rarely and all at once, and blocks of its own in the document would have to be hidden everywhere else. Pressing it adds `renewed` copies, with new ids and the same files, exactly as **Duplicate** does. A template button in a template is only copied, so nothing can run away.

`Block.sources` gives a block's files with those of its template. Use it, and not `source`, for anything about files. `Block.files` has a video's picture as well, which a block can do without, so a clean-up must count that too. `Block.texts` has a template's words, so search finds them, but they aren't in the word count.

Columns and tabs can be in a template. A synced block there becomes ordinary blocks, because nothing would keep its copy up to date.

`TemplateDraft` is a button being changed, with a `BlockEditor` of its own. Nothing changes in the document until it's saved, as one step. The app's own blocks are only pictures there, because what they keep outside the document is there for one editor.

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

A table is an embed whose cells are small text views. Its rows are in the block's `props`, so a table is merged as one block. While a cell has the keyboard, `BlockTextView.field` points to it, and the format bar and shortcuts go there instead of to the document. `WordField` is what a cell and an image's caption have in common; use it for any other words kept outside the text.

Moving to another cell waits until the keyboard has finished with Tab or Return. Moving at once makes it carry on with what it knew about the old cell, such as a capital that was due.

`BlockTable` keeps the rest beside the rows, and writes each only if it's used, so a plain table is saved as it always was:

- **Widths** are in points beside 17-point words, not shares of the page. A column is as wide as its words need, and those are as big on a phone as on a Mac. Null is a column that looks after itself; those share what's left. **Fit to width** is a mark, not a set of widths, so it fits every screen.
- **Colours** are kept by cell. Colouring a column colours its cells, and a new row carries on any colour that runs all the way down one.
- **Joined cells** are rectangles that never overlap. Joining cells puts all their words in the first, and the cells beneath have none. Every change to a table goes through `BlockTable`, which keeps this true: a row put inside a joined cell makes it taller, words outlive the row they were in, and rows held together move together. If an older version writes in a covered cell, the cells come apart, because words nobody can see are lost.

Several cells are chosen with Shift and a click or an arrow, by dragging a pointer, or with **Select cells**, which has corners to drag. The caret stays in the first one, so the usual commands still have somewhere to go.

## Blocks that hold blocks

Columns, tabs and synced blocks are *containers*: blocks with named parts that each hold blocks.

**In the document** the list stays flat. The container comes first, with its parts' ids in `props["parts"]`. The blocks in it follow as ordinary blocks, each with `props["in"]` saying which container and part it's in. So every block is merged by itself, and an app that doesn't know the kind shows a placeholder and then all the words. Merging can leave the list untidy: a block whose container is gone, or a part with nothing in it. `BlockTree.nest` puts that right, the same way on every device, and never drops a block.

**In the editor** the list is a tree. `BlockTree.nest` moves the blocks into their container's `contents`, and `flatten` moves them back. The container is an embed in the main text, and its paragraph has the only true copy of what's in it.

- `PartsView` keeps a `BlockTextView` for each part, so typing, menus, folding, tables and drawings are the same code as in the main text.
- A part passes its changes up as a change to the container's `contents`. That is what's recorded, so there's one undo history, in order. `History` also notes where the caret was in the part.
- The main text passes changes made any other way, such as undo or merging, down through `PartsView.show`.
- `BlockEditor.text` is the text with the caret, and commands act on it. `editor.view` is always the main text.
- To move blocks between texts, use `BlockTextView.rearrange` with the functions in `BlockTree`. It's one step to undo, and the caret stays with its words.
- `PartHeights` works out how tall a part is without a view, and remembers each block. Copies of a container share one `HeldBlocks`, so comparing and measuring them for each letter typed takes little time. PDFs lay parts out again with a `BlockRenderer` for each.

Containers don't go inside one another. Whatever puts one there gets its blocks one after the other instead.

To make another kind:

1. Add it to `BlockKind.containers`. That covers merging, copying, search, Markdown and moving blocks.
2. Write a `PartsEmbed` and register it in `BlockText.builtIn`. Its `layout` says where each part goes. Leave out a part that isn't on show, as tabs would, and its text is hidden. `printed` can give other blocks to print in its place, such as each tab's name and then its contents.
3. For anything around the parts, such as a row of tabs, subclass `PartsView`, override `arranged`, and return it from `makeView`. Start the parts' frames lower down to leave room.
4. Keep what goes with a part, such as its name, in its `BlockPart.props`, and change it with `editor.change`.
5. Give `HTML.write` a case if the parts shouldn't simply follow one another.

`ColumnsEmbed` and `TabsEmbed` are examples of all of these.

### Tabs

- **Names** are in the parts' props. If two devices rename the same tab, both names are kept, with a slash between them. The count beside the name says which device had seen the other's.
- **An emptied tab stays**, unlike an emptied column (`keepsEmptyParts`), and so does a single tab. Taking tabs apart, or dropping them inside something else, leaves their names as headings.
- **Which one is open** is in `BlockEditor.openTabs`. Like folding, it's a way of looking: not saved in the document, and not something to undo. The app keeps it if it likes, through `onOpenTab`.
- **Going to a hidden block** opens its tab. `place` and `reveal` see to that, and so does undo, for the tab it changes something in. Commands act only on a text that's on show.

### Synced blocks

The same blocks in several places, in one document or in many. They have a small `BlockDocument` of their own, which is saved and merged like any other. `SyncedBlocks` holds those in use. It doesn't read files: the app gives it what's in them with `merge`, and saves what's in `unsaved`.

- **Each place** is a container with the synced block's id in `props["synced"]` and a copy of the blocks. So an older app, a missing file, search and every export still have the words.
- **The copies are replicas.** A block in a copy has the version it has in the synced block, so a copy can be merged with it. `settle` does that when a document is opened or merged, which is how an older app's changes get in, or a lost file comes back. A copy never says that something was deleted, as nothing can tell that from a copy that's out of date.
- **Ids.** A block needs its own in every place. It's the synced block's id for it crossed (XOR) with the place's, so every device works out the same one, and crossing it again goes back. `BlockTree.move` and `takeApart` see to it at the edge, and `follow` keeps the caret with its words.
- **Merging a document** leaves the copies out, then merges each place's by itself. A place that was deleted stays if something in it was changed since, by the same rule as any block.
- **An edit** goes to the synced block, and from there to the other places in the document as part of the same step to undo. In another open document it just appears. That clears what could be undone there, as merging does. Undoing a deletion brings the place back with what it says now.
- **Deleting the last place** leaves the synced block. Undo or another device may want it, and an app can't know that none does.
- **An app that knows columns but not these** takes the blocks out when it saves. Nothing is lost, but the words are then in the document twice: in the synced block, and as ordinary blocks after it.
- They don't go inside one another, or in columns or tabs. The blocks go in as ordinary ones.

## Images

- **Size** is `scale`, the share of the column the image takes up. Without it, an image is its own size or as much of it as fits.
- **The caption** is `caption`, apart from the block's `text`, which describes the image to people who can't see it. That's what Markdown's `![…]` is for, and what documents already have there was never meant to be on the page. In Markdown the caption is the image's title, so it comes back as a caption.
- **Dragging** the side of an image or a column changes the block all the while, with `LiveChange`, and leaves one step to undo.

## Equations

`Equation` reads LaTeX into a tree of `EquationNode`, `EquationLayout` sets the tree with the rules TeX uses, and `EquationBox` draws it as glyphs and lines. There's no web view. The font is STIX Two Math, which every device has, and its MATH table says how far scripts are raised, how thick lines are and which bigger brackets there are. Without it another font does, with rough measurements.

It covers scripts, fractions, roots, Greek, operators, relations, arrows, limits, brackets that grow, matrices, cases, aligned lines, accents, text and the alphabets. It has no macros, colours, numbering or packages. Anything it doesn't know isn't guessed at: the source is shown, with what's wrong. `EquationParser` stops at 8,000 bytes and 20 levels, so nothing pasted can hang it.

**A block** has kind `equation`, and its text is the LaTeX. One wider than the column scrolls sideways on screen, so it can still be read on a phone, and shrinks to fit on paper.

**In a line**, a formula is a run with the style `equation` whose words are the source between dollar signs, `$x^2$`. Copying, searching, undoing and merging work on that and know nothing of maths, and an older version shows the source. `InlineEquations` gives the layout a different paragraph, just as long: an attachment, then zero width joiners, which take up no room and join on to it. So the system sees one character and the caret goes past in one step. `BlockFragment` draws the formula there. One wider than the line shrinks.

- `aroundEquations` keeps a selection from cutting one in half, and `replaceEquations` does the same for deleting by the word.
- If the system leaves part of one behind, `mendEquations` makes it plain words.
- In a table's cell or a caption the source is shown.

**Dollars** are more often money. `InlineEquation.isLikely` decides, for typing and for Markdown alike, and if in doubt says no. When Markdown is written, a formula it would say no to is written the way GitHub does, `` $`5`$ ``, and words it would say yes to have their dollar signs escaped.

## Bookmarks and files

- **A bookmark** (`bookmark`) keeps its address in `url`, and what the page said in `title`, `description`, `site` and `source`, a picture. Those are read from the block and never fetched to show it. Fetching isn't an edit, so undoing a new bookmark is one step. `BlockMedia` remembers what was found, in case it's redone. Refreshing is an edit.
- **A file** (`file`) has its name, size and so on in the block, worked out once when it's added, so a device without the file can still say what it is and leave the right room. `inline` shows its pages or player. `poster` is a second file, with a picture from a video. `Block.files` lists every file that goes with a block.
- **Addresses** only open if they're `http` or `https`, whatever a pasted block says.
- **Playing.** No player is made until someone presses play. One plays at a time, and it stops when its view leaves the window, which is also what happens when its block is deleted.
- **The clipboard** has to be in memory, so files over 10 MB go on it as a place to copy from.

`BlockEmbed.address` makes the whole of an embed a link in a PDF. An embed's view that is `EmbedOptions` adds its own items to the menu beside the block.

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

## Finding

The system's find bar only looks through one text view, so `BlockTextView` gives it a session for `DocumentSearch` instead. That looks through the blocks, in the order they're read, and says where words are by block. So it finds those in a container that's too far off to have a view yet. `showParts(of:)` makes the view when the find bar gets there. Replacing changes the blocks, and **Replace All** is one step to undo. It looks in every tab, and going to a match opens the tab it's in. A synced block that's in a document twice is looked through once, in its first place, so nothing is counted or replaced twice.

## Limits

- A selection can't go from one column to the next, or from a column to the text around it, except as Select All. Find doesn't look inside tables, captions or equations on a line of their own.
- Dragging words from one place to another is off, because it would carry the ends of paragraphs with it.
- `@` and `:` don't offer dates and emoji in a table's cells.

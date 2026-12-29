#if canImport(UIKit)
import FormeModel
import SwiftUI

/// Dates in the text are ordinary words with a style that says which day they mean. Changed by hand, they're only words again.
extension BlockTextView {
    /// The whole of the date a character is part of. Some of it may be bold, so it can be several runs.
    func date(around index: Int) -> (range: NSRange, stamp: DateStamp)? {
        func stamp(_ index: Int) -> DateStamp? { (textStorage.attribute(.styles, at: index, effectiveRange: nil) as? Set<FormeModel.TextStyle>)?.date }
        guard index >= 0, index < string.length, let found = stamp(index) else { return nil }
        let paragraph = paragraph(at: index)
        var start = index, end = index + 1
        while start > paragraph.location, stamp(start - 1) == found { start -= 1 }
        while end < NSMaxRange(paragraph), stamp(end) == found { end += 1 }
        return (NSRange(location: start, length: end - start), found)
    }

    func date(endingAt location: Int) -> NSRange? { date(around: location - 1).flatMap { NSMaxRange($0.range) == location ? $0.range : nil } }

    func date(at point: CGPoint) -> (range: NSRange, stamp: DateStamp)? {
        guard let position = closestPosition(to: point) else { return nil }
        let index = offset(from: beginningOfDocument, to: position)
        for index in [index, index - 1] {
            guard let date = date(around: index), let start = self.position(from: beginningOfDocument, offset: index), let end = self.position(from: start, offset: 1),
                  let range = textRange(from: start, to: end), firstRect(for: range).insetBy(dx: -2, dy: -4).contains(point) else { continue }
            return date
        }
        return nil
    }

    /// Part of a date is no longer that date, so the words of one that's about to be cut into become ordinary ones.
    func loosenDates(cutBy range: NSRange) {
        guard markedTextRange == nil else { return }
        for index in Set([range.location, NSMaxRange(range)]) {
            guard let (whole, _) = date(around: index), index > whole.location, range.location > whole.location || NSMaxRange(range) < NSMaxRange(whole) else { continue }
            func loosen() {
                rewrite {
                    textStorage.enumerateAttribute(.styles, in: whole) { value, run, _ in
                        let styles = (value as? Set<FormeModel.TextStyle>)?.withoutDate ?? []
                        if styles.isEmpty { textStorage.removeAttribute(.styles, range: run) } else { textStorage.addAttribute(.styles, value: styles, range: run) }
                    }
                    format.style(textStorage, in: whole)
                }
            }
            // A part passes this up along with what's typed.
            if isPart { loosen(); continue }
            history.group(joiningTyping: true) { loosen() }
            history.settle(selectedRange)
        }
    }

    // MARK: Putting one in

    func openDates(at start: Int, trigger: String = "") {
        open(DateMenu(trigger: trigger, theme: theme) { [weak self] choice in
            guard let self else { return }
            switch choice {
            case .date(let stamp): put(stamp)
            case .calendar:
                put(DateStamp(.now))
                // Once the keyboard has finished with the Return that chose this.
                DispatchQueue.main.async { [weak self] in if let self { chooseDate(at: selectedRange.location - 1) } }
            }
        }, at: start)
    }

    private func put(_ stamp: DateStamp) { replaceTyped(with: RichText([.init(stamp.words(), stylesAtCaret.styles.putting(.date(stamp)))]), name: "Date") }

    // MARK: Changing one

    /// Opens a calendar on the date a character is part of.
    func chooseDate(at index: Int) {
        layoutIfNeeded()
        guard let presenter, let (range, stamp) = date(around: index) else { return }
        let place = place(at: range.location)
        let picker = UIHostingController(rootView: DateCard(stamp: stamp) { [weak self] in self?.setDate($0, at: place) })
        picker.sizingOptions = .preferredContentSize
        picker.modalPresentationStyle = .popover
        picker.overrideUserInterfaceStyle = traitCollection.userInterfaceStyle
        guard let popover = picker.popoverPresentationController else { return }
        popover.delegate = PopoverKeeper.shared
        popover.sourceView = self
        if let start = position(from: beginningOfDocument, offset: range.location), let end = position(from: start, offset: range.length), let words = textRange(from: start, to: end) { popover.sourceRect = firstRect(for: words) }
        presenter.present(picker, animated: true)
    }

    func setDate(_ stamp: DateStamp, at place: Place) {
        guard let start = location(of: place), let (range, _) = date(around: start) else { return }
        let offset = range.location - paragraph(at: start).location
        change(place.block, name: "Date", joining: "date \(offset)") { block in
            let styles = block.text.slice(offset..<(offset + range.length)).runs.first?.styles ?? []
            block.text = block.text.replacing(offset..<(offset + range.length), with: RichText([.init(stamp.words(), styles.putting(.date(stamp)))]))
        }
    }

    /// The date that the menu beside a block changes: the one with the caret, or the first.
    func dateToChange(in range: NSRange) -> Int? {
        let caret = selectedRange.location
        if NSLocationInRange(caret, range), let index = [caret, caret - 1].first(where: { $0 >= range.location && date(around: $0) != nil }) { return index }
        var found: Int?
        textStorage.enumerateAttribute(.styles, in: range) { value, run, stop in
            guard (value as? Set<FormeModel.TextStyle>)?.date != nil else { return }
            found = run.location
            stop.pointee = true
        }
        return found
    }
}

/// A calendar, and a time if it's to have one.
private struct DateCard: View {
    @State var stamp: DateStamp
    let onChange: (DateStamp) -> Void

    private var date: Binding<Date> { Binding { stamp.date() } set: { set(DateStamp($0, hasTime: stamp.minutes != nil)) } }

    private func set(_ new: DateStamp) {
        stamp = new
        onChange(new)
    }

    var body: some View {
        VStack(spacing: 8) {
            DatePicker("Date", selection: date, displayedComponents: .date).datePickerStyle(.graphical).labelsHidden()
            Divider()
            HStack {
                Toggle("Time", isOn: Binding { stamp.minutes != nil } set: { hasTime in
                    // The time now is somewhere to start from.
                    let now = DateStamp(.now, hasTime: true)
                    if let new = DateStamp(year: stamp.year, month: stamp.month, day: stamp.day, minutes: hasTime ? now.minutes : nil) { set(new) }
                }).fixedSize()
                Spacer(minLength: 8)
                if stamp.minutes != nil { DatePicker("Time", selection: date, displayedComponents: .hourAndMinute).labelsHidden() }
            }
            .frame(minHeight: 36)
        }
        .frame(width: 300)
        .padding(12)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}
#endif

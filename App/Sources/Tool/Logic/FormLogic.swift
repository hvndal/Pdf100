import Foundation
import ToolModel

/// What the options screen knows: the values, the repeated passwords and the files.
struct ToolFormState: Equatable {
    var values: OptionValues
    /// Second typing of a new password, by option id.
    var confirmations: [String: String] = [:]
    init(_ tool: Tool) { values = OptionValues(defaultsFor: tool) }
}

enum FormLogic {
    static func isVisible(_ spec: OptionSpec, _ values: OptionValues) -> Bool {
        guard let rule = spec.visibleWhen else { return true }
        let now: String = switch values[rule.option] {
        case let .string(s)?: s
        case let .bool(b)?: b ? "true" : "false"
        case let .number(n)?: NumberText.text(n)
        default: ""
        }
        return rule.values.contains(now)
    }
    static func visible(_ tool: Tool, _ values: OptionValues) -> [OptionSpec] { tool.options.filter { isVisible($0, values) } }

    /// Neighboring switches, menus and numbers share one card. Everything else stands alone.
    struct Block: Identifiable, Equatable { let specs: [OptionSpec]; let isCard: Bool; var id: String { (isCard ? "card." : "") + (specs.first?.id ?? "") } }
    static func blocks(_ specs: [OptionSpec]) -> [Block] {
        var out: [Block] = []
        for s in specs {
            let row = switch s.kind { case .toggle, .menu, .number, .file, .image: true; default: false }
            if row, let last = out.last, last.isCard { out[out.count - 1] = Block(specs: last.specs + [s], isCard: true) } else { out.append(Block(specs: [s], isCard: row)) }
        }
        return out
    }

    /// What is wrong with one option, in words, or nil. `isQuiet` problems grey the button without scolding someone who hasn't typed yet.
    struct Problem: Equatable { let text: String; var isQuiet = false }
    static func problem(_ spec: OptionSpec, _ state: ToolFormState, tool: ToolID, pageCount: Int?, needsPassword: Bool = true) -> Problem? {
        let v = state.values
        switch spec.kind {
        case .pages:
            do {
                let text = v.string(spec.id), pages = try PageSelection.parse(text, pageCount: pageCount ?? 100_000)
                return pages.isEmpty ? Problem(text: "Type a page, such as 1-3.") : nil
            } catch let p as PageSelection.Problem { return Problem(text: p.message) } catch { return Problem(text: "Check the page numbers.") }
        case let .password(confirm):
            let first = v.string(spec.id), second = state.confirmations[spec.id] ?? ""
            if first.isEmpty { return needsPassword && tool != "certificate" ? Problem(text: "Type a password.", isQuiet: true) : nil }
            guard confirm else { return nil }
            if first.utf8.count > 127 { return Problem(text: "That's too long. Use up to 127 characters.") }
            if second.isEmpty { return Problem(text: "Type it again to be sure.", isQuiet: true) }
            return first == second ? nil : Problem(text: "Passwords don't match yet.")
        case .image, .file:
            return v.file(spec.id) == nil ? Problem(text: spec.kind == .image ? "Choose a picture first." : "Choose a file first.", isQuiet: true) : nil
        case .number:
            if let pageCount, spec.id == "page", v.int(spec.id) > pageCount { return Problem(text: pageCount == 1 ? "This file has only 1 page." : "This file has \(pageCount) pages.") }
            return nil
        case .text:
            let empty = v.string(spec.id).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            return tool == "watermark-text" && spec.id == "text" && empty ? Problem(text: "Type the words to show.") : nil
        default: return nil
        }
    }
    /// The first reason the tool can't run yet.
    static func problem(_ tool: Tool, _ state: ToolFormState, fileCount: Int, pageCount: Int?, needsPassword: Bool = true) -> Problem? {
        for s in visible(tool, state.values) { if let p = problem(s, state, tool: tool.id, pageCount: pageCount, needsPassword: needsPassword) { return p } }
        let v = state.values
        switch tool.id {
        case "header-footer":
            if ["headerLeft", "header", "headerRight", "footerLeft", "footer", "footerRight"].allSatisfy({ v.string($0).trimmingCharacters(in: .whitespaces).isEmpty }) { return Problem(text: "Type some text first.", isQuiet: true) }
        case "auto-redact":
            if !["emails", "phones", "cards", "ids", "dates"].contains(where: { v.bool($0) }), v.strings("words").isEmpty { return Problem(text: "Choose what to look for.", isQuiet: true) }
        case "from-html":
            if fileCount == 0, v.string("url").trimmingCharacters(in: .whitespaces).isEmpty { return Problem(text: "Type a web address or add a file.", isQuiet: true) }
        // These would change nothing, and the tool could only say so after the button was pressed.
        case "adjust-colors":
            if ["brightness", "contrast", "saturation"].allSatisfy({ v.double($0) == 0 }) { return Problem(text: "Move a slider first.", isQuiet: true) }
        case "scale":
            if v.double("percent") == 100 { return Problem(text: "Pick a size other than 100%.", isQuiet: true) }
        default: break
        }
        return nil
    }

    /// The main button says what will happen, with real numbers where they are known.
    static func buttonTitle(_ tool: Tool, _ values: OptionValues, fileCount: Int, pageCount: Int?) -> String {
        func files(_ n: Int) -> String { n == 1 ? "1 file" : "\(n) files" }
        switch tool.id {
        case "merge": return fileCount > 1 ? "Merge \(fileCount) files" : tool.action
        case "split-every":
            guard let pageCount, pageCount > 0 else { return tool.action }
            let each = max(1, values.int("count", 1))
            return "Split into \(files((pageCount + each - 1) / each))"
        case "split-single": return pageCount.map { "Split into \(files($0))" } ?? tool.action
        case "to-bmp-gif" where values.string("format") == "animated": return "Export 1 image"
        case "to-png", "to-jpg", "to-webp", "to-heic", "to-bmp-gif":
            guard let pageCount, let n = try? PageSelection.parse(values.string("pages"), pageCount: pageCount).count, n > 0 else { return tool.action }
            return n == 1 ? "Export 1 image" : "Export \(n) images"
        default: return tool.action
        }
    }

    enum Strength: Int { case weak = 1, fair, good, strong
        var title: String { switch self { case .weak: "Weak"; case .fair: "Fair"; case .good: "Good"; case .strong: "Strong" } } }
    /// Length matters most. Repeats and a single kind of character count against it.
    static func strength(_ password: String) -> Strength {
        let set = Set(password)
        var kinds = 0
        if password.contains(where: \.isLowercase) { kinds += 1 }
        if password.contains(where: \.isUppercase) { kinds += 1 }
        if password.contains(where: \.isNumber) { kinds += 1 }
        if password.contains(where: { !$0.isLetter && !$0.isNumber }) { kinds += 1 }
        let score = min(password.count, set.count * 2) + kinds * 2
        return score >= 18 ? .strong : score >= 13 ? .good : score >= 9 ? .fair : .weak
    }
}

/// Numbers as people type and read them.
enum NumberText {
    static func allowsFractions(_ range: ClosedRange<Double>, unit: String) -> Bool { unit == "MB" || unit == "cm" || range.lowerBound != range.lowerBound.rounded() }
    static func step(_ range: ClosedRange<Double>, unit: String) -> Double { unit == "KB" ? 100 : 1 }
    static func text(_ v: Double) -> String { v == v.rounded() && abs(v) < 1e15 ? String(Int(v)) : String(format: "%g", (v * 100).rounded() / 100) }
    /// Accepts "2.5" and "2,5", in any digits. Nil if it isn't a number.
    static func parse(_ s: String, range: ClosedRange<Double>, unit: String) -> Double? {
        guard let v = Double(TypedDigits.plain(s).trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")), v.isFinite else { return nil }
        let clamped = min(max(v, range.lowerBound), range.upperBound)
        return allowsFractions(range, unit: unit) ? clamped : clamped.rounded()
    }
    static func stepped(_ v: Double, by n: Double, range: ClosedRange<Double>, unit: String) -> Double {
        let s = step(range, unit: unit)
        // Snap to whole steps, so 250 KB goes to 300 and not 350.
        let next = n > 0 ? (v / s).rounded(.down) * s + s : (v / s).rounded(.up) * s - s
        return min(max(next, range.lowerBound), range.upperBound)
    }
}

/// Which pages the live preview copies, and which page of the result to show.
struct PreviewPlan: Equatable {
    /// Zero-based pages of the original. Nil is a blank page.
    var pages: [Int?]
    var show = 0
    /// Options changed for the copy, because page numbers differ there.
    var overrides: [String: OptionValue] = [:]

    init(_ tool: ToolID, _ v: OptionValues, pageCount: Int) {
        let count = max(1, pageCount)
        func at(_ option: String) -> Int { min(max(1, v.int(option, 1)), count) - 1 }
        switch tool {
        case "n-up": pages = Array(0..<min(count, max(2, Int(v.string("count")) ?? 2)))
        case "booklet":
            // The first sheet holds the last page and page 1, so a long file still previews correctly with four pages.
            let full = (count + 3) / 4 * 4
            pages = [0, 1, full - 2, full - 1].map { $0 < count ? $0 : nil }
        case "poster": pages = [at("page")]; overrides["page"] = .number(1)
        case "insert-pages":
            overrides["count"] = .number(1)
            switch v.string("where") {
            case "start": pages = [0]
            case "after": pages = [at("page")]; show = 1; overrides["page"] = .number(1)
            case "every": pages = [0]; show = 1
            default: pages = [count - 1]; show = 1
            }
        case "page-numbers":
            pages = v.string("format").lowercased().contains("of") ? Self.padded(count) : Array(0..<min(count, 2))
            show = v.bool("skipFirst") && count > 1 ? 1 : 0
        case "header-footer" where v.values.values.contains(where: { if case let .string(s) = $0 { s.contains("{pages}") } else { false } }): pages = Self.padded(count)
        case "trim-margins" where v.bool("uniform"):
            // One size for all pages depends on every page. Pages from across the file come close, and stay quick in a long book.
            let some = min(count, 12)
            pages = (0..<some).map { some == count ? $0 : $0 * (count - 1) / (some - 1) }
        default:
            let chosen = (try? PageSelection.parse(v.string("pages"), pageCount: count))?.first
            pages = [chosen ?? 0]
        }
        if v["pages"] != nil { overrides["pages"] = .string("") }
    }
    /// The first two pages, then empty ones, so "1 of 240" shows the right total without copying the whole file.
    private static func padded(_ count: Int) -> [Int?] { (0..<min(count, 3000)).map { $0 < 2 ? $0 : nil } }
}

/// Short suggestions under a result.
enum NextTools {
    static func after(_ tool: ToolID, count: Int, kinds: Set<FileKind>) -> [Tool] {
        let ids: [ToolID] = if kinds == [.pdf] {
            count > 1 ? ["merge", "compress", "encrypt"] : tool == "encrypt" || tool == "permissions" ? [] : ["compress", "encrypt", "sign", "merge", "ocr"]
        } else if kinds.count == 1, let kind = kinds.first, FileKind.images.contains(kind) {
            Catalog.tools(in: .create).filter { $0.input.kinds == [kind] }.map(\.id)
        } else { [] }
        return ids.filter { $0 != tool }.prefix(3).compactMap(Catalog.tool)
    }
    /// Leaves the way out of an error only if it leads somewhere: to another tool, and one that can open these files.
    static func withUsefulFix(_ error: ToolError, after tool: ToolID, files: [InputFile]) -> ToolError {
        let kinds = files.compactMap(\.kind)
        if let fix = error.fix, fix != tool, kinds.count == files.count, Catalog.tool(fix)?.accepts(kinds, count: files.count) == true { return error }
        var e = error; e.fix = nil; return e
    }
    /// The mascot shows up for the first result and every tenth one after that.
    static func isMascotMoment(_ finished: Int) -> Bool { finished == 1 || finished % 10 == 0 }
}

/// The words about files that aren't saved yet.
enum UnsavedText {
    static func title(loose: Int, of count: Int) -> String {
        if loose < count { return "\(loose) of \(count) files \(loose == 1 ? "isn't" : "aren't") saved yet" }
        return count == 1 ? "This file isn't saved yet" : "These files aren't saved yet"
    }
    /// For files an earlier run of the app left behind.
    static func offer(_ files: [URL]) -> String {
        let what = files.count == 1 ? "“\(files[0].lastPathComponent)”" : "\(files.count) files"
        return "PDF 100 was closed before you could save \(what)."
    }
}

/// Reads one file name typed by a person.
enum FileNameText {
    /// A safe name for a file found inside a PDF. Whoever made the PDF chose the name, so folders in it are dropped.
    static func attachment(_ s: String) -> String {
        let last = s.replacingOccurrences(of: "\\", with: "/").split(separator: "/").last.map(String.init) ?? ""
        return clean(last) ?? "Attachment"
    }
    /// A new name for a file that keeps its ending. Typing the ending as well mustn't double it.
    static func clean(_ s: String, for url: URL) -> String? {
        guard let name = clean(s) else { return nil }
        let ending = ".\(url.pathExtension)"
        guard ending.count > 1, name.count > ending.count, name.lowercased().hasSuffix(ending.lowercased()) else { return name }
        return clean(String(name.dropLast(ending.count)))
    }
    static func clean(_ s: String) -> String? {
        let t = s.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters)).joined(separator: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        let noDots = String(t.drop { $0 == "." })
        return noDots.isEmpty ? nil : String(noDots.prefix(120))
    }
}

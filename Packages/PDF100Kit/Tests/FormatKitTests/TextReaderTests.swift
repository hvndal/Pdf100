import Foundation
import Testing
@testable import FormatKit

@Suite struct TextReaderTests {
    private func md(_ s: String) throws -> String { try Sample.body(MarkdownReader.read(Data(s.utf8), name: "Notes.md")) }

    @Test func markdownBlocks() throws {
        let html = try md("Title\n=====\n\n## Two ##\n\npara *em* **strong** `a<b` \\*no\\*\nnext  \nbroken\n\n> quote\ngoes on\n\n- a\n- b\n   1. one\n   2. two\n\n```js\nif (a < b) {}\n```\n\n    indented\n\n***\n")
        for part in ["<h1>Title</h1>", "<h2>Two</h2>", "<em>em</em>", "<strong>strong</strong>", "<code>a&lt;b</code>", "*no*", "next<br>broken", "<blockquote><p>quote\ngoes on</p>", "<li>a</li>", "<ol><li>one</li>", "if (a &lt; b) {}", "<pre><code>indented</code></pre>", "<hr>"] { #expect(html.contains(part), "\(part)") }
    }

    @Test func markdownTablesTasksAndNotes() throws {
        let html = try md("| A | B |\n|:-:|--:|\n| x\\|y | ~~2~~ |\n| z |\n\n- [x] done\n- [ ] open\n\nSee[^n] https://example.com/a_b. and <me@example.com>\n\n[^n]: The *note*\n")
        #expect(html.contains("<th style=\"text-align:center\">A</th>") && html.contains("<td style=\"text-align:center\">x|y</td><td style=\"text-align:right\"><del>2</del></td>"))
        #expect(html.contains("\u{2611}") && html.contains("\u{2610}") && html.contains("<sup>1</sup>") && html.contains("The <em>note</em>"))
        #expect(html.contains("<a href=\"https://example.com/a_b\">https://example.com/a_b</a>.") && html.contains("mailto:me@example.com"))
    }

    @Test func hebrewStartsOnTheRight() throws {
        #expect(try MarkdownReader.read(Data("# משימות\n\n- לקנות חלב (2 ליטר).".utf8), name: "a.md").html.contains("<html dir=\"rtl\">"))
        let english = try MarkdownReader.read(Data("# Tasks\n\nשלום".utf8), name: "a.md").html
        #expect(!english.contains("dir=\"rtl\"") && english.contains("unicode-bidi:plaintext;text-align:start"))
        #expect(MailPage.html("שלום רב,\n> תודה", isFlowed: false).hasPrefix("<div class=\"mail-t\" dir=\"rtl\">") && MailPage.html("Hi", isFlowed: false).hasPrefix("<div class=\"mail-t\">"))
    }
    @Test func markdownIsHarmless() throws {
        let html = try md("<script>alert(1)</script>\n\n[x](javascript:alert(1)) ![pic](https://example.com/a.png) <b onclick=x>\n\n[ref]\n\n[ref]: https://example.com/r \"T\"\n")
        #expect(!html.contains("<script") && !html.contains("href=\"javascript") && !html.contains("<img") && !html.contains("<b "))
        #expect(html.contains("&lt;script&gt;") && html.contains("<a href=\"https://example.com/a.png\">pic</a>") && html.contains("<a href=\"https://example.com/r\">ref</a>"))
    }

    @Test func markdownTitleAndSettings() throws {
        let a = try MarkdownReader.read(Data("---\ntitle: \"My page\"\ntags: x\n---\n# Head\n".utf8), name: "a.md")
        #expect(a.title == "My page" && !a.html.contains("tags"))
        #expect(try MarkdownReader.read(Data("# Head *one*".utf8), name: "a.md").title == "Head one" && MarkdownReader.read(Data("text".utf8), name: "Notes.md").title == "Notes")
        // A picture inside of the text is kept.
        let data = Sample.png(3, 3)
        #expect(try MarkdownReader.read(Data("![p](data:image/png;base64,\(data.base64EncodedString()))".utf8), name: "a.md").resources.values.first == data)
    }

    @Test func rtfTextStylesAndLetters() throws {
        let rtf = #"{\rtf1\ansi\ansicpg1252{\fonttbl{\f0 Arial;}{\f1\fcharset204 Times;}}{\colortbl;\red255\green0\blue0;}{\info{\title T\u233?st}}{\*\unknown hidden}\pard\qc\f0\fs36\b Big\b0\par\pard\fs24 {\cf1 red} {\f1 \'cf\'f0\'e8} \u8364? \u-10179?\u-8704? \'93q\'94\par{\field{\*\fldinst HYPERLINK "https://example.com/"}{\fldrslt link}}\par}"#
        let page = try RTFReader.read(Data(rtf.utf8), name: "a.rtf"), html = Sample.body(page), text = Sample.text(page)
        #expect(page.title == "Tést" && text.contains("При") && text.contains("€ 😀 “q”") && !text.contains("hidden"))
        #expect(html.contains("text-align:center") && html.contains("18pt") && html.contains("#ff0000") && html.contains("<a href=\"https://example.com/\">link</a>"))
    }

    @Test func rtfTablesAndPictures() throws {
        let png = Sample.png(8, 4), hex = png.map { String($0, radix: 16).count == 1 ? "0" + String($0, radix: 16) : String($0, radix: 16) }.joined()
        let rtf = "{\\rtf1 \\trowd\\cellx1440\\cellx2880\\intbl a\\cell b\\cell\\row\\trowd\\clmgf\\cellx1440\\clmrg\\cellx2880\\intbl wide\\cell\\cell\\row\\pard {\\pict\\pngblip\\picwgoal1440\\pichgoal720 \(hex)}\\par\\page end}"
        let page = try RTFReader.read(Data(rtf.utf8), name: "a.rtf")
        #expect(Sample.text(page).contains("a\n|b\n|") && page.html.contains("colspan=\"2\"") && page.html.contains("width:72pt") && page.resources.values.first == png)
        #expect(Sample.reason { _ = try RTFReader.read(Data("plain".utf8), name: "a.rtf") } == .damaged)
    }
}

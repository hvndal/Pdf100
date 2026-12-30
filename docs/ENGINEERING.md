# PDF 100 engineering guide

An iPhone app (iOS 17+, SwiftUI) with exactly 100 offline PDF tools. No servers. Files never leave the phone.

## Map

| Path | What it is | Tested on Linux |
|---|---|---|
| `Packages/PDF100Kit/Sources/ToolModel` | The contract: catalog of 100 tools, options, jobs, results, search | yes |
| `Packages/PDF100Kit/Sources/QPDFKit` | Swift API over qpdf: objects, pages, encryption, repair, page geometry, stamping | yes |
| `Packages/PDF100Kit/Sources/FormatKit` | File formats in pure Swift: ZIP, EPUB, DOCX, PPTX, XLSX, RTF, ODF, email, CSV, ASN.1 | yes |
| `Packages/PDF100Kit/Sources/PDFTools` | One `ToolRunner` per tool or family. Uses Apple frameworks | no, Mac build only |
| `App/Sources` | The SwiftUI app. Talks to tools only through `ToolEngine.run` | no |
| `design/` | The approved design. `design/src/*.js` holds every screen with its motion and wording notes | |

## Rules

- **Never fake a result.** If a tool can only do part of a job, do that part and say what was left out in `ToolResult.notes`. If it can't do it, throw a `ToolError` that says what to do next.
- **Never change an input file.** Write only inside `job.directory`, through `job.output(name, ext)`.
- **Keep what's there.** Prefer editing with `QPDFKit` (stamp, box changes, object edits) over redrawing pages, so text, links, forms and bookmarks survive. Redraw only when the task needs pixels, and then keep the text searchable.
- **Stay small in memory.** One page at a time, `autoreleasepool` around bitmaps, `Task.checkCancellation()` in every loop, `job.report(.page(n, of: total))` per page.
- **Option ids are the contract.** Read them from `ToolModel/Catalog.swift`; never invent one.
- **Apple API only for iOS 17**, or guard newer calls with `if #available`. `PDFTools` also compiles for macOS 14, because its tests run there: no UIKit without `#if canImport(UIKit)` and an AppKit or Core Graphics path beside it.
- **Swift 5 language mode.** Avoid data race warnings, but they don't fail the build.
- **Words:** plain, short, sentence case, no jargon, no exclamation marks, no apology. An error says what happened, then what to do.
- **UI:** use only `Theme`, `Font` extensions, `Motion`, `Haptics` and `Components.swift`. Light and dark both work. Dynamic Type up to accessibility sizes, VoiceOver labels, 44 pt targets, Reduce Motion respected.
- **No force unwraps** on anything that depends on a file. No `print`, no TODOs, no placeholder screens.
- Comments explain why, not what.

## Checking work without a Mac

```sh
export PATH=/opt/swift/usr/bin:$PATH
swift test --package-path Packages/PDF100Kit --scratch-path /opt/build/<yours> --filter <Suite>   # Linux parts
swiftc -frontend -parse File.swift                                                               # syntax of Apple-only files
```

Apple-only code compiles on the GitHub Mac runner after a push. `scripts/ci.sh` waits for it and prints errors. `scripts/project.sh` regenerates the Xcode project after adding files.

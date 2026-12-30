import Foundation
import QPDFKit

/// Replaces what a page shows with a picture of it, and keeps the page's own text, in its place and invisible, so it can still be searched and copied.
enum PagePicture {
    static func install(_ jpeg: Data, width: Int, height: Int, isGray: Bool, on index: Int, of doc: QPDFDocument, _ stripper: PageStripper) {
        let page = doc.page(index), g = doc.geometry(ofPage: index), text = stripper.strip(page)
        let picture = doc.newStream(jpeg, filter: "/DCTDecode")
        picture["/Type"] = doc.newName("XObject"); picture["/Subtype"] = doc.newName("Image")
        picture["/Width"] = doc.newInt(width); picture["/Height"] = doc.newInt(height); picture["/BitsPerComponent"] = doc.newInt(8)
        picture["/ColorSpace"] = doc.newName(isGray ? "DeviceGray" : "DeviceRGB")
        let group = doc.newDictionary()
        if let old = text.resources["/XObject"] { for k in old.keys { group[k] = old[k] } }
        var name = "/PagePicture", n = 2
        while group.has(name) { name = "/PagePicture\(n)"; n += 1 }
        group[name] = picture
        text.resources["/XObject"] = group
        // The text goes first, under the picture. Some fonts draw even when they are told to be invisible.
        let place = PDFMatrix(g.displayWidth, 0, 0, g.displayHeight, 0, 0).then(g.toPage)
        let content = Data("q\n".utf8) + text.content + Data("Q\nq \(place.operatorText) \(name) Do Q\n".utf8)
        page["/Contents"] = doc.newStream(content); page["/Resources"] = text.resources
        page["/Group"] = nil; page["/Thumb"] = nil
        // The picture shows a link's frame already.
        for a in page["/Annots"]?.array ?? [] where a.isDictionary && a["/Subtype"]?.name == "/Link" { a["/Border"] = doc.newArray(numbers: [0, 0, 0]); a["/BS"] = nil }
    }
    /// How many colors each dot of a JPEG has: 1 is gray, 3 is color, 4 is press color.
    static func channels(ofJPEG d: Data) -> Int? {
        let b = [UInt8](d)
        var i = 2
        guard b.count > 4, b[0] == 0xFF, b[1] == 0xD8 else { return nil }
        while i + 9 < b.count {
            guard b[i] == 0xFF else { i += 1; continue }
            let m = b[i + 1]
            if m == 0xFF { i += 1; continue }
            if (0xC0...0xCF).contains(m), ![0xC4, 0xC8, 0xCC].contains(m) { return Int(b[i + 9]) }
            if m == 0x01 || (0xD0...0xD9).contains(m) { i += 2; continue }
            i += 2 + Int(b[i + 2]) << 8 + Int(b[i + 3])
        }
        return nil
    }
}

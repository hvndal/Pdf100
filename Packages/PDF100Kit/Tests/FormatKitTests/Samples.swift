import Foundation
@testable import FormatKit

/// Small files and helpers for the format tests.
enum Sample {
    static func zip(_ parts: [(String, String)], _ files: [String: Data] = [:]) throws -> Data {
        let w = ZipWriter()
        for (path, text) in parts { w.add(path, Data(text.utf8)) }
        for (path, data) in files.sorted(by: { $0.key < $1.key }) { w.add(path, data) }
        return try w.finish()
    }
    /// The same ZIP with one part that can't be unpacked any more.
    static func damage(_ zip: Data, _ path: String) -> Data {
        var out = zip
        // The name stands before the content and again in the list at the end.
        if let name = zip.range(of: Data(path.utf8)) { out[name.upperBound] ^= 0xFF; out[name.upperBound + 1] ^= 0xFF }
        return out
    }
    /// A PNG in one color.
    static func png(_ width: Int, _ height: Int, _ color: [UInt8] = [200, 30, 30]) -> Data {
        func chunk(_ type: String, _ d: Data) -> Data {
            let body = Data(type.utf8) + d
            return big(d.count) + body + big(Int(CRC32.of(body)))
        }
        func big(_ v: Int) -> Data { Data([UInt8(v >> 24 & 255), UInt8(v >> 16 & 255), UInt8(v >> 8 & 255), UInt8(v & 255)]) }
        let row = Data([0]) + Data((0..<width).flatMap { _ in color }), raw = Data((0..<height).flatMap { _ in row })
        var a: UInt32 = 1, b: UInt32 = 0
        for x in raw { a = (a + UInt32(x)) % 65521; b = (b + a) % 65521 }
        return Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + chunk("IHDR", big(width) + big(height) + Data([8, 2, 0, 0, 0])) + chunk("IDAT", Data([0x78, 0x9C]) + Deflate.deflate(raw) + big(Int(b << 16 | a))) + chunk("IEND", Data())
    }
    static func body(_ b: HTMLBundle) -> String { b.html.range(of: "<body>").map { String(b.html[$0.upperBound...]) } ?? "" }
    /// The words that a page shows.
    static func text(_ b: HTMLBundle) -> String { Entities.plain(body(b).replacingOccurrences(of: "</p>", with: "\n").replacingOccurrences(of: "</td>", with: "|").replacingOccurrences(of: "</tr>", with: "\n")) }
    static func reason(_ work: () throws -> Void) -> FormatError.Reason? { do { try work(); return nil } catch let e as FormatError { return e.reason } catch { return nil } }

    static func plain(_ s: String) -> Data { Data(base64Encoded: s.filter { !$0.isWhitespace }) ?? Data() }
    static func packed(_ s: String) -> Data { (try? Deflate.inflate(plain(s), limit: 1 << 22)) ?? Data() }

    // The archives come from the tests of libarchive (BSD).

    /// quick.msg of Apache POI (Apache 2.0).
    static let quickMsg = packed("""
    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
    """)
    /// HTMLBodyBinary_UTF-8.msg of Apache POI (Apache 2.0).
    static let utf8Msg = packed("""
    u3Be8MHCjVIPGdCANQMzw7//nAxsSGKMyAoEGBiYoGL//v//D5P/PwqGFAhiyAfCEgYFBleGPCBdxFDJQAoQY2BlhJnFRqQeZiA+AE1M8UCYx5DIkMuQypDJkALklQFZRQzFQF4+UMaQQY/BAI9ZGgyMcPuZGUgHIPuLGUoZkoBkCUM61L54IAZBIyA2BNO4gBYDEyNy
    eBJj5z8kdfjtNybKflA+ZIHmPVLtB+n7C+T/g2JWqPwoGBkAlA2ZoHEOw2yjaWDEAMJlNa8JG7zUBpHsfNByngNEyDGYg9sIIlD13AzSYHlGuP6P9iA+OwuMfw/Mf/kXwpdjkALr54SqZ2IUFgDxfaB8Qu4PLk3KSk0uUfj25I8ClE2S/z0DfPX88ktSyQ0/G0UXf+eQ
    yABXhYyS3Bw7GwiZm1qSqJCckVhUnFpiG6NUWpKmaxGjZGeTlJ9SaecR4uujcHjb4SWH99jog0Vs9MHaaBF/lNV/JnSp/wqA9X0+kATV+yXAej8V6BZi2wEGZNgPAguI8L8xMG0bgEPAFa//2aGZgVj7QTlJmAj7DRkcibIfud1NjP0ssMyLx35DsL3GRMc/Kwn+Z0XK
    36NgYAEA
    """)
    static let rar4 = plain("""
    UmFyIRoHAM+QcwAADQAAAAAAAACEUnQgkDIAFAAAABQAAAADQqLIvrd22j4UMAgApIEAAHRlc3QudHh0gAi3dto+t3baPnRlc3QgdGV4dCBkb2N1bWVudA0KnS90IJAyAAgAAAAIAAAAA3tEybbRTNg+FDAIAP+hAAB0ZXN0bGlua8AI0UzYPlBf2j50ZXN0LnR4dM3g
    dCCQOgAUAAAAFAAAAANCosi+Y3faPhQwEACkgQAAdGVzdGRpclx0ZXN0LnR4dMDMY3faPmN32j50ZXN0IHRleHQgZG9jdW1lbnQNCqHIdOCQMQAAAAAAAAAAAAMAAAAAY3faPhQwBwDtQQAAdGVzdGRpcsDMY3faPmR32j7m53TgkDYAAAAAAAAAAAADAAAAAJ2r1T4U
    MAwA7UEAAHRlc3RlbXB0eWRpcoDMnavVPsVd2j7EPXsAQAcA
    """)
    static let rar5 = plain("""
    UmFyIRoHAQDz4YLrCwEFBwAGAQGAgIAAicZf2iYCAwvpAgSwCaSDAs1wynyABQEIdGVzdC5iaW4KAxOLV6xb+BitHsr0ZQEnZWBUH1V2Xb+UknHJz2WWWQxw2WWTGMWSE4ZCSSThkJCSSSQk45JJIQhJJCEJJJCSSEISEs21b3t9Mw6AfR0Drj+eup/3Qf732vfdea86
    X+gAQAEAyCCfn49vX08vHv7uzr6uno5+Xk4+Lh4N/d3NrZ19bV1NPS0M/NzMrJyMfGxcTDwb+9vLu5uLe2tbSzsrGvrq2rqqmnpaSjoqGgn52cm5mXlpSTSyUjIR6FAfjoyKiYc6cNmoaEgoB+fHt6eHZ0c3Jxb21raWdlY2FfXVtZV1VTITf1/I/QJT6JTn+ESXRYow
    Z5YXajgppimUF+ZC0XadRjLDOMCoR/+glMZpCl9lUKxWVguLAZFoNy4HdeEGwA8xBIyCeZhWNAumoZbYN5uHg4Bgcg+uYROgpnYYDwNt6Hu9h1fQjfxYQI0YMecKHk0Jg2L44OY6HCIEqeGFFjtjQ/nxUIBsIQ0IhNIxnJAvJQAdd1ZRAwUEAA==
    """)
    static let rarUnicode = plain("""
    UmFyIRoHAQDz4YLrCwEFBwAGAQGAgIAAPP0yECgCAwuNAASNACDmxubrgAAADPCfkYvwn4yOLnR4dAoDAkaJeFby69kBSGVsbG8sIHdvcmxkISPZiwhIAgMcAAQNIAAAAACAAAAd4pK94pOQ4pOh4pOTIOKTgeKTmOKTneKTmi50eHQKAwJGiXhW8uvZARAFBAAM8J+R
    i/CfjI4udHh0kNHOR2ECAxwABACgCAAAAACAAAA18J2SrvCdk47wnZOC8J2St/CdkZzwnZOB8J2SvvCdkrgg8J2Qv/Cdkr7wnZOD8J2TgC50eHQKAwIeXHqeBOzZARAFAgAM8J+Ri/CfjI4udHh0HXdWUQMFBAA=
    """)
    static let rarLocked = plain("""
    UmFyIRoHAQAzkrXlCgEFBgAFAQGAgAA1/zIeHwIDCxIEEiBVblrugAAABWEudHh0CgMCfCGEo4J82gFUaGlzIGlzIGZyb20gYS50eHR6QXGzUAIDPDAEEiAYRaMCgAMABWIudHh0MAEAAw/HRF7hgPi1n9YrQzcIvFfN+jTfBqtdBdSTB3cPHY6AU+o1Zx1w8S1La5wa
    nAoDAnJlmKaCfNoBY7pUstAQpUlftLrTwGmoOxu8uzgn14eTeHMvfJPi0ijEAN7+psA7fmxn1AVQANz4jXzxZh8CAwsSBBIgNT2alIAAAAVjLnR4dAoDAj5I6a6CfNoBVGhpcyBpcyBmcm9tIGMudHh07P3wXVICAzygAASSACDD32MSgAMABWQudHh0MAEAAw/HRF7h
    gPi1n9YrQzcIvFfN883Wsxy0W6d8rDZYjrMOaYNM1EjpFevWrHe3owoDAnvFKfSPfNoB22ly9PZWjqb9GWXplbM2hTQ39Sqg0yeHsvXBAjLYql4dd1ZRAwUEAA==
    """)
    static let rarLocked4 = plain("""
    UmFyIRoHAM+QcwAADQAAAAAAAABd/HQkhC8AIAAAABAAAAADXIatpqVMMUMdMwcAtIEAAGZvby50eHRPA7zZ1hZM30VAGpKSiN8VK46ez3C5QOjJR+bO1r9E4rg1qJzoZTcBB0V0JIQvACAAAAAQAAAAA77ikM2mTDFDHTMHALSBAABiYXIudHh0TwO82dYWTN9wdHpI
    iYgPZlt95Qa5ch6oJVX4yjcBo+308RTzI2TRocQ9ewBABwA=
    """)
}

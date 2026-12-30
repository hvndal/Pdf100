import Foundation

/// Turns a gray photo of paper into clean black and white, even when one side of the page is darker.
enum ScanThreshold {
    /// `pixels` holds one byte per pixel, `stride` bytes per row. The result packs eight pixels to a byte, 1 is white.
    static func blackAndWhite(_ pixels: UnsafePointer<UInt8>, width: Int, height: Int, stride: Int) -> Data {
        guard width > 0, height > 0 else { return Data() }
        let radius = max(8, min(width, height) / 40)
        // Each pixel is compared with the average around it, so shadows don't turn black. The sums slide
        // along with the window, which needs one number per column instead of a copy of the picture.
        var columns = [Int](repeating: 0, count: width)
        for y in 0..<min(height, radius) { for x in 0..<width { columns[x] += Int(pixels[y * stride + x]) } }
        var rows = min(height, radius)
        let rowBytes = (width + 7) / 8
        var out = Data(repeating: 0, count: rowBytes * height)
        // Large solid areas are as dark as their surroundings. Anything this dark is ink wherever it is.
        let ink = darkest(pixels, width: width, height: height, stride: stride)
        out.withUnsafeMutableBytes { raw in
            let bits = raw.bindMemory(to: UInt8.self)
            for y in 0..<height {
                let entering = y + radius, leaving = y - radius - 1
                if entering < height { for x in 0..<width { columns[x] += Int(pixels[entering * stride + x]) }; rows += 1 }
                if leaving >= 0 { for x in 0..<width { columns[x] -= Int(pixels[leaving * stride + x]) }; rows -= 1 }
                var sum = 0
                for x in 0..<min(width, radius) { sum += columns[x] }
                var across = min(width, radius)
                for x in 0..<width {
                    if x + radius < width { sum += columns[x + radius]; across += 1 }
                    if x - radius - 1 >= 0 { sum -= columns[x - radius - 1]; across -= 1 }
                    let value = Int(pixels[y * stride + x])
                    let isInk = value < ink || value * across * rows * 100 < sum * 86
                    if !isInk { bits[y * rowBytes + x / 8] |= 0x80 >> UInt8(x % 8) }
                }
            }
        }
        return out
    }

    /// The level below which a pixel is certainly ink: a quarter of the way from the darkest to the brightest tones.
    private static func darkest(_ pixels: UnsafePointer<UInt8>, width: Int, height: Int, stride: Int) -> Int {
        var histogram = [Int](repeating: 0, count: 256)
        var total = 0
        for y in Swift.stride(from: 0, to: height, by: max(1, height / 400)) {
            for x in Swift.stride(from: 0, to: width, by: max(1, width / 400)) { histogram[Int(pixels[y * stride + x])] += 1; total += 1 }
        }
        func level(_ share: Double) -> Int {
            var seen = 0
            for (value, n) in histogram.enumerated() { seen += n; if Double(seen) >= Double(total) * share { return value } }
            return 255
        }
        let low = level(0.005), high = level(0.8)
        // A blank page has no ink, only noise.
        guard high - low > 60 else { return 0 }
        return low + (high - low) / 4
    }
}

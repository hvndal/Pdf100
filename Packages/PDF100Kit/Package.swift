// swift-tools-version: 6.0
import PackageDescription

var targets: [Target] = [
    // qpdf: PDF structure, encryption, repair, linearization (Apache 2.0)
    .target(
        name: "CQPDF",
        exclude: ["LICENSE.txt", "NOTICE.md", "lib/sph/md_helper.c"],
        publicHeadersPath: "include",
        cSettings: [.headerSearchPath("lib")],
        cxxSettings: [.headerSearchPath("lib")],
        linkerSettings: [.linkedLibrary("z")]
    ),
    // libwebp encoder and decoder (BSD-3-Clause)
    .target(
        name: "CWebP",
        exclude: ["COPYING", "PATENTS"],
        publicHeadersPath: "include",
        cSettings: [.headerSearchPath(".")]
    ),
    // libarchive, read-only subset for RAR comics (BSD-2-Clause)
    .target(
        name: "CArchive",
        exclude: ["COPYING"],
        publicHeadersPath: "include",
        cSettings: [.headerSearchPath("src"), .define("HAVE_CONFIG_H")],
        linkerSettings: [.linkedLibrary("z")]
    ),
    // Swift wrapper around qpdf's C API. Pure Swift and Foundation, also runs on Linux.
    .target(name: "QPDFKit", dependencies: ["CQPDF"]),
    // File formats: ZIP, EPUB, DOCX, PPTX, XLSX, RTF, ODF, Markdown, EML, MSG, DER. Also runs on Linux.
    .target(name: "FormatKit", dependencies: ["CArchive"]),
    // The shared contract: catalog, options, jobs and results. Also runs on Linux.
    .target(name: "ToolModel"),
    .testTarget(name: "ToolModelTests", dependencies: ["ToolModel"]),
    .testTarget(name: "QPDFKitTests", dependencies: ["QPDFKit", "CQPDF"]),
    .testTarget(name: "FormatKitTests", dependencies: ["FormatKit"]),
]

var products: [Product] = [
    .library(name: "ToolModel", targets: ["ToolModel"]),
    .library(name: "QPDFKit", targets: ["QPDFKit"]),
    .library(name: "FormatKit", targets: ["FormatKit"]),
]

#if os(macOS)
// Needs Apple frameworks, so it is left out when testing on Linux.
targets += [
    .target(name: "PDFTools", dependencies: ["ToolModel", "QPDFKit", "FormatKit", "CWebP"]),
    .testTarget(name: "PDFToolsTests", dependencies: ["PDFTools", "ToolModel", "QPDFKit", "FormatKit"]),
]
products.append(.library(name: "PDFTools", targets: ["PDFTools"]))
#endif

let package = Package(
    name: "PDF100Kit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: products,
    targets: targets,
    swiftLanguageModes: [.v5],
    cxxLanguageStandard: .cxx20
)

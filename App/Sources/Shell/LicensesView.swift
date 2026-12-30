import SwiftUI

/// The open source and third-party code inside the app, with the full license texts.
struct LicensesView: View {
    fileprivate struct Entry: Identifiable { let name: String, use: String, copyright: String, text: String; var id: String { name } }
    fileprivate static let all = [
        Entry(name: "qpdf", use: "Reads and rewrites the structure of PDFs", copyright: "Copyright 2005-2021 Jay Berkenbilt, 2022-2026 Jay Berkenbilt and Manfred Holger. Licensed under the Apache License, Version 2.0.",
                text: LicenseTexts.apache + "\n\nqpdf includes SHA-2 code from sphlib 3.0, under this license:\n\n" + LicenseTexts.sphlib),
        Entry(name: "libwebp", use: "Makes WebP pictures", copyright: "Copyright 2010 Google Inc.", text: LicenseTexts.webp),
        Entry(name: "libarchive", use: "Opens comic and ZIP files", copyright: "Copyright 2003-2018 Tim Kientzle and contributors.", text: LicenseTexts.archive),
        Entry(name: "Google Mobile Ads", use: "Shows the ads", copyright: "Copyright Google LLC. The package is offered under the Apache License, Version 2.0. Use of the ads service follows Google's own terms.", text: LicenseTexts.apache),
        Entry(name: "Google User Messaging Platform", use: "Asks for ad consent where the law requires it", copyright: "Copyright Google LLC. The package is offered under the Apache License, Version 2.0.", text: LicenseTexts.apache),
    ]
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("PDF 100 is built with the help of these projects.").font(.bodyText).foregroundStyle(Theme.inkSoft)
                Card {
                    ForEach(Array(Self.all.enumerated()), id: \.element.id) { i, item in
                        if i > 0 { RowDivider() }
                        NavigationLink { LicenseView(library: item) } label: {
                            Row(icon: "doc.text", title: item.name, detail: item.use) { Image(systemName: "chevron.right").font(.small).foregroundStyle(Theme.inkSoft).accessibilityHidden(true) }
                        }
                        .buttonStyle(PressStyle(scale: 0.99))
                    }
                }
            }
            .padding(.horizontal, Theme.gutter).padding(.vertical, 12)
        }
        .screen()
        .navigationTitle("Open source licenses").navigationBarTitleDisplayMode(.inline)
    }
}

private struct LicenseView: View {
    let library: LicensesView.Entry
    /// One view per paragraph, so long texts scroll smoothly.
    private var paragraphs: [String] { library.text.components(separatedBy: "\n\n") }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                Text(library.copyright).font(.caption100).foregroundStyle(Theme.ink)
                ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, p in Text(verbatim: p).font(.small).foregroundStyle(Theme.inkSoft) }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Theme.gutter).padding(.vertical, 12)
        }
        .screen()
        .navigationTitle(library.name).navigationBarTitleDisplayMode(.inline)
    }
}

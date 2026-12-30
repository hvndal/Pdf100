import Foundation

extension PDFForm {
    /// Gets the form ready to become part of the page: every field gets a picture that shows its value.
    /// Pictures that already do stay as their maker drew them. Letters no font can show end up in `setter.missing`.
    public func completePictures(setter: TextSetter) throws {
        // Set by programs that fill in values without drawing them, so pictures in the file may be out of date.
        let isStale = acroForm?["/NeedAppearances"]?.bool == true
        for f in fields {
            switch f.kind {
            case .text, .choice:
                let isReady = f.widgets.allSatisfy { w in
                    guard let p = w.object["/AP"]?["/N"], p.isStream else { return false }
                    return !isStale || shows(f, p)
                }
                if !isReady { try draw(f, setter: setter) }
            case .checkbox, .radio:
                let value = f.object.inherited("/V")?.name
                for w in f.widgets.map(\.object) {
                    if let states = w["/AP"]?["/N"] {
                        if isStale || w["/AS"] == nil, let value, states.isDictionary, !states.isStream { w["/AS"] = document.newName(states.has(value) ? value : "Off") }
                    } else {
                        // Of several buttons without a state of their own, nothing tells which one is on.
                        let state = w["/AS"]?.name ?? (f.widgets.count == 1 ? value : nil) ?? "/Off"
                        try drawBox(w, state: state == "/Off" ? "Yes" : String(state.dropFirst()), round: f.kind != .checkbox && f.flags & (1 << 15) != 0, setter: setter)
                        w["/AS"] = document.newName(state)
                    }
                }
            default: break
            }
        }
        acroForm?["/NeedAppearances"] = nil
    }

    /// True if a picture says exactly what the field holds. Spaces and signs don't count, because long values are broken into lines.
    private func shows(_ f: Field, _ picture: PDFObject) -> Bool {
        // A list shows all its options and marks the chosen ones, which can't be told from its letters.
        if case .choice = f.kind, !f.isCombo { return false }
        guard let c = try? PageContent(document: document, form: picture) else { return false }
        func letters(_ s: String) -> String { CJKRadicals.fold(s).filter { $0.isLetter || $0.isNumber } }
        let drawn = letters(c.glyphs.map { $0.text ?? "" }.joined()), value = letters(f.value)
        return drawn == value && (!value.isEmpty || f.value.allSatisfy(\.isWhitespace))
    }
}

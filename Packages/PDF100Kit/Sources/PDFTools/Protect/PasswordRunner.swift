import Foundation
import PDFKit
import QPDFKit
import ToolModel

/// Tools 92 to 94: add a password, remove one, and set what a file allows.
struct PasswordRunner: ToolRunner {
    static let tools: [ToolID] = ["encrypt", "unlock", "permissions"]
    init() {}
    private struct Made { var url: URL; var notes: [String]; var changed = true }

    func run(_ job: ToolJob) async throws -> ToolResult {
        if job.tool != "unlock" {
            let password = job.options.string("password")
            guard !password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ToolError("Enter a password", "It can't be empty.") }
            guard Self.normal(password).utf8.count <= 127 else { throw ToolError("This password is too long", "Use 100 characters or fewer.") }
        }
        let batch = try await Batch<Made>.run(job) { file, report in
            let made: Made
            switch job.tool {
            case "encrypt": made = try lock(job, file)
            case "unlock": made = try unlock(job, file)
            default: made = try limit(job, file)
            }
            report(1, 1)
            return made
        }
        let changed = batch.done.filter(\.value.changed).count
        let one = changed == 1, files = "\(changed) files"
        let message: String
        switch job.tool {
        case "encrypt": message = one ? "The file now needs your password to open." : "\(files) now need your password to open."
        case "unlock": message = changed == 0 ? "There was no password to remove." : one ? "The password is gone." : "The password is gone from \(files)."
        default: message = one ? "The new limits are saved." : "The new limits are saved in \(files)."
        }
        return ToolResult(files: batch.done.map(\.value.url), message: message, notes: batch.done.flatMap(\.value.notes) + batch.notes,
                          tips: job.tool == "permissions" ? ["Most apps respect these limits, but not every app does. Add a password to keep people out."] : [])
    }

    /// The form the PDF standard asks for, so an accent typed on another keyboard still matches.
    static func normal(_ s: String) -> String { s.precomposedStringWithCompatibilityMapping }

    static func random() -> String {
        let letters = Array("ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789")
        var source = SystemRandomNumberGenerator()
        return String((0..<32).map { _ in letters[Int.random(in: 0..<letters.count, using: &source)] })
    }

    // MARK: Add

    private func lock(_ job: ToolJob, _ file: InputFile) throws -> Made {
        let document = try open(file)
        var notes: [String] = []
        if document.isEncrypted { notes.append("\(file.name) already had a password. The new one replaces it.") }
        if Saved.isSigned(document) { notes.append("\(file.name) has a digital signature. It no longer counts in the locked copy, because the file changed.") }
        // Limits that only the owner may lift must not disappear just because someone adds a password.
        var allowed = PDFPermissions()
        if document.isEncrypted, document.permissions != allowed {
            if Self.isOwner(file.password ?? "", file) {
                notes.append("\(file.name) had limits on printing, copying or editing. You opened it as its owner, so the locked copy has none. Set permissions adds them again.")
            } else {
                allowed = document.permissions
                notes.append("\(file.name) has limits on printing, copying or editing. They stay in the locked copy.")
            }
        }
        let typed = job.options.string("password")
        // Readers differ in how they treat unusual letters, so the result is opened with what was typed before it is handed over.
        for password in [Self.normal(typed), typed] {
            var options = QPDFWriteOptions()
            options.encryption = .aes256(user: password, owner: Self.random(), permissions: allowed)
            let data = try document.write(options)
            guard let check = PDFDocument(data: data), check.isLocked, check.unlock(withPassword: typed) else { continue }
            let url = job.output("\(file.name) locked", "pdf")
            try data.write(to: url, options: .atomic)
            return Made(url: url, notes: notes)
        }
        throw ToolError("This password can't be used", "Use plain letters, numbers and signs.")
    }

    // MARK: Remove

    private func unlock(_ job: ToolJob, _ file: InputFile) throws -> Made {
        let typed = job.options.string("password")
        let free = try? QPDFDocument(url: file.url)
        if let free, !free.isEncrypted {
            let url = job.output(file.name, "pdf")
            try FileManager.default.copyItem(at: file.url, to: url)
            return Made(url: url, notes: ["\(file.name) has no password, so the copy is the same as the original."], changed: false)
        }
        let candidates = [typed, Self.normal(typed), file.password ?? ""].filter { !$0.isEmpty }
        if let free {
            // It opens freely but limits printing or copying. Only its owner may lift that.
            guard candidates.contains(where: { Self.isOwner($0, file) }) else {
                throw ToolError(typed.isEmpty ? "Enter the owner password" : "That password isn't right", "This PDF opens without a password, but it limits what you can do. Only the owner password removes the limits.")
            }
            return try saveUnlocked(free, job, file)
        }
        guard !candidates.isEmpty else { throw ToolError("Enter the password", "It's the one you use to open this PDF.") }
        var failure: QPDFError?
        for password in candidates {
            do { return try saveUnlocked(QPDFDocument(url: file.url, password: password), job, file) } catch let e as QPDFError { failure = e }
        }
        if failure?.code == .wrongPassword {
            throw ToolError("That password isn't right", "Check capital letters and try again.")
        }
        if failure?.code == .unsupported { throw ToolError("This lock can't be opened here", "The file is locked with a certificate instead of a password.") }
        throw ToolError.damaged
    }

    private func saveUnlocked(_ document: QPDFDocument, _ job: ToolJob, _ file: InputFile) throws -> Made {
        let signed = Saved.isSigned(document)
        let url = job.output("\(file.name) unlocked", "pdf")
        try document.write(to: url)
        return Made(url: url, notes: signed ? ["\(file.name) has a digital signature. It no longer counts in the unlocked copy, because the file changed."] : [])
    }

    static func isOwner(_ password: String, _ file: InputFile) -> Bool {
        guard let d = PDFDocument(url: file.url) else { return false }
        _ = d.unlock(withPassword: password)
        return !d.isLocked && d.permissionsStatus == .owner
    }

    // MARK: Limit

    private func limit(_ job: ToolJob, _ file: InputFile) throws -> Made {
        let owner = Self.normal(job.options.string("password")), o = job.options
        let document: QPDFDocument
        var reader = ""
        if let free = try? QPDFDocument(url: file.url) {
            if free.isEncrypted, ![owner, job.options.string("password"), file.password ?? ""].contains(where: { !$0.isEmpty && Self.isOwner($0, file) }) {
                throw ToolError("This PDF already has limits", "Enter the owner password it has now to change them.")
            }
            document = free
        } else {
            document = try open(file)
            reader = file.password ?? ""
            if Self.isOwner(reader, file) {
                // Files where one password does both jobs report the owner too. Those can keep it for opening only if the two differ from now on.
                guard document.permissions == PDFPermissions() else { throw ToolError("This PDF needs a password to open", "Remove that password first. Then set the limits.", fix: "unlock") }
            } else if document.permissions != PDFPermissions() {
                throw ToolError("This PDF already has limits", "Open it with its owner password to change them.")
            }
        }
        guard reader != owner else { throw ToolError("Choose a different password", "The owner password can't be the one that opens the file.") }
        let modify = o.bool("modify")
        let wanted = PDFPermissions(print: o.bool("print"), copy: o.bool("copy"), modify: modify, annotate: o.bool("annotate"), fillForms: o.bool("fillForms"), assemble: modify)
        var notes: [String] = []
        if Saved.isSigned(document) { notes.append("\(file.name) has a digital signature. It no longer counts in the new copy, because the file changed.") }
        if !reader.isEmpty { notes.append("\(file.name) still needs its password to open.") }
        var options = QPDFWriteOptions()
        options.encryption = .aes256(user: reader, owner: owner, permissions: wanted)
        let data = try document.write(options)
        let check = try QPDFDocument(data: data, password: reader.isEmpty ? nil : reader)
        guard check.isEncrypted else { throw ToolError("The limits couldn't be saved", "Try another password.") }
        let url = job.output("\(file.name) limited", "pdf")
        try data.write(to: url, options: .atomic)
        return Made(url: url, notes: Array(notes))
    }

    private func open(_ file: InputFile) throws -> QPDFDocument { try PDFSource.structure(file) }
}

import CryptoKit
import FormatKit
import Foundation
import QPDFKit
import ToolModel

/// Tool 97: signs with a certificate file, or checks the signatures a file has.
struct CertificateRunner: ToolRunner {
    static let tools: [ToolID] = ["certificate"]

    func run(_ job: ToolJob) async throws -> ToolResult {
        let file = try job.firstFile()
        if job.options.string("mode") == "verify" { return try verify(file, job) }
        guard let url = job.options.file("certificate") else { throw ToolError("No certificate is chosen", "Pick your .p12 or .pfx file first.") }
        guard let data = try? Data(contentsOf: url) else { throw ToolError.unreadable(url.lastPathComponent) }
        job.report(ToolProgress(0.1, "Opening the certificate"))
        let identity = try SigningIdentity.open(data, password: job.options.string("password"))
        let reason = job.options.string("reason").trimmingCharacters(in: .whitespacesAndNewlines)
        return try sign(file, with: identity, reason: reason, job)
    }

    // MARK: Signing

    func sign(_ file: InputFile, with identity: SigningIdentity, reason: String, _ job: ToolJob) throws -> ToolResult {
        guard let original = try? Data(contentsOf: file.url) else { throw ToolError.unreadable(file.url.lastPathComponent) }
        var notes: [String] = []
        let now = Date(), who = identity.certificate
        if let end = who.notAfter, end < now { notes.append("This certificate ran out on \(Self.day(end)), so other apps will show a warning.") }
        if let start = who.notBefore, start > now { notes.append("This certificate only becomes valid on \(Self.day(start)), so other apps will show a warning until then.") }
        job.report(ToolProgress(0.3, "Signing"))
        // Certificates of the issuers take most of the room.
        let room = 4096 + who.raw.count * 2 + identity.chain.reduce(0) { $0 + $1.count }
        var slot: SignatureSlot
        do {
            slot = try SignatureSlot(original: original, document: PDFSource.structure(file), name: who.name, reason: reason, date: now, room: room)
        } catch SignatureSlot.Problem.cantAppend {
            let doc = try PDFSource.structure(file)
            guard StoredSignature.all(in: doc, file: original).isEmpty else {
                throw ToolError("This file can't take another signature", "Its structure is damaged. Repairing it would break the signatures it already has.")
            }
            // Nothing signed yet, so the file can be put in order first.
            let clean = try doc.write()
            do { slot = try SignatureSlot(original: clean, document: QPDFDocument(data: clean), name: who.name, reason: reason, date: now, room: room) } catch let p as SignatureSlot.Problem { throw Self.message(p) }
            notes.append("The file had small errors, which were repaired before signing.")
        } catch let p as SignatureSlot.Problem { throw Self.message(p) }
        try Task.checkCancellation()
        try slot.insert(identity.seal(Data(SHA256.hash(data: slot.signedBytes))))

        job.report(ToolProgress(0.8, "Checking the signature"))
        let signed = slot.file
        let checks = SignatureCheck.all(in: try QPDFDocument(data: signed), data: signed, password: nil)
        guard let mine = checks.last, mine.verdict == .valid else { throw ToolError("The signature couldn't be made", "This certificate didn't produce a signature that checks out. Try another one.") }
        if mine.trust == .selfSigned { notes.append("You made this certificate yourself, or your organization did. Other people's apps will say they don't know the signer until they choose to trust it.") }
        let out = try job.save(signed, "\(file.name) signed")
        var rows = [ReportRow("Signed by", who.name)]
        if let issuer = who.issuerName, !who.isSelfIssued { rows.append(ReportRow("Certificate from", issuer)) }
        if let end = who.notAfter { rows.append(ReportRow("Certificate valid until", Self.day(end))) }
        rows.append(ReportRow("Time", Self.moment(now) + ", by this device's clock"))
        if !reason.isEmpty { rows.append(ReportRow("Reason", reason)) }
        if checks.count > 1 { rows.append(ReportRow("Signatures in this file", String(checks.count))) }
        return ToolResult(files: [out], message: "Signed as \(who.name). Any change to this copy will now show.", notes: notes, report: [ReportSection("Your signature", rows)])
    }
    private static func message(_ p: SignatureSlot.Problem) -> ToolError {
        switch p {
        case .encrypted: return ToolError("This PDF has a password", "Remove the password first, then sign the unlocked copy.", fix: "unlock")
        case .notAllowed: return ToolError("This file can't be signed again", "Its first signer didn't allow any changes, not even more signatures.")
        case .cantAppend: return ToolError.damaged
        case .tooLarge: return ToolError("This certificate is too large", "Export it again without the extra certificates.")
        }
    }

    // MARK: Checking

    func verify(_ file: InputFile, _ job: ToolJob) throws -> ToolResult {
        guard let data = try? Data(contentsOf: file.url) else { throw ToolError.unreadable(file.url.lastPathComponent) }
        let doc = try PDFSource.structure(file)
        job.report(ToolProgress(0.3, "Checking signatures"))
        let checks = SignatureCheck.all(in: doc, data: data, password: file.password)
        guard !checks.isEmpty else {
            let empty = PDFForm(doc).fields.filter { $0.kind == .signature }.count
            return ToolResult(files: [], message: "This file has no digital signature.", notes: empty > 0 ? ["It has \(EditSupport.count(empty, "place", "places")) for a signature that nobody has signed yet."] : ["A drawn or scanned signature is only a picture, so there's nothing in it to check."])
        }
        var sections: [ReportSection] = [], notes: [String] = []
        for (n, c) in checks.enumerated() {
            let title = c.isTimeStamp ? "Time stamp" : checks.count == 1 ? "Signature" : "Signature \(n + 1)"
            sections.append(ReportSection(title, Self.rows(c)))
        }
        job.report(ToolProgress(1, "Checking signatures"))
        if checks.contains(where: { $0.verdict != .valid }) == false, checks.contains(where: { $0.trust != .trusted }) {
            notes.append("The document is unchanged, but this device can't confirm who the signer is. If it matters, ask them.")
        }
        if checks.contains(where: { $0.trust != nil }) { notes.append("Everything was checked on this device, so we can't tell whether a certificate was withdrawn since.") }
        return ToolResult(files: [], message: Self.summary(checks), notes: notes, report: sections)
    }
    private static func summary(_ checks: [SignatureCheck]) -> String {
        let broken = checks.filter { if case .broken = $0.verdict { return true }; return false }.count
        let unknown = checks.filter { if case .unknown = $0.verdict { return true }; return false }.count
        let extended = checks.filter { if case .extended = $0.verdict { return true }; return false }.count
        if checks.count == 1 {
            if broken > 0 { return "The signature isn't valid. Don't rely on this copy." }
            if unknown > 0 { return "The signature couldn't be checked." }
            return extended > 0 ? "The signature is valid, but something was added afterwards." : "The signature is valid, and the document hasn't changed since."
        }
        if broken > 0 { return "\(broken) of \(checks.count) signatures \(broken == 1 ? "isn't" : "aren't") valid. Don't rely on this copy." }
        if unknown > 0 { return "\(unknown) of \(checks.count) signatures couldn't be checked." }
        return extended > 0 ? "All \(checks.count) signatures are valid, but something was added afterwards." : "All \(checks.count) signatures are valid, and the document hasn't changed since."
    }
    private static func rows(_ c: SignatureCheck) -> [ReportRow] {
        var rows: [ReportRow] = []
        switch c.verdict {
        case .valid: rows.append(ReportRow("Result", "Valid. The document hasn't changed since it was signed."))
        case let .extended(why): rows.append(ReportRow("Result", "Valid for what was signed. \(why)"))
        case let .broken(why): rows.append(ReportRow("Result", "Not valid. \(why)"))
        case let .unknown(why): rows.append(ReportRow("Result", "Can't be checked. \(why)"))
        }
        let signer = c.signature?.signer
        rows.append(ReportRow(c.isTimeStamp ? "Confirmed by" : "Signed by", signer?.name ?? c.stored.name ?? "Unknown"))
        if let o = signer?.organization, o != signer?.name { rows.append(ReportRow("Organization", o)) }
        if let e = signer?.email, e != signer?.name { rows.append(ReportRow("Email", e)) }
        if let t = c.time { rows.append(ReportRow("Time", moment(t.date) + (t.isStamped ? ", confirmed by a time service" : ", by the signer's clock"))) }
        if let signer {
            if let issuer = signer.issuerName, !signer.isSelfIssued { rows.append(ReportRow("Certificate from", issuer)) }
            switch c.trust {
            case .trusted?: rows.append(ReportRow("Identity", "Confirmed by an issuer this device trusts"))
            case .selfSigned?: rows.append(ReportRow("Identity", "Self-signed. Nobody else confirms who this is."))
            case .expired?: rows.append(ReportRow("Identity", "The certificate wasn't valid at that time"))
            case .unknown?: rows.append(ReportRow("Identity", "The issuer isn't known to this device"))
            case nil: break
            }
            if let a = signer.notBefore, let b = signer.notAfter { rows.append(ReportRow("Certificate valid", "\(day(a)) to \(day(b))")) }
        }
        if let r = c.stored.reason, !r.isEmpty { rows.append(ReportRow("Reason", r)) }
        if let l = c.stored.location, !l.isEmpty { rows.append(ReportRow("Place", l)) }
        return rows
    }

    private static func day(_ d: Date) -> String { DateFormatter.localizedString(from: d, dateStyle: .medium, timeStyle: .none) }
    private static func moment(_ d: Date) -> String { DateFormatter.localizedString(from: d, dateStyle: .medium, timeStyle: .short) }
}

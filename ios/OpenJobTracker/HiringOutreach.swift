import Foundation
import MessageUI
import SwiftUI
import UniformTypeIdentifiers

struct HiringManagerContact: Identifiable {
    let address: String
    let name: String?
    let evidence: String

    var id: String { address.lowercased() }

    private static let email = try! NSRegularExpression(
        pattern:#"[A-Z0-9_%+\-]+(?:\.[A-Z0-9_%+\-]+)*@(?:[A-Z0-9](?:[A-Z0-9\-]{0,61}[A-Z0-9])?\.)+[A-Z]{2,63}"#,
        options:.caseInsensitive)
    private static let role = try! NSRegularExpression(pattern:#"\bhiring manager\b"#,options:.caseInsensitive)
    private static let clauseEnd = try! NSRegularExpression(pattern:#"(?<=[.!?;])[ \t]+"#)
    private static let emailAnchor = try! NSRegularExpression(
        pattern:#"<a\b[^>]*\s+href\s*=\s*["'](mailto:[^"']+)["'][^>]*>(.*?)</a\s*>"#,
        options:[.caseInsensitive,.dotMatchesLineSeparators])
    private static let qualifiers = try! NSRegularExpression(
        pattern:#"^\s*(?:['’]s\s*)?(?:e-?mail(?: address)?\b|contact(?: e-?mail)?\b|at\b|[:–—,()<\-])"#,
        options:.caseInsensitive)
    private static let excluded = try! NSRegularExpression(
        pattern:#"\b(?:accommodations?|accessibility|privacy|do not|don['’]t|never|no e-?mails?|no unsolicited)\b"#,
        options:.caseInsensitive)

    static func listed(in text: String) -> [Self] {
        let range = NSRange(text.startIndex...,in:text)
        let lines = clauseEnd.stringByReplacingMatches(in:text,range:range,withTemplate:"\n")
            .components(separatedBy:.newlines).map(\.trimmed)
        var seen: Set<String> = []
        return lines.indices.compactMap { index in
            let line = lines[index]
            guard let roleMatch = role.firstMatch(in:line,range:NSRange(line.startIndex...,in:line)),
                  let roleRange = Range(roleMatch.range,in:line) else { return nil }
            let tail = String(line[roleRange.upperBound...])
            let labelTail = tail.lowercased().trimmingCharacters(in:CharacterSet(charactersIn:" :–—-"))
            let labels = ["","email","email address","contact","contact email","'s email","’s email"]
            let evidence: String
            if labels.contains(labelTail) && line[..<roleRange.lowerBound].trimmingCharacters(in:.whitespaces).isEmpty {
                // A posting may put a named contact and address on separate lines.
                let following = lines.dropFirst(index + 1).prefix(2)
                var parts = [line]
                for item in following {
                    guard !item.isEmpty else { break }
                    parts.append(item)
                    if hasMatch(email,in:item) { break }
                }
                evidence = parts.joined(separator:" ")
            } else {
                evidence = line
            }
            let candidates = email.matches(in:evidence,range:NSRange(evidence.startIndex...,in:evidence))
            guard candidates.count == 1, let match = candidates.first, let addressRange = Range(match.range,in:evidence) else { return nil }
            let address = String(evidence[addressRange])
            var context = evidence
            context.removeSubrange(addressRange)
            guard address.utf8.count <= 254, !hasMatch(excluded,in:context),
                  let manager = role.firstMatch(in:evidence,range:NSRange(evidence.startIndex...,in:evidence)),
                  let managerRange = Range(manager.range,in:evidence) else { return nil }
            var name: String?
            if managerRange.upperBound <= addressRange.lowerBound {
                let between = String(evidence[managerRange.upperBound..<addressRange.lowerBound])
                guard between.count <= 100,
                      between.trimmed.isEmpty || labels.contains(labelTail) || hasMatch(qualifiers,in:between) else { return nil }
                let candidate = between.trimmingCharacters(in:CharacterSet(charactersIn:" \t:,–—-()<"))
                if candidate.range(of:#"^[\p{Lu}][\p{L}\p{M}.'’\-]+(?:\s+[\p{Lu}][\p{L}\p{M}.'’\-]+){1,3}$"#,
                                   options:.regularExpression) != nil {
                    name = candidate
                }
            } else {
                let between = String(evidence[addressRange.upperBound..<managerRange.lowerBound])
                guard between.range(of:#"^\s*[>),–—-]?\s*[\[(]\s*$"#,options:.regularExpression) != nil else { return nil }
            }
            guard seen.insert(address.lowercased()).inserted else { return nil }
            return Self(address:address,name:name,evidence:String(evidence.prefix(400)))
        }
    }

    static func preserveMailLinks(in html: String) -> String {
        guard html.localizedCaseInsensitiveContains("mailto:") else { return html }
        var text = html
        let matches = emailAnchor.matches(in:html,range:NSRange(html.startIndex...,in:html))
        for match in matches.reversed() {
            guard let linkRange = Range(match.range(at:1),in:html), let labelRange = Range(match.range(at:2),in:html),
                  let original = Range(match.range,in:text),
                  let components = URLComponents(string:String(html[linkRange])),
                  components.scheme?.lowercased() == "mailto" else { continue }
            let address = components.path
            let range = NSRange(address.startIndex...,in:address)
            guard email.firstMatch(in:address,range:range)?.range == range else { continue }
            let label = String(html[labelRange])
            if !label.localizedCaseInsensitiveContains(address) {
                text.replaceSubrange(original,with:"\(label) <span>\(address)</span>")
            }
        }
        return text
    }

    private static func hasMatch(_ pattern: NSRegularExpression, in text: String) -> Bool {
        pattern.firstMatch(in:text,range:NSRange(text.startIndex...,in:text)) != nil
    }
}

struct HiringEmailDraft {
    let recipient: String
    var subject: String
    var body: String

    init(contact: HiringManagerContact, job: Job, resume: PhoneResume, profile: PhoneProfile) {
        recipient = contact.address
        let title = Self.singleLine(job.title)
        let company = Self.singleLine(job.company)
        let knownCompany = !company.isEmpty && company != "Employer not listed"
        subject = knownCompany ? "Interest in \(title) at \(company)" : "Interest in \(title)"
        let greeting = contact.name.map { "Hello \($0)," } ?? "Hello,"
        let opening = "I’m reaching out about the \(title) role\(knownCompany ? " at \(company)" : "")."
        let excerpts = PhoneInterview.safeEvidence(resume.text)
        let example = PhoneInterview.requirements(job.jobDescription ?? "").lazy
            .compactMap { PhoneInterview.match($0,against:excerpts) }.first
        let fit = example.map { "One relevant example from my resume is “\($0)”" + (".!?".contains($0.last ?? " ") ? "" : ".") }
        let signature = Self.singleLine(profile.contact["name"] ?? "")
        body = [greeting,opening,fit,
                "I’ve attached my resume. I’d welcome the chance to discuss how my experience could contribute to your team. Thank you for your time.",
                signature.isEmpty ? "Best regards," : "Best regards,\n\(signature)"]
            .compactMap { $0 }.joined(separator:"\n\n")
    }

    var mailto: URL? {
        var url = URLComponents()
        url.scheme = "mailto"
        url.path = recipient
        url.queryItems = [URLQueryItem(name:"subject",value:mailSubject),URLQueryItem(name:"body",value:body)]
        return url.url
    }

    func emailFile(resume: PhoneResume) -> Data {
        let line = "\r\n"
        let boundary = "JobTracker-\(UUID().uuidString)"
        let safeCharacters = CharacterSet(charactersIn:"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789 ._-")
        let filename = String(resume.filename.suffix(140).unicodeScalars.map { safeCharacters.contains($0) ? Character($0) : "_" })
        let mime = resume.mime == "application/pdf" ? "application/pdf" : "text/plain"
        var words: [String] = []
        var bytes = Data()
        for scalar in mailSubject.unicodeScalars {
            let next = Data(String(scalar).utf8)
            if bytes.count + next.count > 42 {
                words.append("=?UTF-8?B?\(bytes.base64EncodedString())?=")
                bytes.removeAll(keepingCapacity:true)
            }
            bytes.append(next)
        }
        if !bytes.isEmpty { words.append("=?UTF-8?B?\(bytes.base64EncodedString())?=") }
        let encode: (Data) -> String = { $0.base64EncodedString(options:[.lineLength76Characters,.endLineWithCarriageReturn,.endLineWithLineFeed]) }
        let message = [
            "To: \(recipient)", "Subject: \(words.joined(separator:line + " "))", "MIME-Version: 1.0",
            "Content-Type: multipart/mixed; boundary=\"\(boundary)\"", "",
            "--\(boundary)", "Content-Type: text/plain; charset=UTF-8", "Content-Transfer-Encoding: base64",
            "", encode(Data(body.utf8)),
            "--\(boundary)", "Content-Type: \(mime)", "Content-Transfer-Encoding: base64",
            "Content-Disposition: attachment; filename=\"\(filename)\"", "", encode(resume.bytes),
            "--\(boundary)--", ""
        ]
        return Data(message.joined(separator:line).utf8)
    }

    var mailSubject: String { Self.singleLine(subject) }

    private static func singleLine(_ text: String) -> String {
        let visible = text.components(separatedBy:.controlCharacters).joined(separator:" ")
        return String(visible.split(whereSeparator:\.isWhitespace).joined(separator:" ").prefix(180))
    }
}

struct HiringOutreachView: View {
    @ObservedObject var model: TrackerModel
    let contact: HiringManagerContact
    let job: Job
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var draft: HiringEmailDraft?
    @State private var importing = false
    @State private var showMail = false
    @State private var export: Export?
    @State private var exporting = false
    @State private var error: String?
    @State private var aiSelection: AIReplySelection?

    private struct Export {
        let document: Document
        let type: UTType
        let name: String
    }

    private struct Document: FileDocument {
        static var readableContentTypes: [UTType] { [.emailMessage,.pdf,.plainText,UTType(filenameExtension:"md") ?? .plainText] }
        let bytes: Data
        init(_ bytes: Data) { self.bytes = bytes }
        init(configuration: ReadConfiguration) throws {
            guard let bytes = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
            self.bytes = bytes
        }
        func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents:bytes) }
    }

    init(model: TrackerModel, contact: HiringManagerContact, job: Job) {
        self.model = model
        self.contact = contact
        self.job = job
        _draft = State(initialValue:model.phone.resume.map {
            HiringEmailDraft(contact:contact,job:job,resume:$0,profile:model.phone.profile)
        })
    }

    var body: some View {
        NavigationStack {
            List {
                NeuHeading("Recipient from the posting")
                NeuCard(spacing:8) {
                    LabeledContent("To",value:contact.address).accessibilityIdentifier("hiringEmailRecipient")
                    NeuNote(contact.evidence)
                }
                if let draft = Binding($draft), let resume = model.phone.resume {
                    let incomplete = draft.wrappedValue.subject.trimmed.isEmpty || draft.wrappedValue.body.trimmed.isEmpty
                    NeuHeading("Draft")
                    NeuCard(spacing:12) {
                        TextField("Subject",text:draft.subject).accessibilityIdentifier("hiringEmailSubject")
                        AIReplyText(text:draft.body.wrappedValue,identifier:"hiringEmailBody",
                                    onEdit:{ draft.body.wrappedValue = $0 }) { aiSelection = $0 }
                            .frame(height:185)
                            .neuWell()
                    }
                    NeuHeading("Attachment")
                    Label(resume.filename,systemImage:"paperclip")
                        .accessibilityIdentifier("hiringEmailAttachment")
                        .frame(maxWidth:.infinity, alignment:.leading)
                        .neuRow()
                    NeuCard(spacing:12) {
                        if MFMailComposeViewController.canSendMail() {
                            Button("Open Mail Draft",systemImage:"envelope") { showMail = true }
                                .buttonStyle(NeuButtonStyle(kind:.primary))
                        } else {
                            Button("Open Email App",systemImage:"envelope") {
                                guard let url = draft.wrappedValue.mailto else { return }
                                openURL(url) { success in
                                    if !success { error = "Couldn’t open an email app. Save the email draft to Files instead." }
                                }
                            }
                            .buttonStyle(NeuButtonStyle(kind:.primary))
                            Button("Save Resume to Files",systemImage:"square.and.arrow.down") {
                                let suffix = (resume.filename as NSString).pathExtension
                                export = Export(document:Document(resume.bytes),
                                                type:UTType(filenameExtension:suffix) ?? .plainText,
                                                name:(resume.filename as NSString).deletingPathExtension)
                                exporting = true
                            }
                            .buttonStyle(NeuButtonStyle())
                            NeuNote("Opening another email app fills the recipient and message. Save the resume and attach it in that app.")
                        }
                        Button("Save Email Draft With Resume",systemImage:"doc.badge.arrow.up") {
                            export = Export(document:Document(draft.wrappedValue.emailFile(resume:resume)),
                                            type:UTType(filenameExtension:"eml") ?? .emailMessage,name:"Hiring Manager Draft")
                            exporting = true
                        }
                        .buttonStyle(NeuButtonStyle())
                    }
                    .disabled(incomplete)
                } else {
                    NeuHeading("Attachment")
                    Button("Upload Resume",systemImage:"doc.badge.plus") { importing = true }
                        .buttonStyle(NeuButtonStyle(kind:.primary))
                        .disabled(model.busy)
                        .neuRow()
                }
                if let error { NeuError(error).neuRow() }
            }
            .neuScreen()
            .navigationTitle("Email Hiring Manager")
            .navigationBarTitleDisplayMode(.inline)
            .aiReplySheet(selection:$aiSelection)
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Close") { dismiss() } } }
            .fileImporter(isPresented:$importing,allowedContentTypes:PhoneResume.allowedTypes) { result in
                switch result {
                case .success(let url):
                    Task {
                        await model.importResume(url)
                        if let resume = model.phone.resume {
                            draft = HiringEmailDraft(contact:contact,job:job,resume:resume,profile:model.phone.profile)
                        } else { error = "Couldn’t import the resume. Choose a text PDF, TXT, or Markdown file." }
                    }
                case .failure: error = "Couldn’t open the resume file."
                }
            }
            .fileExporter(isPresented:$exporting,document:export?.document,contentType:export?.type ?? .emailMessage,
                          defaultFilename:export?.name) { result in
                export = nil
                if case .failure = result { error = "Couldn’t save the file." }
            }
            .sheet(isPresented:$showMail) {
                if let draft, let resume = model.phone.resume, MFMailComposeViewController.canSendMail() {
                    HiringMailComposer(draft:draft,resume:resume) { result in
                        showMail = false
                        if result == .failed { error = "Mail couldn’t send the message. You can reopen the draft." }
                    }.ignoresSafeArea()
                }
            }
        }
    }
}

private struct HiringMailComposer: UIViewControllerRepresentable {
    let draft: HiringEmailDraft
    let resume: PhoneResume
    let finished: (MFMailComposeResult) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finished:finished) }

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let composer = MFMailComposeViewController()
        composer.mailComposeDelegate = context.coordinator
        composer.setToRecipients([draft.recipient])
        composer.setSubject(draft.mailSubject)
        composer.setMessageBody(draft.body,isHTML:false)
        composer.addAttachmentData(resume.bytes,mimeType:resume.mime,fileName:resume.filename)
        return composer
    }

    func updateUIViewController(_ controller: MFMailComposeViewController, context: Context) {}

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        let finished: (MFMailComposeResult) -> Void
        init(finished: @escaping (MFMailComposeResult) -> Void) { self.finished = finished }

        func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?) {
            finished(result)
        }
    }
}

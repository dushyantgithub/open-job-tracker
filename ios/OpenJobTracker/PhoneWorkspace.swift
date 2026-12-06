import Foundation
import PDFKit
import UniformTypeIdentifiers

struct PhoneProfile: Codable {
    var roles = ""
    var locations = ""
    var searchOptions: SearchOptions?
    var givenName = ""
    var familyName = ""
    var email = ""
    var phone = ""
    var city = ""
    var linkedin = ""
    var portfolio = ""
    var applicationFacts: String?
    var batchLimit = 10
    var totalLimit = 100

    var targetRoles: [String] { choices(roles) }
    var targetLocations: [String] { choices(locations) }
    var contact: [String: String] {
        ["first_name": givenName.trimmed, "last_name": familyName.trimmed,
         "name": [givenName.trimmed, familyName.trimmed].filter { !$0.isEmpty }.joined(separator: " "),
         "email": email.trimmed, "phone": phone.trimmed, "location": city.trimmed,
         "linkedin": linkedin.trimmed, "website": portfolio.trimmed]
    }

    private func choices(_ value: String) -> [String] {
        Array(value.split { $0 == "," || $0.isNewline }.map { String($0).trimmed }.filter { !$0.isEmpty }.prefix(12))
    }
}

struct PhoneResume: Codable {
    static let allowedTypes: [UTType] = [.pdf,.plainText,UTType(filenameExtension:"md") ?? .plainText]
    let filename: String
    let bytes: Data
    let text: String
    let mime: String

    static func read(url: URL) throws -> PhoneResume {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        return try parse(filename: url.lastPathComponent, bytes: readBounded(url))
    }

    private static func readBounded(_ url: URL) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try handle.read(upToCount: 1_048_577) ?? Data()
    }

    static func parse(filename: String, bytes: Data) throws -> PhoneResume {
        guard !bytes.isEmpty, bytes.count <= 1_048_576 else {
            throw TrackerError.message("Choose a resume smaller than 1 MiB.")
        }
        let suffix = (filename as NSString).pathExtension.lowercased()
        let content: String
        if suffix == "pdf" {
            guard let pdf = PDFDocument(data: bytes), !pdf.isLocked, (1...20).contains(pdf.pageCount) else {
                throw TrackerError.message("Choose an unlocked PDF with up to 20 pages.")
            }
            content = (0..<pdf.pageCount).compactMap { pdf.page(at:$0)?.string }.joined(separator:"\n")
        } else {
            guard ["txt","md"].contains(suffix), let decoded = String(data:bytes,encoding:.utf8), !decoded.contains("\0") else {
                throw TrackerError.message("Choose a text PDF, UTF-8 TXT, or Markdown resume.")
            }
            content = decoded
        }
        let text = content.trimmed
        guard text.count >= 80, text.count <= 100_000 else {
            throw TrackerError.message("There isn’t enough readable text, or the resume is too long. Try a text PDF or TXT.")
        }
        let cleaned = filename.components(separatedBy:.controlCharacters).joined()
        return PhoneResume(filename:String(cleaned.prefix(180)),bytes:bytes,text:text,mime:suffix == "pdf" ? "application/pdf" : "text/plain")
    }

    var headerEmail: String? {
        let header = text.components(separatedBy:.newlines).prefix(8).joined(separator:" ")
        let pattern = try! NSRegularExpression(pattern:#"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#)
        let matches = Set(pattern.matches(in:header,range:NSRange(header.startIndex...,in:header)).compactMap {
            Range($0.range,in:header).map { String(header[$0]) }
        })
        return matches.count == 1 ? matches.first : nil
    }

    var suggestedRoles: [String] {
        let matches: [(String,[String])] = [
            ("Backend Engineer",["backend","django","fastapi","postgresql","spring boot","node.js"]),
            ("Frontend Engineer",["frontend","react","angular","typescript","vue"]),
            ("Mobile Engineer",["swift","flutter","ios development","android development","kotlin"]),
            ("Embedded Software Engineer",["embedded","firmware","rtos","microcontroller"]),
            ("Platform Engineer",["kubernetes","platform engineering","terraform","devops"]),
            ("Machine Learning Engineer",["pytorch","tensorflow","machine learning"]),
            ("Data Engineer",["data pipeline","airflow","spark","dbt"]),
            ("Engineering Manager",["engineering manager","managed a team"]),
            ("Full Stack Engineer",["full stack","full-stack"]),
            ("QA Automation Engineer",["selenium","test automation","quality assurance"]),
        ]
        return matches.filter { _, words in words.contains { text.localizedCaseInsensitiveContains($0) } }.map(\.0)
    }
}

struct PhoneWorkspace: Codable {
    var profile = PhoneProfile()
    var resume: PhoneResume?
    var boards = EmployerBoard.defaults
    var disabledSources: Set<String>?
    var sourceCatalogVersion: Int? = 2
    var discoveryPage: Int?
    var portalSearchCursors: [String:String]?
    var jobs: [Job] = []
    var interviews: [String: InterviewPlan] = [:]
    var lastMessage = ""

    var enabledBoards: [EmployerBoard] { boards.filter { !(disabledSources ?? []).contains($0.id) } }

    var found: [Job] { jobs.filter { $0.status == "discovered" && $0.postingIsOpen } }
    var queued: [Job] { jobs.filter { ["preparing","ready_for_review"].contains($0.status) } }
    var submitted: [Job] { jobs.filter { parseDate($0.appliedAt ?? "") != nil && !($0.confirmation ?? "").trimmed.isEmpty } }
    private var discarded: [Job] { jobs.filter { $0.status == "skipped" && $0.queuedAt != nil } }
    var balance: Int { max(0, min(profile.batchLimit, profile.totalLimit - submitted.count - queued.count)) }

    func state(ready: Set<String> = []) -> TrackerState {
        let pending = queued.map { saved in
            var job = saved
            job.status = ready.contains(job.id) ? "ready_for_review" : "preparing"
            return job
        }
        return TrackerState(version:1,found:found,pending:pending,submitted:submitted,
            remaining:balance,active:nil,run:.init(status:"idle",message:lastMessage),
            profile:.init(resumeName:resume?.filename,roles:profile.targetRoles,locations:profile.targetLocations,sources:enabledBoards.map(\.company)),
            discarded:discarded)
    }

    mutating func updateCatalog() {
        guard sourceCatalogVersion == nil else { return }
        let old = Set(boards.map(\.id))
        boards.append(contentsOf:EmployerBoard.defaults.filter {
            [.ashby,.smartRecruiters].contains($0.portal) && !old.contains($0.id)
        })
        sourceCatalogVersion = 2
    }

    mutating func queue(_ ids: [String]) throws {
        guard resume != nil, !profile.targetRoles.isEmpty else {
            throw TrackerError.message("Add a resume and target roles in Settings first.")
        }
        let requested = Set(ids)
        guard !requested.isEmpty, requested.count == ids.count else { throw TrackerError.message("Select distinct jobs.") }
        if requested.isSubset(of:Set(queued.map(\.id))) { return }
        guard requested.count <= balance else { throw TrackerError.message("Your current limit is \(balance) additional drafts.") }
        let candidates = (found + discarded).filter { requested.contains($0.id) && $0.postingIsOpen }
        guard candidates.count == requested.count, candidates.allSatisfy({ $0.appliedAt == nil && $0.confirmation == nil }) else {
            throw TrackerError.message("One or more jobs already moved or changed.")
        }
        var postingKeys = Set((submitted + queued).compactMap(\.jobUrl).map(canonicalPosting))
        for url in candidates.compactMap(\.jobUrl) {
            guard postingKeys.insert(canonicalPosting(url)).inserted else {
                throw TrackerError.message("This posting already has a draft or recorded submission.")
            }
        }
        let now = Date()
        for index in jobs.indices where requested.contains(jobs[index].id) {
            jobs[index].status = "preparing"
            jobs[index].queuedAt = now
            jobs[index].reason = nil
            jobs[index].review = nil
        }
    }

    mutating func record(_ id: String, receipt: String, at: Date?, attested: Bool) throws {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { throw TrackerError.message("The draft could not be found.") }
        if submitted.contains(where: { $0.id == id }) { return }
        let job = jobs[index]
        guard job.status == "preparing", let queuedAt = job.queuedAt, let at,
              at >= queuedAt.addingTimeInterval(-1), at <= Date().addingTimeInterval(60),
              attested, !receipt.trimmed.isEmpty, receipt.count <= 4000 else {
            throw TrackerError.message("Enter the employer’s confirmation and the actual submission time after the draft was queued.")
        }
        if let link = job.jobUrl, submitted.contains(where: { $0.jobUrl.map(canonicalPosting) == canonicalPosting(link) }) {
            throw TrackerError.message("This posting already has a recorded submission.")
        }
        jobs[index].status = "applied"
        jobs[index].appliedAt = at.ISO8601Format(Date.ISO8601FormatStyle(includingFractionalSeconds:true))
        jobs[index].confirmation = receipt.trimmed
    }

    mutating func discard(_ id: String) throws {
        guard let index = jobs.firstIndex(where: { $0.id == id && $0.status == "preparing" }) else {
            throw TrackerError.message("This draft is no longer pending.")
        }
        jobs[index].status = "skipped"
        jobs[index].reason = "Draft discarded."
    }

    mutating func merge(_ results: [Job], searched: Set<String>) {
        let retained = jobs.filter { $0.status != "discovered" || ($0.postingIsOpen && !searched.contains($0.sourceID ?? "")) }
        var ids = Set(retained.map(\.id))
        var urls = Set(retained.compactMap(\.jobUrl).map(canonicalPosting))
        let new = results.filter { job in
            guard let url = job.jobUrl, !ids.contains(job.id), !urls.contains(canonicalPosting(url)) else { return false }
            ids.insert(job.id)
            urls.insert(canonicalPosting(url))
            return true
        }
        jobs = new + retained
    }
}

struct PhoneStorage {
    static func location() throws -> URL {
        let support = try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        var directory = support.appending(path:"PrivateWorkspace")
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,
            attributes:[.protectionKey:FileProtectionType.complete])
        var settings = URLResourceValues()
        settings.isExcludedFromBackup = true
        try directory.setResourceValues(settings)
        return directory.appending(path:"workspace.json")
    }

    static func load() throws -> PhoneWorkspace {
        let file = try location()
        guard FileManager.default.fileExists(atPath:file.path) else { return PhoneWorkspace() }
        var workspace = try JSONDecoder().decode(PhoneWorkspace.self,from:Data(contentsOf:file))
        workspace.updateCatalog()
        return workspace
    }

    static func save(_ workspace: PhoneWorkspace) throws {
        try JSONEncoder().encode(workspace).write(to:location(),options:[.atomic,.completeFileProtection])
    }
}

func canonicalPosting(_ url: URL) -> String {
    guard var parts = URLComponents(url:url,resolvingAgainstBaseURL:false) else { return url.absoluteString }
    parts.host = parts.host?.lowercased()
    if parts.host == "boards.greenhouse.io" { parts.host = "job-boards.greenhouse.io" }
    if parts.host == "jobs.smartrecruiters.com" {
        let path = parts.path.split(separator:"/")
        if path.count == 2, let key = path[1].split(separator:"-").first, key.allSatisfy(\.isNumber) {
            parts.path = "/\(path[0])/\(key)"
        }
    }
    parts.fragment = nil
    let parameters = (parts.queryItems ?? []).filter { item in
        let name = item.name.lowercased()
        return !name.hasPrefix("utm_") && !["source","ref","referrer","gh_src"].contains(name)
    }.sorted { $0.name == $1.name ? ($0.value ?? "") < ($1.value ?? "") : $0.name < $1.name }
    parts.queryItems = parameters.isEmpty ? nil : parameters
    while parts.path.count > 1 && parts.path.hasSuffix("/") { parts.path.removeLast() }
    return parts.string ?? url.absoluteString
}

extension String {
    var trimmed: String { trimmingCharacters(in:.whitespacesAndNewlines) }
}

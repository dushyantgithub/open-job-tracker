import Foundation

struct EmployerBoard: Codable, Identifiable, Hashable {
    enum Portal: String, Codable {
        case greenhouse = "Greenhouse"
        case lever = "Lever"
        case ashby = "Ashby"
        case smartRecruiters = "SmartRecruiters"
    }

    let company: String
    let portal: Portal
    let slug: String
    let europe: Bool

    var id: String { "\(portal.rawValue):\(europe ? "eu:" : "")\(slug.lowercased())" }

    static let defaults = [
        EmployerBoard(company:"Anthropic",portal:.greenhouse,slug:"anthropic",europe:false),
        EmployerBoard(company:"Cloudflare",portal:.greenhouse,slug:"cloudflare",europe:false),
        EmployerBoard(company:"Figma",portal:.greenhouse,slug:"figma",europe:false),
        EmployerBoard(company:"Palantir",portal:.lever,slug:"palantir",europe:false),
        EmployerBoard(company:"OpenAI",portal:.ashby,slug:"openai",europe:false),
        EmployerBoard(company:"Bosch Group",portal:.smartRecruiters,slug:"BoschGroup",europe:false),
    ]

    init(company: String, portal: Portal, slug: String, europe: Bool) {
        self.company = company
        self.portal = portal
        self.slug = slug
        self.europe = europe
    }

    init(company: String, address: String) throws {
        guard let url = URL(string:address.trimmed), url.scheme == "https",
              url.user == nil, url.password == nil, url.port == nil,
              let host = url.host?.lowercased(), let slug = url.pathComponents.dropFirst().first,
              Self.validSlug(slug) else {
            throw TrackerError.message("Paste a public Greenhouse, Lever, Ashby, or SmartRecruiters board URL.")
        }
        switch host {
        case "boards.greenhouse.io","job-boards.greenhouse.io","job-boards.eu.greenhouse.io":
            portal = .greenhouse
            europe = host == "job-boards.eu.greenhouse.io"
        case "jobs.lever.co","jobs.eu.lever.co":
            portal = .lever
            europe = host == "jobs.eu.lever.co"
        case "jobs.ashbyhq.com":
            portal = .ashby
            europe = false
        case "careers.smartrecruiters.com","jobs.smartrecruiters.com":
            portal = .smartRecruiters
            europe = false
        default:
            throw TrackerError.message("Use a board URL from Greenhouse, Lever, Ashby, or SmartRecruiters.")
        }
        self.slug = slug
        self.company = company.trimmed.isEmpty ? slug : String(company.trimmed.prefix(100))
    }

    private static let invalidSlugCharacters = CharacterSet(charactersIn:"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-").inverted

    static func validSlug(_ slug: String) -> Bool {
        (1...100).contains(slug.count) && slug.rangeOfCharacter(from:invalidSlugCharacters) == nil
    }

    var feed: URL {
        switch portal {
        case .greenhouse:
            URL(string:"https://\(europe ? "boards-api.eu.greenhouse.io" : "boards-api.greenhouse.io")/v1/boards/\(slug)/jobs?content=true")!
        case .lever:
            URL(string:"https://\(europe ? "api.eu.lever.co" : "api.lever.co")/v0/postings/\(slug)?mode=json")!
        case .ashby:
            URL(string:"https://api.ashbyhq.com/posting-api/job-board/\(slug)")!
        case .smartRecruiters:
            URL(string:"https://api.smartrecruiters.com/v1/companies/\(slug)/postings?limit=100&destination=PUBLIC")!
        }
    }

    func posting(_ url: URL) -> URL? {
        guard url.scheme == "https", url.user == nil, url.password == nil, url.port == nil,
              let host = url.host?.lowercased() else { return nil }
        let parts = url.pathComponents.dropFirst().filter { $0 != "/" }
        guard parts.first?.caseInsensitiveCompare(slug) == .orderedSame else { return nil }
        switch portal {
        case .greenhouse:
            let hosts = europe ? ["job-boards.eu.greenhouse.io"] : ["boards.greenhouse.io","job-boards.greenhouse.io"]
            guard hosts.contains(host), parts.count == 3, parts[1] == "jobs", parts.last?.allSatisfy(\.isNumber) == true else { return nil }
        case .lever:
            guard host == (europe ? "jobs.eu.lever.co" : "jobs.lever.co"), parts.count == 2 || (parts.count == 3 && parts.last == "apply") else { return nil }
        case .ashby:
            guard host == "jobs.ashbyhq.com", parts.count == 2 || (parts.count == 3 && parts.last == "application") else { return nil }
        case .smartRecruiters:
            guard host == "jobs.smartrecruiters.com", parts.count == 2 else { return nil }
        }
        return URL(string:canonicalPosting(url))
    }
}

struct PublicBoardDirectory: Decodable {
    private struct Provider: Decodable {
        struct Board: Decodable {
            let slug: String
            let openings: Int

            init(from decoder: Decoder) throws {
                var values = try decoder.unkeyedContainer()
                slug = try values.decode(String.self)
                openings = try values.decode(Int.self)
            }
        }

        let live: [Board]
    }

    private let providers: [String:Provider]
    private static let url = URL(string:"https://raw.githubusercontent.com/veresk06/open-ats-feed/main/actor/data/companies.json")!

    static func load() async throws -> Self {
        var request = URLRequest(url:url,timeoutInterval:10)
        request.setValue("OpenJobTracker/1.2",forHTTPHeaderField:"User-Agent")
        let (data,response) = try await URLSession.shared.data(for:request)
        guard let response = response as? HTTPURLResponse, response.statusCode == 200,
              response.url == url, data.count <= 2_000_000 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(Self.self,from:data)
    }

    func boards(page: Int, excluding: Set<String>) -> [EmployerBoard] {
        let providers: [(EmployerBoard.Portal,Int)] = [(.greenhouse,12),(.ashby,12),(.lever,6)]
        return providers.flatMap { portal,limit -> [EmployerBoard] in
            let rows = self.providers[portal.rawValue.lowercased()]?.live ?? []
            var seen = excluding
            let available = rows.compactMap { row -> EmployerBoard? in
                guard row.openings > 0, EmployerBoard.validSlug(row.slug) else { return nil }
                let company = row.slug.replacingOccurrences(of:"-",with:" ").replacingOccurrences(of:"_",with:" ")
                let board = EmployerBoard(company:company,portal:portal,slug:row.slug,europe:false)
                return seen.insert(board.id).inserted ? board : nil
            }
            let pageCount = (available.count + limit - 1) / limit
            guard pageCount > 0 else { return [] }
            let start = (max(0,page) % pageCount) * limit
            return Array(available.dropFirst(start).prefix(limit))
        }
    }
}

struct BoardSearch {
    struct Results {
        let jobs: [Job]
        let searched: Set<String>
        let unavailable: [String]
    }

    private struct Greenhouse: Decodable {
        let jobs: [Posting]
        struct Posting: Decodable {
            struct Location: Decodable { let name: String }
            let id: Int
            let title: String
            let absolute_url: URL
            let content: String?
            let location: Location?
            let company_name: String?
        }
    }

    private struct Lever: Decodable {
        let id: String
        let text: String
        let hostedUrl: URL
        let applyUrl: URL?
        let descriptionPlain: String?
        let descriptionBodyPlain: String?
        let description: String?
        let descriptionBody: String?
        let lists: [Detail]?
        let categories: Category?
        let workplaceType: String?
        let country: String?
        struct Detail: Decodable { let text: String; let content: String }
        struct Category: Decodable { let location: String?; let allLocations: [String]? }
    }

    private struct Ashby: Decodable {
        let jobs: [Posting]
        struct Posting: Decodable {
            let id: String?
            let title: String
            let jobUrl: URL
            let applyUrl: URL?
            let descriptionPlain: String?
            let descriptionHtml: String?
            let location: String?
            let secondaryLocations: [SecondaryLocation]?
            let workplaceType: String?
            let isRemote: Bool?
            let isListed: Bool?
            let address: Address?
            struct SecondaryLocation: Decodable { let location: String? }
            struct Address: Decodable {
                let postalAddress: Postal?
                struct Postal: Decodable { let addressCountry: String? }
            }
        }
    }

    private struct SmartRecruiters: Decodable {
        let content: [Posting]
        let totalFound: Int?
        struct Posting: Decodable {
            let id: String
            let name: String
            let location: Place?
            struct Place: Decodable {
                let city: String?
                let region: String?
                let country: String?
                let remote: Bool?
                let hybrid: Bool?
                let fullLocation: String?
            }
        }
    }

    private struct SmartDetail: Decodable {
        let name: String
        let jobAd: Ad?
        struct Ad: Decodable {
            let sections: [String: Section]?
            struct Section: Decodable { let text: String? }
        }
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 18
        config.urlCache = nil
        config.httpShouldSetCookies = false
        return URLSession(configuration:config)
    }()

    static func search(profile: PhoneProfile, resume: PhoneResume, boards: [EmployerBoard]) async -> Results {
        let roles = profile.targetRoles.map { (name:$0, words:roleWords($0)) }
        let matchRole: @Sendable (String) -> (name:String,score:Int)? = { title in
            let titleWords = Set(roleWords(title))
            return roles.compactMap { role -> (name:String,score:Int)? in
                let exact = title.localizedCaseInsensitiveContains(role.name)
                let overlap = titleWords.intersection(role.words).count
                guard exact || overlap >= min(max(2,role.words.count - 1),role.words.count), overlap > 0 else { return nil }
                return (role.name,overlap * 5 + (exact ? 15 : 0))
            }.max(by:{ $0.score < $1.score })
        }
        let locations = profile.targetLocations
        let terms = resume.suggestedRoles.flatMap(roleWords)
        let matchingTitle: @Sendable (String) -> Bool = { matchRole($0) != nil }
        let feeds = await withTaskGroup(of: [(EmployerBoard,[Job]?)].self) { group in
            let lever = boards.filter { $0.portal == .lever }
            let remaining = boards.filter { $0.portal != .lever }
            if !lever.isEmpty { group.addTask { await fetchBoards(lever,matchingTitle:matchingTitle,paceRequests:true) } }
            for worker in 0..<min(4,remaining.count) {
                let slice = stride(from:worker,to:remaining.count,by:4).map { remaining[$0] }
                group.addTask { await fetchBoards(slice,matchingTitle:matchingTitle) }
            }
            var feeds: [(EmployerBoard,[Job]?)] = []
            for await batch in group { feeds.append(contentsOf:batch) }
            return feeds
        }
        var found: [(job:Job,score:Int)] = []
        var searched: Set<String> = []
        var failures: [String] = []
        for (board,jobs) in feeds {
            guard let jobs else { failures.append(board.company); continue }
            searched.insert(board.id)
            for var job in jobs {
                let area = (job.place + " " + (job.workMode ?? ""))
                if !locations.isEmpty && !locations.contains(where: { area.localizedCaseInsensitiveContains($0) }) { continue }
                guard let match = matchRole(job.title) else { continue }
                if var options = profile.searchOptions {
                    // The public SmartRecruiters list does not include the description.
                    if job.discoverySource == EmployerBoard.Portal.smartRecruiters.rawValue { options.sponsorship = nil }
                    if !options.includes(job) { continue }
                }
                let relevant = Array(Set(terms).intersection(roleWords(job.jobDescription ?? "")).sorted().prefix(5))
                job.fitSummary = relevant.isEmpty ? "Matches your target role: \(match.name)." :
                    "Matches your target role: \(match.name). Related resume terms: \(relevant.joined(separator:", "))."
                found.append((job,match.score + relevant.count))
            }
        }
        let ranked = found.sorted { $0.score == $1.score ? $0.job.id < $1.job.id : $0.score > $1.score }
        let candidates = ranked.map(\.job)
        let shortlist = candidates.filter { $0.discoverySource == EmployerBoard.Portal.smartRecruiters.rawValue }.prefix(12)
        let enriched = await withTaskGroup(of: Job.self) { details in
            var jobs = shortlist.makeIterator()
            for _ in 0..<4 {
                guard let job = jobs.next() else { break }
                details.addTask { await enrichSmartRecruiters(job) }
            }
            var completed: [String:Job] = [:]
            for await result in details {
                completed[result.id] = result
                if let job = jobs.next() { details.addTask { await enrichSmartRecruiters(job) } }
            }
            return completed
        }
        let final = candidates.lazy.map { enriched[$0.id] ?? $0 }
            .filter { profile.searchOptions?.includes($0) ?? true }
            .prefix(120)
            .map { job in
                var saved = job
                let policy = VisaSupport.detect(job)
                saved.visaSupport = policy.status.rawValue
                saved.visaEvidence = policy.evidence
                return saved
            }
        return Results(jobs:Array(final),searched:searched,unavailable:failures.sorted())
    }

    static func enrichSmartRecruiters(_ job: Job) async -> Job {
        guard job.discoverySource == EmployerBoard.Portal.smartRecruiters.rawValue,
              (job.jobDescription ?? "").trimmed.isEmpty,
              let url = job.jobUrl, url.host == "jobs.smartrecruiters.com",
              url.pathComponents.count == 3,
              let company = url.pathComponents.dropFirst().first,
              company.range(of:"^[A-Za-z0-9_-]{1,100}$",options:.regularExpression) != nil,
              let id = url.lastPathComponent.split(separator:"-").first, id.allSatisfy(\.isNumber),
              let address = URL(string:"https://api.smartrecruiters.com/v1/companies/\(company)/postings/\(id)") else { return job }
        var request = URLRequest(url:address)
        request.timeoutInterval = 8
        do {
            let (data,response) = try await session.data(for:request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  http.url?.host == address.host, data.count < 2_000_000 else { return job }
            let detail = try JSONDecoder().decode(SmartDetail.self,from:data)
            let sections = detail.jobAd?.sections ?? [:]
            let text = ["jobDescription","qualifications","additionalInformation"].compactMap { sections[$0]?.text }
                .map(plainPosting).joined(separator:"\n\n").trimmed
            guard !text.isEmpty else { return job }
            var result = job
            result.jobDescription = String(text.prefix(24000))
            result.visaSupport = nil
            result.visaEvidence = nil
            let policy = VisaSupport.detect(result)
            result.visaSupport = policy.status.rawValue
            result.visaEvidence = policy.evidence
            return result
        } catch { return job }
    }

    private static func fetchBoards(_ boards: [EmployerBoard], matchingTitle: (String) -> Bool,
                                    paceRequests: Bool = false) async -> [(EmployerBoard,[Job]?)] {
        var results: [(EmployerBoard,[Job]?)] = []
        for (index,board) in boards.enumerated() {
            if paceRequests && index > 0 {
                do { try await Task.sleep(for:.seconds(1)) }
                catch { break }
            }
            results.append((board,try? await fetch(board,matchingTitle:matchingTitle)))
        }
        return results
    }

    private static func fetch(_ board: EmployerBoard, matchingTitle: (String) -> Bool) async throws -> [Job] {
        var request = URLRequest(url:board.feed)
        request.setValue("application/json",forHTTPHeaderField:"Accept")
        request.setValue("OpenJobTracker/1.2",forHTTPHeaderField:"User-Agent")
        let (data,response) = try await session.data(for:request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, data.count <= 32_000_000,
              http.url?.host == board.feed.host else { throw URLError(.badServerResponse) }
        var jobs = try decode(data,board:board,matchingTitle:matchingTitle)
        if board.portal == .smartRecruiters {
            let page = try JSONDecoder().decode(SmartRecruiters.self,from:data)
            // Limit discovery to three public result pages per request.
            for offset in [100,200] where offset < (page.totalFound ?? 0) {
                var next = URLComponents(url:board.feed,resolvingAgainstBaseURL:false)!
                next.queryItems?.append(URLQueryItem(name:"offset",value:String(offset)))
                let (extra,metadata) = try await session.data(from:next.url!)
                guard let result = metadata as? HTTPURLResponse, result.statusCode == 200,
                      result.url?.host == board.feed.host, extra.count <= 32_000_000 else { break }
                jobs.append(contentsOf:try decode(extra,board:board,matchingTitle:matchingTitle))
            }
        }
        return jobs
    }

    static func decode(_ data: Data, board: EmployerBoard, matchingTitle: (String) -> Bool = { _ in true }) throws -> [Job] {
        let decoder = JSONDecoder()
        let source = board.portal.rawValue
        switch board.portal {
        case .greenhouse:
            return try decoder.decode(Greenhouse.self,from:data).jobs.compactMap { post in
                guard matchingTitle(post.title), let url = board.posting(post.absolute_url) else { return nil }
                return Job(id:"\(board.id):\(post.id)",title:post.title,company:post.company_name ?? board.company,jobUrl:url,
                           jobDescription:plainPosting(post.content ?? ""),location:post.location?.name,
                           discoverySource:source,applicationURL:url,sourceID:board.id)
            }
        case .lever:
            return try decoder.decode([Lever].self,from:data).compactMap { post in
                guard matchingTitle(post.text), let url = board.posting(post.hostedUrl) else { return nil }
                let apply = post.applyUrl.flatMap(board.posting)
                guard apply == nil || apply?.deletingLastPathComponent().path == url.path else { return nil }
                let sections = (post.lists ?? []).map { "\($0.text)\n\(plainPosting($0.content))" }
                let summary = postingText(plain:post.descriptionBodyPlain ?? post.descriptionPlain,
                                          html:post.descriptionBody ?? post.description)
                let description = ([summary] + sections).joined(separator:"\n\n")
                let location = post.categories?.allLocations?.joined(separator:", ")
                return Job(id:"\(board.id):\(post.id)",title:post.text,company:board.company,jobUrl:url,
                           jobDescription:String(description.prefix(24000)),location:location?.isEmpty == false ? location : post.categories?.location,
                           country:post.country,workMode:post.workplaceType,discoverySource:source,applicationURL:apply,sourceID:board.id)
            }
        case .ashby:
            return try decoder.decode(Ashby.self,from:data).jobs.compactMap { post in
                guard matchingTitle(post.title), post.isListed != false, let url = board.posting(post.jobUrl) else { return nil }
                let application = post.applyUrl.flatMap(board.posting).flatMap { $0.deletingLastPathComponent().path == url.path ? $0 : nil }
                let place = ([post.location].compactMap { $0 } + (post.secondaryLocations ?? []).compactMap(\.location)).joined(separator:", ")
                return Job(id:"\(board.id):\(post.id ?? url.lastPathComponent)",title:post.title,company:board.company,jobUrl:url,
                           jobDescription:String(postingText(plain:post.descriptionPlain,html:post.descriptionHtml).prefix(24000)),location:place,
                           country:post.address?.postalAddress?.addressCountry,workMode:post.workplaceType ?? (post.isRemote == true ? "Remote" : nil),
                           discoverySource:source,applicationURL:application ?? url,sourceID:board.id)
            }
        case .smartRecruiters:
            return try decoder.decode(SmartRecruiters.self,from:data).content.compactMap { post in
                guard matchingTitle(post.name), let raw = URL(string:"https://jobs.smartrecruiters.com/\(board.slug)/\(post.id)"),
                      let url = board.posting(raw) else { return nil }
                let place = post.location
                let location = place?.fullLocation ?? [place?.city,place?.region,place?.country].compactMap { $0 }.joined(separator:", ")
                let mode = place?.hybrid == true ? "Hybrid" : (place?.remote == true ? "Remote" : nil)
                return Job(id:"\(board.id):\(post.id)",title:post.name,company:board.company,jobUrl:url,
                           location:location,country:place?.country,workMode:mode,discoverySource:source,applicationURL:url,sourceID:board.id)
            }
        }
    }

    static func roleWords(_ text: String) -> [String] {
        let ignored: Set<String> = ["the","for","with","and","from","senior","staff","junior","lead","principal","associate"]
        return text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count >= 2 && !ignored.contains($0) }
    }
}

private func postingText(plain: String?, html: String?) -> String {
    if let html, html.localizedCaseInsensitiveContains("mailto:") { return plainPosting(html) }
    return plain ?? plainPosting(html ?? "")
}

func plainPosting(_ source: String) -> String {
    var text = source
    for (encoded, decoded) in [("&amp;","&"),("&lt;","<"),("&gt;",">"),("&nbsp;"," "),("&quot;","\""),("&#39;","'"),("&rsquo;","’")] {
        text = text.replacingOccurrences(of:encoded,with:decoded)
    }
    text = text.replacingOccurrences(of:"(?is)<(script|style)[^>]*>.*?</\\1>",with:"",options:.regularExpression)
    text = HiringManagerContact.preserveMailLinks(in:text)
    text = text.replacingOccurrences(of:"(?i)<(?:br ?/?|/p|/li|/div|/h[1-6])>",with:"\n",options:.regularExpression)
    text = text.replacingOccurrences(of:#"(?is)<!--.*?-->|<![^>]*>|</?[a-z][a-z0-9:-]*(?=[\s/>])[^>]*>"#,
                                     with:"",options:.regularExpression)
    text = text.replacingOccurrences(of:"\n{3,}",with:"\n\n",options:.regularExpression)
    return String(text.trimmed.prefix(24000))
}

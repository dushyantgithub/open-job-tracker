import Foundation

struct EmployerBoard: Codable, Identifiable, Hashable {
    enum Portal: String, Codable {
        case greenhouse = "Greenhouse"
        case lever = "Lever"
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
              slug.range(of:"^[A-Za-z0-9_-]{1,100}$",options:.regularExpression) != nil else {
            throw TrackerError.message("Paste a public Greenhouse or Lever board URL.")
        }
        switch host {
        case "boards.greenhouse.io","job-boards.greenhouse.io","job-boards.eu.greenhouse.io":
            portal = .greenhouse
            europe = host == "job-boards.eu.greenhouse.io"
        case "jobs.lever.co","jobs.eu.lever.co":
            portal = .lever
            europe = host == "jobs.eu.lever.co"
        default:
            throw TrackerError.message("Use a board URL from Greenhouse or Lever.")
        }
        self.slug = slug
        self.company = company.trimmed.isEmpty ? slug : String(company.trimmed.prefix(100))
    }

    var feed: URL {
        switch portal {
        case .greenhouse:
            URL(string:"https://\(europe ? "boards-api.eu.greenhouse.io" : "boards-api.greenhouse.io")/v1/boards/\(slug)/jobs?content=true")!
        case .lever:
            URL(string:"https://\(europe ? "api.eu.lever.co" : "api.lever.co")/v0/postings/\(slug)?mode=json")!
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
        }
        return URL(string:canonicalPosting(url))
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
        }
    }

    private struct Lever: Decodable {
        let id: String
        let text: String
        let hostedUrl: URL
        let applyUrl: URL?
        let descriptionPlain: String?
        let descriptionBodyPlain: String?
        let lists: [Detail]?
        let categories: Category?
        let workplaceType: String?
        let country: String?
        struct Detail: Decodable { let text: String; let content: String }
        struct Category: Decodable { let location: String?; let allLocations: [String]? }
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
        let locations = profile.targetLocations
        let terms = resume.suggestedRoles.flatMap(roleWords)
        return await withTaskGroup(of: (EmployerBoard,[Job]?).self) { group in
            for board in boards {
                group.addTask {
                    do { return (board,try await fetch(board)) }
                    catch { return (board,nil) }
                }
            }
            var found: [(job:Job,score:Int)] = []
            var searched: Set<String> = []
            var failures: [String] = []
            for await (board,jobs) in group {
                guard let jobs else { failures.append(board.company); continue }
                searched.insert(board.id)
                for var job in jobs {
                    let titleWords = Set(roleWords(job.title))
                    let area = (job.place + " " + (job.workMode ?? ""))
                    if !locations.isEmpty && !locations.contains(where: { area.localizedCaseInsensitiveContains($0) }) { continue }
                    guard let match = roles.compactMap({ role -> (name:String,score:Int)? in
                        let exact = job.title.localizedCaseInsensitiveContains(role.name)
                        let overlap = titleWords.intersection(role.words).count
                        guard exact || overlap >= min(max(2,role.words.count - 1),role.words.count), overlap > 0 else { return nil }
                        return (role.name,overlap * 5 + (exact ? 15 : 0))
                    }).max(by:{ $0.score < $1.score }) else { continue }
                    let relevant = Array(Set(terms).intersection(roleWords(job.jobDescription ?? "")).sorted().prefix(5))
                    job.fitSummary = relevant.isEmpty ? "Matches your target role: \(match.name)." :
                        "Matches your target role: \(match.name). Related resume terms: \(relevant.joined(separator:", "))."
                    found.append((job,match.score + relevant.count))
                }
            }
            let ranked = found.sorted { $0.score == $1.score ? $0.job.id < $1.job.id : $0.score > $1.score }
            return Results(jobs:Array(ranked.prefix(120).map(\.job)),searched:searched,unavailable:failures.sorted())
        }
    }

    private static func fetch(_ board: EmployerBoard) async throws -> [Job] {
        var request = URLRequest(url:board.feed)
        request.setValue("application/json",forHTTPHeaderField:"Accept")
        let (data,response) = try await session.data(for:request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, data.count <= 32_000_000,
              http.url?.host == board.feed.host else { throw URLError(.badServerResponse) }
        return try decode(data, board:board)
    }

    static func decode(_ data: Data, board: EmployerBoard) throws -> [Job] {
        let decoder = JSONDecoder()
        let source = board.portal.rawValue
        switch board.portal {
        case .greenhouse:
            return try decoder.decode(Greenhouse.self,from:data).jobs.compactMap { post in
                guard let url = board.posting(post.absolute_url) else { return nil }
                return Job(id:"\(board.id):\(post.id)",title:post.title,company:board.company,jobUrl:url,
                           jobDescription:plainPosting(post.content ?? ""),location:post.location?.name,
                           discoverySource:source,applicationURL:url,sourceID:board.id)
            }
        case .lever:
            return try decoder.decode([Lever].self,from:data).compactMap { post in
                guard let url = board.posting(post.hostedUrl) else { return nil }
                let apply = post.applyUrl.flatMap(board.posting)
                guard apply == nil || apply?.deletingLastPathComponent().path == url.path else { return nil }
                let sections = (post.lists ?? []).map { "\($0.text)\n\(plainPosting($0.content))" }
                let description = ([post.descriptionBodyPlain ?? post.descriptionPlain ?? ""] + sections).joined(separator:"\n\n")
                let location = post.categories?.allLocations?.joined(separator:", ")
                return Job(id:"\(board.id):\(post.id)",title:post.text,company:board.company,jobUrl:url,
                           jobDescription:String(description.prefix(24000)),location:location?.isEmpty == false ? location : post.categories?.location,
                           country:post.country,workMode:post.workplaceType,discoverySource:source,applicationURL:apply,sourceID:board.id)
            }
        }
    }

    static func roleWords(_ text: String) -> [String] {
        let ignored: Set<String> = ["the","for","with","and","from","senior","staff","junior","lead","principal","associate"]
        return text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count >= 2 && !ignored.contains($0) }
    }
}

private func plainPosting(_ source: String) -> String {
    var text = source
    for (encoded, decoded) in [("&amp;","&"),("&lt;","<"),("&gt;",">"),("&nbsp;"," "),("&quot;","\""),("&#39;","'"),("&rsquo;","’")] {
        text = text.replacingOccurrences(of:encoded,with:decoded)
    }
    text = text.replacingOccurrences(of:"(?is)<(script|style)[^>]*>.*?</\\1>",with:"",options:.regularExpression)
    text = text.replacingOccurrences(of:"(?i)<(?:br ?/?|/p|/li|/div|/h[1-6])>",with:"\n",options:.regularExpression)
    text = text.replacingOccurrences(of:"<[^>]+>",with:"",options:.regularExpression)
    text = text.replacingOccurrences(of:"\n{3,}",with:"\n\n",options:.regularExpression)
    return String(text.trimmed.prefix(24000))
}

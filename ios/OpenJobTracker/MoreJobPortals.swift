import Foundation

extension PortalSearch.Source {
    var indexScope: String? {
        switch self {
        case .yCombinator: "(site:ycombinator.com/companies inurl:jobs OR site:workatastartup.com/jobs)"
        case .wellfound: "site:wellfound.com/jobs"
        case .welcomeToTheJungle: "(site:welcometothejungle.com inurl:companies inurl:jobs OR site:app.welcometothejungle.com/jobs)"
        case .zipRecruiter: "site:ziprecruiter.com inurl:job"
        case .linkedin: "site:linkedin.com/jobs/view"
        case .indeed: "site:indeed.com inurl:viewjob"
        default: nil
        }
    }

    func indexedPosting(_ input: URL) -> URL? {
        guard PortalSearch.safePosting(input), let host = input.host?.lowercased() else { return nil }
        let path = Array(input.pathComponents.dropFirst())
        let first = path.first ?? ""
        let last = path.last ?? ""
        let query = URLComponents(url:input,resolvingAgainstBaseURL:false)?.queryItems ?? []
        let numbered = last.split(separator:"-").last.map { !$0.isEmpty && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) } == true
        switch self {
        case .yCombinator:
            let yc = ["ycombinator.com","www.ycombinator.com"].contains(host)
            let startup = ["workatastartup.com","www.workatastartup.com"].contains(host)
            guard (yc && path.count == 4 && first == "companies" && path[2] == "jobs" && last.contains("-"))
                    || (startup && path.count == 2 && first == "jobs" && numbered) else { return nil }
        case .wellfound:
            guard ["wellfound.com","www.wellfound.com"].contains(host), path.count == 2, first == "jobs",
                  last.split(separator:"-").first?.allSatisfy(\.isNumber) == true else { return nil }
        case .welcomeToTheJungle:
            let mainSite = ["welcometothejungle.com","www.welcometothejungle.com"].contains(host)
            let companyJob = path.count == 5 && path[1] == "companies" && path[3] == "jobs"
            let appJob = host == "app.welcometothejungle.com" && path.count == 2 && first == "jobs"
                && last.range(of:#"^[A-Za-z0-9_]{4,24}-[A-Za-z0-9_-]{1,12}$"#,options:.regularExpression) != nil
            guard (mainSite && companyJob) || appJob else { return nil }
        case .zipRecruiter:
            guard ["ziprecruiter.com","www.ziprecruiter.com"].contains(host),
                  path.count >= 4, first == "c", path[2].lowercased() == "job",
                  query.contains(where: { $0.name == "jid" && !($0.value ?? "").isEmpty }) else { return nil }
        case .linkedin:
            guard host == "linkedin.com" || host.hasSuffix(".linkedin.com"), path.count == 3,
                  first == "jobs", path[1] == "view", numbered, let id = last.split(separator:"-").last else { return nil }
            return URL(string:"https://www.linkedin.com/jobs/view/\(id)")
        case .indeed:
            guard host == "indeed.com" || host.hasSuffix(".indeed.com"), path == ["viewjob"],
                  let id = query.first(where: { $0.name == "jk" })?.value,
                  id.range(of:#"^[A-Fa-f0-9]{16}$"#,options:.regularExpression) != nil else { return nil }
            return URL(string:"https://\(host)/viewjob?jk=\(id.lowercased())")
        default:
            return nil
        }
        return URL(string:canonicalPosting(input))
    }
}

extension PortalSearch {
    private struct WebIndex: Decodable {
        struct Hit: Decodable {
            let title: String
            let link: URL
            let snippet: String?
        }

        let organic_results: [Hit]?
        let error: String?
    }

    static func decodeIndex(_ data: Data, source: Source) throws -> ListingPage {
        let response = try JSONDecoder().decode(WebIndex.self,from:data)
        guard response.error == nil else { throw URLError(.badServerResponse) }
        let jobs = (response.organic_results ?? []).compactMap { hit -> Job? in
            guard let url = source.indexedPosting(hit.link) else { return nil }
            var title = hit.title.components(separatedBy:" | ").first?.trimmed ?? ""
            var employer = "Employer not listed"
            var location: String?
            if source == .linkedin, let separator = title.range(of:" hiring ",options:.caseInsensitive) {
                employer = String(title[..<separator.lowerBound]).trimmed
                title = String(title[separator.upperBound...]).trimmed
                if let separator = title.range(of:" in ",options:[.caseInsensitive,.backwards]) {
                    location = String(title[separator.upperBound...]).trimmed
                    title = String(title[..<separator.lowerBound]).trimmed
                }
            } else if let separator = title.range(of:" at ",options:[.caseInsensitive,.backwards]) {
                employer = String(title[separator.upperBound...]).components(separatedBy:" • ").first?.trimmed ?? employer
                title = String(title[..<separator.lowerBound]).trimmed
            } else if source == .zipRecruiter, let separator = title.range(of:" Job in ",options:[.caseInsensitive,.backwards]) {
                location = String(title[separator.upperBound...]).trimmed
                title = String(title[..<separator.lowerBound]).trimmed
            }
            guard !title.isEmpty else { return nil }
            return Job(id:url.absoluteString,title:String(title.prefix(240)),company:String(employer.prefix(160)),
                       jobUrl:url,location:location,discoverySource:source.rawValue,applicationURL:url,sourceID:source.id,
                       browserApplication:true,discoverySnippet:hit.snippet.map { String($0.prefix(700)) })
        }
        return ListingPage(jobs:jobs,next:nil)
    }

    static func titleMatches(_ title: String, role: String) -> Bool {
        let words = Set(BoardSearch.roleWords(role))
        guard !words.isEmpty else { return title.localizedCaseInsensitiveContains(role) }
        return title.localizedCaseInsensitiveContains(role) ||
            words.intersection(BoardSearch.roleWords(title)).count >= min(max(2,words.count - 1),words.count)
    }
}

enum HiringCafeSearch {
    private static let endpoint = URL(string:"https://hiringcafe.com/api/chatgpt/mcp")!
    private static let protocolVersion = "2025-06-18"

    private struct RenderedJobs: Decodable {
        struct Posting: Decodable {
            let title: String
            let company: String
            let location: String?
            let workplaceType: String?
            let requirementsSummary: String?
            let applyUrl: URL?
        }
        let jobs: [Posting]
    }

    static func find(role: String, location: String, arrangement: WorkArrangement?) async throws -> [Job] {
        let area = location.range(of:#"^[\p{L}][\p{L}\p{M} ,.'-]{0,79}$"#,options:.regularExpression) != nil ? " in \(location)" : ""
        let work = [WorkArrangement.remote:"remote ",.hybrid:"hybrid ",.onsite:"on-site "][arrangement ?? .unknown] ?? ""
        let initial = try await request("initialize",id:1,params:[
            "protocolVersion":protocolVersion,"capabilities":[:],
            "clientInfo":["name":"Open Job Tracker","version":"1.3"]
        ])
        guard initial.result["protocolVersion"] as? String == protocolVersion else { throw URLError(.badServerResponse) }
        let session = initial.response.value(forHTTPHeaderField:"Mcp-Session-Id")
        _ = try await request("notifications/initialized",id:nil,params:[:],session:session)
        let search = try await tool("search_hiringcafe_jobs",id:2,arguments:[
            "prompt":"Find active \(work)\(String(role.prefix(140))) jobs\(area).","limit":20
        ],session:session)
        guard let hits = search["jobs"] as? [[String:Any]] else { throw URLError(.cannotDecodeContentData) }
        guard !hits.isEmpty else { return [] }
        let ids = hits.compactMap { $0["id"] as? String }
        guard ids.count == hits.count, ids.count <= 25 else { throw URLError(.cannotDecodeContentData) }
        var arguments = search.filter { ["total_matches","search_summary","active_filters","suggested_filters","full_results_url","search_request"].contains($0.key) }
        arguments["job_ids"] = ids
        let rendered = try await tool("render_hiringcafe_job_results",id:3,arguments:arguments,session:session)
        return try decode(JSONSerialization.data(withJSONObject:rendered))
    }

    static func decode(_ data: Data) throws -> [Job] {
        let source = PortalSearch.Source.hiringCafe
        return try JSONDecoder().decode(RenderedJobs.self,from:data).jobs.compactMap { row in
            guard let link = row.applyUrl, PortalSearch.safePosting(link), link.host == "hiringcafe.com",
                  link.pathComponents.count == 3, link.pathComponents[1] == "job",
                  let canonical = URL(string:canonicalPosting(link)) else { return nil }
            return Job(id:canonical.absoluteString,title:String(row.title.prefix(240)),company:String(row.company.prefix(160)),
                       jobUrl:canonical,location:row.location,workMode:row.workplaceType,discoverySource:source.rawValue,
                       applicationURL:link,sourceID:source.id,browserApplication:true,
                       discoverySnippet:row.requirementsSummary.map { String($0.prefix(700)) })
        }
    }

    private static func tool(_ name: String, id: Int, arguments: [String:Any], session: String?) async throws -> [String:Any] {
        let call = try await request("tools/call",id:id,params:["name":name,"arguments":arguments],session:session)
        guard call.result["isError"] as? Bool != true, let content = call.result["structuredContent"] as? [String:Any] else {
            throw URLError(.badServerResponse)
        }
        return content
    }

    private static func request(_ method: String, id: Int?, params: [String:Any], session: String? = nil) async throws
    -> (result:[String:Any],response:HTTPURLResponse) {
        var request = URLRequest(url:endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.setValue("application/json, text/event-stream",forHTTPHeaderField:"Accept")
        request.setValue(protocolVersion,forHTTPHeaderField:"MCP-Protocol-Version")
        request.setValue(session,forHTTPHeaderField:"Mcp-Session-Id")
        var body: [String:Any] = ["jsonrpc":"2.0","method":method,"params":params]
        if let id { body["id"] = id }
        request.httpBody = try JSONSerialization.data(withJSONObject:body)
        let (data,response) = try await PortalSearch.session.data(for:request)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if [401,403,429].contains(response.statusCode) { throw URLError(.userAuthenticationRequired) }
        if id == nil, response.statusCode == 202 { return ([:],response) }
        guard let id, response.statusCode == 200, data.count < 1_000_000,
              let envelope = try JSONSerialization.jsonObject(with:data) as? [String:Any],
              envelope["id"] as? Int == id, let result = envelope["result"] as? [String:Any] else {
            throw URLError(.cannotDecodeContentData)
        }
        return (result,response)
    }
}

final class RemoteJobsFeed: NSObject, XMLParserDelegate {
    private var rows: [[String:String]] = []
    private var row: [String:String]?
    private var field: String?

    static func decode(_ data: Data, now: Date = .now) throws -> [Job] {
        let delegate = RemoteJobsFeed()
        let parser = XMLParser(data:data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse(), parser.parserError == nil else { throw URLError(.cannotDecodeContentData) }
        let clock = DateFormatter()
        clock.locale = Locale(identifier:"en_US_POSIX")
        clock.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        let source = PortalSearch.Source.weWorkRemotely
        return delegate.rows.compactMap { item in
            guard let name = item["title"], let split = name.firstIndex(of:":"),
                  let link = item["link"].flatMap(URL.init(string:)), PortalSearch.safePosting(link),
                  link.host == "weworkremotely.com", link.pathComponents.count == 3,
                  link.pathComponents[1] == "remote-jobs",
                  let canonical = URL(string:canonicalPosting(link)) else { return nil }
            let expires = item["expires_at"].flatMap { clock.date(from:$0) }
            guard expires.map({ $0 > now }) ?? true else { return nil }
            let employer = name[..<split].trimmingCharacters(in:.whitespacesAndNewlines)
            let title = name[name.index(after:split)...].trimmingCharacters(in:.whitespacesAndNewlines)
            guard !title.isEmpty, !employer.isEmpty else { return nil }
            let region = item["region"]?.trimmed ?? ""
            let country = item["country"]?.trimmed ?? ""
            return Job(id:canonical.absoluteString,title:title,company:employer,jobUrl:canonical,
                       jobDescription:item["description"].map(plainPosting),
                       location:region.isEmpty ? (country.isEmpty ? "Remote" : country) : region,
                       country:country.isEmpty ? nil : country,workMode:"Remote",discoverySource:source.rawValue,
                       applicationURL:link,sourceID:source.id,postingExpiresAt:expires,
                       worldwideRemote:["anywhere","anywhere in the world","worldwide"].contains(region.lowercased()),
                       browserApplication:true)
        }
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String:String]) {
        if elementName == "item" {
            row = [:]
        } else if row != nil && ["title","description","link","country","region","expires_at"].contains(elementName) {
            field = elementName
            row?[elementName] = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if let field { row?[field,default:""] += string }
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if let field { row?[field,default:""] += String(decoding:CDATABlock,as:UTF8.self) }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if field == elementName { field = nil }
        if elementName == "item", let row {
            rows.append(row.mapValues(\.trimmed))
            self.row = nil
        }
    }
}

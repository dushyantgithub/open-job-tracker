import Foundation
import Security

struct PortalSearchKey: Codable {
    let value: String
    let expiresAt: Date

    private static let query: [String:Any] = [
        kSecClass as String:kSecClassGenericPassword,
        kSecAttrService as String:"OpenJobTracker.Mobile",
        kSecAttrAccount as String:"SerpApi"
    ]

    static func load(now: Date = .now) -> Self? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary,&result) == errSecSuccess,
              let data = result as? Data, let key = try? JSONDecoder().decode(Self.self,from:data) else { return nil }
        guard key.expiresAt > now else {
            try? remove()
            return nil
        }
        return key
    }

    static func save(_ input: String, now: Date = .now) throws -> Self {
        let value = input.trimmed
        guard value.range(of:"^[a-zA-Z0-9_-]{32,200}$",options:.regularExpression) != nil else {
            throw TrackerError.message("Enter your SerpApi key from your account dashboard.")
        }
        let key = Self(value:value,expiresAt:now.addingTimeInterval(30 * 86_400))
        let data = try JSONEncoder().encode(key)
        var status = SecItemUpdate(query as CFDictionary,[kSecValueData as String:data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(item as CFDictionary,nil)
        }
        guard status == errSecSuccess else { throw TrackerError.message("Could not save the search key in Keychain.") }
        return key
    }

    static func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard [errSecSuccess,errSecItemNotFound].contains(status) else {
            throw TrackerError.message("Could not remove the search key from Keychain.")
        }
    }
}

enum PortalSearch {
    enum Source: String, CaseIterable {
        case himalayas = "Himalayas"
        case weWorkRemotely = "We Work Remotely"
        case hiringCafe = "HiringCafe"
        case google = "Google Jobs"
        case indeed = "Indeed"
        case yCombinator = "Y Combinator"
        case wellfound = "Wellfound"
        case welcomeToTheJungle = "Welcome to the Jungle"
        case zipRecruiter = "ZipRecruiter"
        case linkedin = "LinkedIn"

        var id: String { "PortalSearch:\(rawValue)" }
        static let publicSources: [Self] = [.himalayas,.weWorkRemotely,.hiringCafe]
    }

    struct Result {
        let source: Source
        let jobs: [Job]
        let refreshed: Set<String>
        let continuation: [String:String]
        let incomplete: Bool
    }

    struct ListingPage {
        let jobs: [Job]
        let next: String?
    }

    private struct SearchArea {
        let name: String
        let country: String?
    }

    private struct IndexedJobs: Decodable {
        struct Posting: Decodable {
            struct ApplyOption: Decodable { let link: URL? }
            struct Extensions: Decodable { let work_from_home: Bool? }
            let title: String
            let company_name: String
            let description: String?
            let location: String?
            let link: URL?
            let apply_options: [ApplyOption]?
            let detected_extensions: Extensions?
            let remote_work: String?
            let salary: String?
        }

        let jobs_results: [Posting]?
        let error: String?
        let serpapi_pagination: Pagination?
        struct Pagination: Decodable { let next_page_token: String? }
    }

    private struct RemoteJobs: Decodable {
        struct Posting: Decodable {
            let title: String
            let companyName: String
            let description: String?
            let locationRestrictions: [String]?
            let timezoneRestrictions: [Double]
            let expiryDate: Double
            let guid: URL
            let applicationLink: URL
        }

        let jobs: [Posting]
    }

    private final class RejectRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 20
        return URLSession(configuration:config,delegate:RejectRedirects(),delegateQueue:nil)
    }()

    static func search(profile: PhoneProfile, resume: PhoneResume, page: Int, cursors: [String:String],
                       key: PortalSearchKey?) async -> [Result] {
        let areas = searchAreas(profile)
        let plans = profile.targetRoles.flatMap { role in areas.map { (role,$0) } }
        guard !plans.isEmpty else { return [] }
        let width = min(4,plans.count)
        let first = (max(0,page) % plans.count * width) % plans.count
        let batch = (0..<width).map { plans[(first + $0) % plans.count] }
        let sources = key == nil ? Source.publicSources : Source.allCases
        let terms = Set(resume.suggestedRoles.flatMap(BoardSearch.roleWords))
        return await withTaskGroup(of:Result.self) { group in
            for source in sources {
                if [.himalayas,.weWorkRemotely].contains(source),
                   let arrangement = profile.searchOptions?.arrangement, arrangement != .remote { continue }
                group.addTask {
                    if source == .weWorkRemotely { return await searchRemoteFeed(profile:profile) }
                    var jobs: [Job] = []
                    var refreshed: Set<String> = []
                    var continuation: [String:String] = [:]
                    var incomplete = false
                    // Keep the original eight-request limit for the user's search key.
                    let queryLimit = min(plans.count,source == .google ? 2 : 1)
                    let queries = source == .himalayas ? batch : (0..<queryLimit).map {
                        plans[(max(0,page) % plans.count + $0) % plans.count]
                    }
                    for (role,area) in queries {
                        let remote = profile.searchOptions?.arrangement == .remote
                        let queryID = "\(source.id):\(role):\(area.name):\(remote)"
                        let cursor = cursors[queryID]
                        let indexed = source.indexScope != nil && (source != .indeed || (area.country != nil && area.country != "US"))
                        do {
                            let listings: ListingPage
                            if source == .hiringCafe {
                                let jobs = try await HiringCafeSearch.find(role:role,location:area.name,
                                                                          arrangement:profile.searchOptions?.arrangement)
                                listings = ListingPage(jobs:jobs,next:nil)
                            } else {
                                let data = try await fetch(source,role:role,area:area,key:key,remote:remote,cursor:cursor,indexed:indexed)
                                listings = try indexed ? decodeIndex(data,source:source) : decode(data,source:source,cursor:cursor)
                            }
                            jobs += listings.jobs.map { job in
                                var job = job
                                if source == .himalayas, job.countryCodes?.isEmpty == true, let country = area.country {
                                    job.countryCodes = [country]
                                }
                                job.sourceID = queryID
                                let matches = terms.intersection(BoardSearch.roleWords(job.jobDescription ?? "")).sorted().prefix(5)
                                job.fitSummary = indexed ? "Public search result. Check availability and location on \(source.rawValue)." :
                                    matches.isEmpty ? "Found while searching for \(role)." :
                                    "Found while searching for \(role). Related resume terms: \(matches.joined(separator:", "))."
                                return job
                            }.filter { job in
                                if indexed && !titleMatches(job.title,role:role) { return false }
                                guard var options = profile.searchOptions else { return true }
                                if indexed && job.location == nil {
                                    options.countries = []
                                    options.indiaCities = []
                                }
                                return options.includes(job)
                            }
                            if cursor == nil { refreshed.insert(queryID) }
                            continuation[queryID] = listings.next ?? ""
                        } catch {
                            incomplete = true
                            if let error = error as? URLError, error.code == .userAuthenticationRequired { break }
                            if cursor != nil { continuation[queryID] = "" }
                        }
                    }
                    return Result(source:source,jobs:jobs,refreshed:refreshed,continuation:continuation,incomplete:incomplete)
                }
            }
            var results: [Result] = []
            for await result in group { results.append(result) }
            return results.sorted { $0.source.rawValue < $1.source.rawValue }
        }
    }

    private static func searchRemoteFeed(profile: PhoneProfile) async -> Result {
        let source = Source.weWorkRemotely
        do {
            let data = try await get(URL(string:"https://weworkremotely.com/remote-jobs.rss")!)
            let jobs = try RemoteJobsFeed.decode(data).filter { job in
                profile.targetRoles.contains { titleMatches(job.title,role:$0) } &&
                (profile.searchOptions?.includes(job) ?? true)
            }
            return Result(source:source,jobs:jobs,refreshed:[source.id],continuation:[source.id:""],incomplete:false)
        } catch {
            return Result(source:source,jobs:[],refreshed:[],continuation:[:],incomplete:true)
        }
    }

    private static func searchAreas(_ profile: PhoneProfile) -> [SearchArea] {
        let options = profile.searchOptions ?? SearchOptions()
        var areas = options.indiaCities.sorted().map { SearchArea(name:"\($0), India",country:"IN") }
        var countries = options.countries
        if countries.remove("EU") != nil { countries.formUnion(SearchGeography.europeanUnion) }
        areas += countries.sorted().filter { $0 != "IN" || options.indiaCities.isEmpty }.map {
            SearchArea(name:SearchGeography.label($0),country:$0)
        }
        if !profile.targetLocations.isEmpty {
            areas.insert(contentsOf:profile.targetLocations.map { SearchArea(name:$0,country:nil) },at:0)
        }
        return areas.isEmpty ? [SearchArea(name:"",country:nil)] : areas
    }

    private static func fetch(_ source: Source, role: String, area: SearchArea, key: PortalSearchKey?,
                              remote: Bool, cursor: String?, indexed: Bool) async throws -> Data {
        var components = URLComponents()
        components.scheme = "https"
        let remoteQuery = remote ? role + " remote" : role
        switch source {
        case .himalayas:
            components.host = "himalayas.app"
            components.path = "/jobs/api/search"
            components.queryItems = [URLQueryItem(name:"q",value:role)]
            if let country = area.country { components.queryItems?.append(URLQueryItem(name:"country",value:country)) }
            if let cursor { components.queryItems?.append(URLQueryItem(name:"page",value:cursor)) }
        default:
            guard let key else { throw URLError(.userAuthenticationRequired) }
            components.host = "serpapi.com"
            components.path = "/search.json"
            let engine = indexed ? "google" : (source == .google ? "google_jobs" : "indeed_jobs")
            let terms = indexed ? [source.indexScope,remoteQuery,area.name].compactMap { $0 }.joined(separator:" ") : remoteQuery
            components.queryItems = [URLQueryItem(name:"engine",value:engine), URLQueryItem(name:"q",value:terms),
                                     URLQueryItem(name:"api_key",value:key.value)]
            if !indexed && !area.name.isEmpty {
                components.queryItems?.append(URLQueryItem(name:source == .google ? "location" : "l",value:area.name))
            }
            if indexed || source == .google, let country = area.country {
                components.queryItems?.append(URLQueryItem(name:"gl",value:country == "GB" ? "uk" : country.lowercased()))
            }
            if source == .google, let cursor { components.queryItems?.append(URLQueryItem(name:"next_page_token",value:cursor)) }
        }
        return try await get(components.url!)
    }

    private static func get(_ url: URL) async throws -> Data {
        let (data,response) = try await session.data(from:url)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if [401,403,429].contains(response.statusCode) { throw URLError(.userAuthenticationRequired) }
        guard response.statusCode == 200, data.count <= 4_000_000 else { throw URLError(.badServerResponse) }
        return data
    }

    static func decode(_ data: Data, source: Source, cursor: String? = nil, now: Date = .now) throws -> ListingPage {
        let decoder = JSONDecoder()
        if source == .himalayas {
            let rows = try decoder.decode(RemoteJobs.self,from:data).jobs
            let jobs = rows.compactMap { row -> Job? in
                let expires = Date(timeIntervalSince1970:row.expiryDate)
                let countries = row.locationRestrictions ?? []
                guard row.expiryDate.isFinite, expires > now, row.guid.host == "himalayas.app", safePosting(row.guid),
                      row.applicationLink.host == "himalayas.app", safePosting(row.applicationLink) else { return nil }
                return Job(id:row.guid.absoluteString,title:row.title,company:row.companyName,jobUrl:row.guid,
                           jobDescription:plainPosting(row.description ?? ""),
                           location:countries.isEmpty ? "Remote" : countries.joined(separator:", "),
                           countryCodes:countries,workMode:"Remote",discoverySource:source.rawValue,
                           applicationURL:row.applicationLink,sourceID:source.id,postingExpiresAt:expires,
                           worldwideRemote:countries.isEmpty && row.timezoneRestrictions.isEmpty,
                           browserApplication:true)
            }
            let page = Int(cursor ?? "") ?? 1
            return ListingPage(jobs:jobs,next:!rows.isEmpty && (1..<100_000).contains(page) ? String(page + 1) : nil)
        }
        let results = try decoder.decode(IndexedJobs.self,from:data)
        if results.error != nil { throw URLError(.badServerResponse) }
        let jobs = (results.jobs_results ?? []).compactMap { row -> Job? in
            let links = ((row.apply_options ?? []).compactMap(\.link) + [row.link].compactMap { $0 }).filter(safePosting)
            let verified = links.compactMap { url -> (EmployerBoard,URL,URL)? in
                guard let board = try? EmployerBoard(company:row.company_name,address:url.absoluteString),
                      let link = board.posting(url) else { return nil }
                let posting = ["apply","application"].contains(link.lastPathComponent) ? link.deletingLastPathComponent() : link
                return (board,posting,link)
            }.first
            guard let link = verified?.1 ?? links.first, let posting = URL(string:canonicalPosting(link)) else { return nil }
            let remote = row.detected_extensions?.work_from_home == true ? "Remote" : row.remote_work
            return Job(id:posting.absoluteString,title:row.title,company:row.company_name,jobUrl:posting,
                       jobDescription:row.description.map { String($0.prefix(24000)) },location:row.location,workMode:remote,
                       discoverySource:source.rawValue,advertisedSalary:row.salary,applicationURL:verified?.2 ?? link,
                       sourceID:source.id,browserApplication:verified == nil)
        }
        return ListingPage(jobs:jobs,next:results.serpapi_pagination?.next_page_token.flatMap { (1...4096).contains($0.count) ? $0 : nil })
    }

    static func safePosting(_ url: URL) -> Bool {
        url.scheme == "https" && url.host?.contains(".") == true && url.user == nil && url.password == nil && url.port == nil
    }
}

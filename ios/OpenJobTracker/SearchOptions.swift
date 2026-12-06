import Foundation

enum WorkArrangement: String, CaseIterable, Codable, Identifiable {
    case remote, hybrid, onsite, unknown
    var id: String { rawValue }
    var label: String {
        switch self {
        case .remote: "Work from home"
        case .hybrid: "Hybrid"
        case .onsite: "On-site"
        case .unknown: "Not stated"
        }
    }

    static func detect(_ job: Job) -> Self {
        let recorded = (job.workMode ?? "").lowercased().replacingOccurrences(of:"[-_ ]",with:"",options:.regularExpression)
        switch recorded {
        case "hybrid": return .hybrid
        case "remote", "wfh", "workfromhome": return .remote
        case "onsite", "inoffice": return .onsite
        default: break
        }
        let place = job.place
        if place.containsPattern(#"\bhybrid\b"#) { return .hybrid }
        if place.containsPattern(#"\bon[- ]?site\b|\bin[- ]office\b"#) { return .onsite }
        if place.containsPattern(#"\bremote\b|\bwork from home\b|\bwfh\b"#) { return .remote }
        let tagged: [(WorkArrangement,String)] = [(.hybrid,"hybrid"),(.onsite,"on[- ]?site|in[- ]office"),(.remote,"remote|wfh|work from home")]
        for (mode, phrase) in tagged {
            if job.title.containsPattern(#"^(?:"# + phrase + #")\s*[:|–-]|(?:\(|\[|\s[|–-]\s)(?:"# + phrase + #")\b"#) { return mode }
        }
        let jd = job.jobDescription ?? ""
        if jd.containsPattern(#"\b(?:this|the) (?:job|role|position) is (?:a )?hybrid\b"#) { return .hybrid }
        if jd.containsPattern(#"\b(?:this|the) (?:job|role|position) is (?:an? )?(?:on[- ]?site|in[- ]office)\b"#) { return .onsite }
        if jd.containsPattern(#"\b(?:this|the) (?:job|role|position) is (?:a )?(?:fully )?remote\b|\b100\s*% remote (?:job|role|position)\b"#) { return .remote }
        return .unknown
    }
}

enum VisaSupport: String, CaseIterable, Codable, Identifiable {
    case confirmed, unavailable, unknown
    var id: String { rawValue }
    var label: String {
        switch self {
        case .confirmed: "Sponsorship offered"
        case .unavailable: "Sponsorship unavailable"
        case .unknown: "Not stated"
        }
    }

    static func detect(_ job: Job) -> (status: Self, evidence: String?) {
        if let recorded = job.visaSupport {
            return (Self(rawValue:recorded) ?? .unknown,job.visaEvidence)
        }
        let lines = (job.jobDescription ?? "").components(separatedBy:.newlines)
            .flatMap { $0.replacingOccurrences(of:". ",with:".\n").components(separatedBy:.newlines) }
            .map(\.trimmed)
        let visa = #"(?:(?:employment|work|immigration) visa|work permit|visa|immigration|h-?1b)\s+sponsor\w*"#
        let negative = #"\b(?:does not|do not|cannot|can't|will not|won't|not able to|unable to)\s+(?:currently\s+)?(?:offer|provide|support)\s+(?:any\s+)?"# + visa
            + "|\\b" + visa + #"\s+(?:(?:is|will be)\s+)?(?:unavailable|not available|not offered|not provided|not supported)\b"#
            + #"|\b(?:no|without)\s+"# + visa
        let positive = #"\b(?:we|the company|our company)\s+(?:will\s+)?(?:offer|provide)\s+"# + visa
            + "|\\b" + visa + #"\s+is\s+(?:available|offered|provided)\b"#
        let no = lines.first { $0.containsPattern(negative) }
        let yes = lines.first {
            $0.containsPattern(positive) && !$0.containsPattern(negative) && !$0.containsPattern(#"\b(?:not|may|might|could|subject to|case by case|case-by-case|only|in some cases|no longer|depending)\b"#)
        }
        if let no, yes == nil { return (.unavailable,String(no.prefix(350))) }
        if let yes, no == nil { return (.confirmed,String(yes.prefix(350))) }
        return (.unknown,nil)
    }
}

struct SearchOptions: Codable, Equatable {
    var countries: Set<String> = []
    var indiaCities: Set<String> = []
    var arrangement: WorkArrangement?
    var sponsorship: VisaSupport?

    func includes(_ job: Job) -> Bool {
        if let arrangement, WorkArrangement.detect(job) != arrangement { return false }
        if let sponsorship, VisaSupport.detect(job).status != sponsorship { return false }
        if countries.isEmpty && indiaCities.isEmpty { return true }
        if job.worldwideRemote == true {
            return indiaCities.isEmpty || countries.contains { $0 != "IN" }
        }
        let listed = SearchGeography.countries(for:job)
        var requested = countries
        if requested.isEmpty && !indiaCities.isEmpty { requested.insert("IN") }
        if requested.contains("EU") { requested.formUnion(SearchGeography.europeanUnion) }
        var matches = listed.intersection(requested)
        if !indiaCities.isEmpty && matches.contains("IN") {
            let cities = SearchGeography.indianCities(for:job)
            if cities.isDisjoint(with:indiaCities) { matches.remove("IN") }
        }
        return !matches.isEmpty
    }

    var summary: String {
        let places = countries.sorted().prefix(4).map(SearchGeography.label)
        let values = places + Array(indiaCities.sorted().prefix(3)) + [arrangement?.label,sponsorship?.label].compactMap { $0 }
        return values.isEmpty ? "Any location or policy" : values.joined(separator:", ")
    }
}

enum SearchGeography {
    static let popular = ["IN","US","EU","GB","CA","AU","DE","NL","SG","AE","CH","JP","NZ","IE"]
    static let all = Locale.Region.isoRegions.map(\.identifier).filter {
        $0.count == 2 && $0 != "EU" && !popular.contains($0)
    }.sorted { label($0).localizedCompare(label($1)) == .orderedAscending }

    static let europeanUnion: Set<String> = ["AT","BE","BG","HR","CY","CZ","DK","EE","FI","FR","DE","GR","HU","IE","IT","LV","LT","LU","MT","NL","PL","PT","RO","SK","SI","ES","SE"]

    static let cityAliases: [String:[String]] = [
        "Bengaluru":["Bengaluru","Bangalore"], "Pune":["Pune"], "Mumbai":["Mumbai","Bombay","Navi Mumbai","Thane"],
        "Delhi NCR":["Delhi","New Delhi","NCR","Gurgaon","Gurugram","Noida","Ghaziabad","Faridabad"],
        "Hyderabad":["Hyderabad","Secunderabad"], "Chennai":["Chennai","Madras"],
        "Kolkata":["Kolkata","Calcutta"], "Ahmedabad":["Ahmedabad","Gandhinagar"],
        "Jaipur":["Jaipur"], "Kochi":["Kochi","Cochin"], "Coimbatore":["Coimbatore"],
        "Chandigarh":["Chandigarh","Mohali"], "Indore":["Indore"], "Lucknow":["Lucknow"],
        "Thiruvananthapuram":["Thiruvananthapuram","Trivandrum"], "Bhubaneswar":["Bhubaneswar"],
        "Nagpur":["Nagpur"], "Surat":["Surat"], "Vadodara":["Vadodara","Baroda"],
        "Mysuru":["Mysuru","Mysore"], "Visakhapatnam":["Visakhapatnam","Vizag"], "Goa":["Goa"],
    ]

    private static let countryAliases: [String:[String]] = [
        "US":["United States","United States of America","USA","U.S.","San Francisco","New York","Seattle","Sunnyvale","Los Angeles","Washington, DC","Austin","Boston","Mountain View","San Jose","Palo Alto","Chicago","Menlo Park","Silicon Valley"],
        "GB":["United Kingdom","Great Britain","UK","U.K.","England","Scotland","London","Edinburgh","Manchester"],
        "CA":["Canada","Toronto","Vancouver","Montréal","Montreal","Ottawa"],
        "AU":["Australia","Sydney","Melbourne","Brisbane","Perth","Canberra"],
        "DE":["Germany","Deutschland","Berlin","Munich","Frankfurt","Hamburg"],
        "NL":["Netherlands","Amsterdam","Rotterdam"], "FR":["France","Paris"], "IE":["Ireland","Dublin"],
        "CH":["Switzerland","Zurich","Zürich","Geneva","Lausanne"], "SG":["Singapore"],
        "AE":["United Arab Emirates","UAE","Dubai","Abu Dhabi"], "JP":["Japan","Tokyo","Osaka"],
        "NZ":["New Zealand","Auckland","Wellington"], "IN":["India"],
        "ES":["Spain","Madrid","Barcelona"], "PT":["Portugal","Lisbon","Lisboa"],
        "SE":["Sweden","Stockholm"], "DK":["Denmark","Copenhagen"], "NO":["Norway","Oslo"],
        "PL":["Poland","Warsaw","Krakow","Kraków"], "FI":["Finland","Helsinki"],
    ]
    private static let isoCodes = Set(Locale.Region.isoRegions.map(\.identifier))
    private static let english = Locale(identifier:"en_US")
    private static let countriesByName = Dictionary(isoCodes.compactMap { code in
        english.localizedString(forRegionCode:code).map { ($0.lowercased(),code) }
    },uniquingKeysWith:{ first,_ in first })
    private static let countryPatterns = countryAliases.mapValues(placePattern)
    private static let cityPatterns = cityAliases.mapValues(placePattern)
    private static let europeanUnionPattern = placePattern(["European Union"])
    private static let locationJoiner = try! NSRegularExpression(pattern:#"\s+(?:or|and)\s+"#,options:.caseInsensitive)

    private static func placePattern(_ names: [String]) -> NSRegularExpression {
        let alternatives = names.map(NSRegularExpression.escapedPattern(for:)).joined(separator:"|")
        return try! NSRegularExpression(pattern:#"(?<![\p{L}\p{N}])(?:"# + alternatives + #")(?![\p{L}\p{N}])"#,
                                        options:.caseInsensitive)
    }

    private static func matchingPlaces(_ patterns: [String:NSRegularExpression], in location: String, range: NSRange) -> Set<String> {
        Set(patterns.compactMap { code,pattern in
            pattern.firstMatch(in:location,range:range) == nil ? nil : code
        })
    }

    static func label(_ code: String) -> String {
        if code == "EU" { return "European Union" }
        return Locale.current.localizedString(forRegionCode:code) ?? code
    }

    static func countries(for job: Job) -> Set<String> {
        let structured = ([job.country,job.region].compactMap { $0 } + (job.countryCodes ?? [])).compactMap { input -> String? in
            let value = input.trimmed
            let iso = value.uppercased()
            if iso == "UK" { return "GB" }
            if iso == "USA" { return "US" }
            if isoCodes.contains(iso), iso != "EU" { return iso }
            return countriesByName[value.lowercased()]
        }
        let location = job.place
        let range = NSRange(location.startIndex...,in:location)
        let chunks = locationJoiner.stringByReplacingMatches(in:location,range:range,withTemplate:",")
            .components(separatedBy:CharacterSet(charactersIn:",()/;·")).map { $0.trimmed.lowercased() }
        let aliases = ["us":"US","u.s.":"US","usa":"US","uk":"GB","u.k.":"GB","uae":"AE"]
        let named = Set(chunks.compactMap { aliases[$0] ?? countriesByName[$0] }).union(structured)
        if !named.isEmpty { return named }
        var mapped = matchingPlaces(countryPatterns,in:location,range:range)
        if !indianCities(for:job).isEmpty { mapped.insert("IN") }
        // Some desktop rows retain only the regional grouping.
        if job.region == "EU" || europeanUnionPattern.firstMatch(in:location,range:range) != nil { mapped.insert("EU") }
        return mapped
    }

    static func indianCities(for job: Job) -> Set<String> {
        var explicit = Set((job.indiaCities ?? []).filter { cityAliases[$0] != nil })
        let location = job.place
        explicit.formUnion(matchingPlaces(cityPatterns,in:location,range:NSRange(location.startIndex...,in:location)))
        return explicit
    }
}

private extension String {
    func containsPattern(_ pattern: String) -> Bool {
        range(of:pattern,options:[.regularExpression,.caseInsensitive]) != nil
    }
}

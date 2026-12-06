import Foundation

struct JobSourceLink: Identifiable {
    let name: String
    let url: URL
    var id: String { name }

    init(_ name: String, _ address: String) {
        self.name = name
        self.url = URL(string:address)!
    }

    // These are the same employers offered in the desktop source picker.
    static let employers: [Self] = [
        .init("Google Careers","https://www.google.com/about/careers/applications/jobs/results/"),
        .init("Anthropic Careers","https://www.anthropic.com/careers/jobs"),
        .init("OpenAI Careers","https://openai.com/careers/search/"),
        .init("Meta Careers","https://www.metacareers.com/jobs/"),
        .init("X Careers","https://careers.x.com/"),
        .init("Atlassian Careers","https://www.atlassian.com/company/careers/all-jobs"),
        .init("Microsoft Careers","https://careers.microsoft.com/"),
        .init("Amazon Jobs","https://www.amazon.jobs/en/search"),
    ]

    static let platforms: [Self] = [
        .init("Instahyre","https://www.instahyre.com/"),
        .init("LinkedIn","https://www.linkedin.com/jobs/"),
        .init("Naukri","https://www.naukri.com/"),
        .init("Indeed","https://www.indeed.com/"),
        .init("Wellfound","https://wellfound.com/jobs"),
        .init("Cutshort","https://cutshort.io/jobs"),
        .init("Y Combinator / Work at a Startup","https://www.ycombinator.com/jobs"),
        .init("HiringCafe","https://hiringcafe.com/"),
        .init("Himalayas","https://himalayas.app/jobs"),
        .init("Welcome to the Jungle","https://www.welcometothejungle.com/en/jobs"),
        .init("ZipRecruiter","https://www.ziprecruiter.com/jobs"),
        .init("Foundit","https://www.foundit.in/"),
        .init("Hirist","https://www.hirist.tech/"),
        .init("Glassdoor","https://www.glassdoor.com/Job/index.htm"),
        .init("We Work Remotely","https://weworkremotely.com/"),
        .init("Remote OK","https://remoteok.com/"),
        .init("Greenhouse","https://www.greenhouse.com/"),
        .init("Ashby","https://www.ashbyhq.com/"),
        .init("Lever","https://www.lever.co/"),
        .init("SmartRecruiters","https://www.smartrecruiters.com/"),
        .init("Recruitee","https://recruitee.com/"),
        .init("JazzHR","https://www.jazzhr.com/"),
        .init("Gem","https://www.gem.com/"),
    ]

    static let all = employers + platforms
}

struct SavedPosting {
    var title = ""
    var company = ""
    var address = ""
    var source = ""
    var location = ""
    var country = ""
    var arrangement: WorkArrangement?
    var description = ""

    func job() throws -> Job {
        guard !title.trimmed.isEmpty, !company.trimmed.isEmpty,
              let url = URL(string:address.trimmed), url.scheme == "https", url.host != nil,
              url.user == nil, url.password == nil, address.count <= 4000
        else { throw TrackerError.message("Enter a job title, employer and HTTPS posting link.") }
        let identity = canonicalPosting(url)
        return Job(id:"saved:\(identity)", title:String(title.trimmed.prefix(250)), company:String(company.trimmed.prefix(150)),
                   jobUrl:URL(string:identity), jobDescription:String(description.trimmed.prefix(24000)),
                   location:location.trimmed.isEmpty ? nil : String(location.trimmed.prefix(250)),
                   country:country.isEmpty ? nil : country, workMode:arrangement?.rawValue,
                   discoverySource:source.isEmpty ? "Company careers" : source)
    }
}

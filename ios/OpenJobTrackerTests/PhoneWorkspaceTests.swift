import XCTest
import WebKit
import UIKit
@testable import OpenJobTracker

final class PhoneWorkspaceTests: XCTestCase {
    private let resumeText = "Backend engineer experienced with PostgreSQL reliability and data-intensive systems. Built resilient APIs using Django and PostgreSQL. Designed a queue processing service and documented operational tradeoffs."

    func testPhoneImportsPDFAndTextWithoutBridge() throws {
        let text = try PhoneResume.parse(filename:"resume.txt",bytes:Data(resumeText.utf8))
        XCTAssertEqual(text.text,resumeText)
        XCTAssertTrue(text.suggestedRoles.contains("Backend Engineer"))
        let pdf = UIGraphicsPDFRenderer(bounds:CGRect(x:0,y:0,width:650,height:700)).pdfData { context in
            context.beginPage()
            NSAttributedString(string:resumeText,attributes:[.font:UIFont.systemFont(ofSize:14)])
                .draw(in:CGRect(x:20,y:20,width:610,height:630))
        }
        let extracted = try PhoneResume.parse(filename:"resume.pdf",bytes:pdf)
        XCTAssertTrue(extracted.text.contains("PostgreSQL"))
        XCTAssertThrowsError(try PhoneResume.parse(filename:"scan.pdf",bytes:Data("invalid".utf8)))
        XCTAssertThrowsError(try PhoneResume.parse(filename:"large.txt",bytes:Data(count:1_048_577)))
    }

    func testVerifiedPostingsAreDeduplicatedAndUntrustedApplicationLinksRejected() throws {
        let source = try EmployerBoard(company:"Synthetic",address:"https://job-boards.greenhouse.io/fixture")
        let feed = """
        {"jobs":[
          {"id":1,"title":"Backend Engineer","absolute_url":"https://boards.greenhouse.io/fixture/jobs/1?utm_source=test","content":"&lt;p&gt;Maintain API services.&lt;/p&gt;","location":{"name":"Bengaluru"}},
          {"id":2,"title":"Impostor","absolute_url":"https://example.invalid/fixture/jobs/2"},
          {"id":3,"title":"Other board","absolute_url":"https://job-boards.greenhouse.io/other/jobs/3"}
        ]}
        """
        let jobs = try BoardSearch.decode(Data(feed.utf8),board:source)
        XCTAssertEqual(jobs.map(\.title),["Backend Engineer"])
        XCTAssertEqual(jobs.first?.jobDescription,"Maintain API services.")
        XCTAssertEqual(jobs.first?.jobUrl?.absoluteString,"https://job-boards.greenhouse.io/fixture/jobs/1")
        XCTAssertThrowsError(try EmployerBoard(company:"Bad",address:"https://boards.greenhouse.io.example.invalid/fixture"))
    }

    func testQueueReceiptAndPersistenceWithoutNetwork() throws {
        var phone = PhoneWorkspace()
        phone.resume = try PhoneResume.parse(filename:"resume.md",bytes:Data(resumeText.utf8))
        phone.profile.roles = "Backend Engineer"
        let one = Job(id:"first",title:"API Engineer",company:"Fixture",jobUrl:URL(string:"https://job-boards.greenhouse.io/example/jobs/41"))
        let duplicate = Job(id:"copy",title:"Duplicate",company:"Fixture",jobUrl:URL(string:"https://boards.greenhouse.io/example/jobs/41?utm_source=duplicate"))
        phone.merge([one,duplicate],searched:[])
        XCTAssertEqual(phone.state().found.map(\.id),["first"])
        try phone.queue(["first"])
        try phone.queue(["first"])
        XCTAssertTrue(phone.state().found.isEmpty)
        XCTAssertEqual(phone.state().pending[0].status,"preparing")
        XCTAssertEqual(phone.state(ready:["first"]).pending[0].status,"ready_for_review")
        XCTAssertThrowsError(try phone.record("first",receipt:"",at:Date(),attested:true))
        XCTAssertThrowsError(try phone.record("first",receipt:"Employer test receipt",at:Date(),attested:false))
        try phone.record("first",receipt:"Synthetic receipt A1",at:Date(),attested:true)
        try phone.record("first",receipt:"Synthetic retry",at:Date(),attested:true)
        XCTAssertEqual(phone.submitted.map(\.confirmation),["Synthetic receipt A1"])
        phone.merge([duplicate],searched:[])
        XCTAssertTrue(phone.state().found.isEmpty)
        let restored = try JSONDecoder().decode(PhoneWorkspace.self,from:JSONEncoder().encode(phone))
        XCTAssertEqual(restored.submitted.count,1)
        XCTAssertEqual(restored.resume?.bytes,phone.resume?.bytes)
    }

    func testReapplyDiscardedDraftPreservesPostingAndPreventsDuplicateSubmission() throws {
        var phone = PhoneWorkspace()
        phone.resume = try PhoneResume.parse(filename:"resume.txt",bytes:Data(resumeText.utf8))
        phone.profile.roles = "Backend Engineer"
        let job = Job(id:"original",title:"API Engineer",company:"Fixture",jobUrl:URL(string:"https://job-boards.greenhouse.io/example/jobs/41"))
        phone.jobs = [job]
        try phone.queue([job.id])
        try phone.discard(job.id)
        XCTAssertEqual(phone.state().discarded?.map(\.id),[job.id])
        XCTAssertEqual(phone.balance,phone.profile.batchLimit)

        try phone.queue([job.id])
        try phone.queue([job.id])
        XCTAssertTrue(phone.state().discarded?.isEmpty == true)
        let pending = try XCTUnwrap(phone.state().pending.first)
        XCTAssertEqual(pending.status,"preparing")
        XCTAssertEqual(pending.jobUrl,job.jobUrl)
        XCTAssertNil(pending.reason)
        XCTAssertTrue(phone.submitted.isEmpty)
        try phone.record(job.id,receipt:"Synthetic confirmation",at:Date(),attested:true)
        XCTAssertThrowsError(try phone.queue([job.id]))

        phone.jobs.append(Job(id:"alias",title:"API Engineer",company:"Fixture",status:"skipped",
                              jobUrl:URL(string:"https://boards.greenhouse.io/example/jobs/41?utm_source=fixture"),
                              queuedAt:Date()))
        XCTAssertThrowsError(try phone.queue(["alias"]))
        XCTAssertEqual(phone.submitted.count,1)
    }

    func testChatGPTHandoffValidatesResumeQuotes() throws {
        let job = Job(id:"a",title:"Backend Engineer",company:"Fixture")
        let description = "Design resilient APIs using PostgreSQL. Implement robust data ingestion and manage operational tradeoffs."
        let original = try PhoneInterview.make(job:job,description:description,resume:resumeText)
        XCTAssertTrue(original.questions.contains { !$0.resumeEvidence.isEmpty })
        let prompt = try PhoneInterview.prompt(job:job,description:description,resume:resumeText + "\nPrivate candidate@example.invalid",roles:["Backend Engineer"])
        XCTAssertTrue(prompt.contains("Design resilient APIs using PostgreSQL."))
        XCTAssertFalse(prompt.contains("candidate@example.invalid"))
        let copies = (1...4).map { _ in InterviewPlan.Question(question:"A fixture question",sampleAnswer:"I built resilient APIs.",resumeEvidence:"Built resilient APIs using Django and PostgreSQL.") }
        let good = InterviewPlan(description:description,questions:copies,gaps:original.gaps,plan:original.plan)
        let json = String(decoding:try JSONEncoder().encode(good),as:UTF8.self)
        XCTAssertEqual(try PhoneInterview.parse(json,description:description,resume:resumeText).questions.count,4)
        XCTAssertThrowsError(try PhoneInterview.parse(json.replacingOccurrences(of:"Django",with:"invented tool"),description:description,resume:resumeText))
    }

    func testCountryCitiesRemoteAndVisaUsePostingEvidence() {
        let role = Job(id:"mumbai",title:"Backend Engineer",company:"Fixture",
                       jobDescription:"We offer visa sponsorship for this role.",location:"Mumbai, India",workMode:"Remote")
        let matching = SearchOptions(countries:["IN"],indiaCities:["Mumbai"],arrangement:.remote,sponsorship:.confirmed)
        XCTAssertTrue(matching.includes(role))
        XCTAssertFalse(SearchOptions(countries:["IN"],indiaCities:["Pune"]).includes(role))
        XCTAssertFalse(SearchOptions(countries:["US"]).includes(role))
        XCTAssertEqual(SearchGeography.indianCities(for:Job(id:"bangalore",title:"Engineer",company:"Fixture",location:"Bangalore")),["Bengaluru"])

        var uncertain = role
        uncertain.jobDescription = "Visa sponsorship may be available depending on the candidate."
        XCTAssertFalse(matching.includes(uncertain))
        uncertain.jobDescription = "No visa sponsorship is offered."
        XCTAssertEqual(VisaSupport.detect(uncertain).status,.unavailable)
        uncertain.workMode = "Hybrid"
        XCTAssertFalse(SearchOptions(arrangement:.remote).includes(uncertain))

        let sensing = Job(id:"sensor",title:"Remote Sensing Engineer",company:"Fixture",location:"London")
        XCTAssertEqual(WorkArrangement.detect(sensing),.unknown)
        XCTAssertTrue(SearchOptions(countries:["GB"]).includes(sensing))
    }

    func testOnlyExplicitHiringManagerEmailsAreOffered() {
        let description = """
        Questions for the hiring manager at ava@employer.invalid.
        Hiring manager: Ava Fixture <ava@employer.invalid>
        Hiring Manager:
        Lee Fixture
        lee+jobs@employer.invalid
        Email privacy@employer.invalid for privacy requests.
        For accommodations, contact the hiring manager at access@employer.invalid.
        Hiring manager will coordinate interviews. Support: help@employer.invalid
        Do not email the hiring manager at private@employer.invalid.
        """
        let contacts = HiringManagerContact.listed(in:description)
        XCTAssertEqual(contacts.map(\.address),["ava@employer.invalid","lee+jobs@employer.invalid"])
        XCTAssertEqual(contacts.last?.name,"Lee Fixture")
        XCTAssertTrue(HiringManagerContact.listed(in:"Recruiter: recruiter@employer.invalid").isEmpty)
        XCTAssertTrue(HiringManagerContact.listed(in:"Hiring manager: a@employer.invalid or b@employer.invalid").isEmpty)
    }

    func testHiringManagerMailLinkSurvivesFeedNormalization() throws {
        let html = #"<p>Contact the hiring manager at <a href="mailto:ava+jobs@employer.invalid?subject=Hello&amp;bcc=other@employer.invalid">this email</a>.</p>"#
        let board = try EmployerBoard(company:"Employer",address:"https://jobs.ashbyhq.com/employer")
        let body = ["jobs":[[
            "id":"fixture","title":"Backend Engineer","jobUrl":"https://jobs.ashbyhq.com/employer/fixture",
            "descriptionPlain":"Contact the hiring manager at this email.","descriptionHtml":html
        ]]]
        let jobs = try BoardSearch.decode(JSONSerialization.data(withJSONObject:body),board:board)
        let description = try XCTUnwrap(jobs.first?.jobDescription)
        XCTAssertEqual(HiringManagerContact.listed(in:description).map(\.address),["ava+jobs@employer.invalid"])
        XCTAssertFalse(description.contains("other@employer.invalid"))
        let text = plainPosting("<p>Hiring Manager: Ava Fixture &lt;ava@employer.invalid&gt;</p>")
        XCTAssertEqual(HiringManagerContact.listed(in:text).first?.address,"ava@employer.invalid")
    }

    func testHiringEmailDraftUsesResumeEvidenceAndExportsOriginalAttachment() throws {
        let recipient = try XCTUnwrap(HiringManagerContact.listed(in:"Hiring Manager: Ava Fixture <ava+jobs@employer.invalid>").first)
        let resume = try PhoneResume.parse(filename:"My Resume.txt",bytes:Data(resumeText.utf8))
        let job = Job(id:"api",title:"Backend Engineer",company:"Fixture",
                      jobDescription:"Design resilient APIs with PostgreSQL and improve reliability.")
        var profile = PhoneProfile()
        profile.givenName = "Sam"
        profile.familyName = "Fixture"
        var draft = HiringEmailDraft(contact:recipient,job:job,resume:resume,profile:profile)
        XCTAssertEqual(draft.recipient,"ava+jobs@employer.invalid")
        XCTAssertEqual(draft.subject,"Interest in Backend Engineer at Fixture")
        XCTAssertTrue(draft.body.contains("Hello Ava Fixture,"))
        XCTAssertTrue(draft.body.contains("Built resilient APIs using Django and PostgreSQL."))
        XCTAssertTrue(draft.body.hasSuffix("Sam Fixture"))
        draft.subject += "\r\nBcc: wrong@employer.invalid"
        draft.body += "\nKeep this private & review it."
        let url = try XCTUnwrap(draft.mailto.flatMap { URLComponents(url:$0,resolvingAgainstBaseURL:false) })
        XCTAssertEqual(url.path,draft.recipient)
        XCTAssertEqual(url.queryItems?.map(\.name),["subject","body"])
        XCTAssertEqual(url.queryItems?.last?.value,draft.body)
        let exported = String(decoding:draft.emailFile(resume:resume),as:UTF8.self)
        XCTAssertTrue(exported.contains("To: ava+jobs@employer.invalid\r\n"))
        XCTAssertFalse(exported.contains("\r\nBcc:"))
        XCTAssertTrue(exported.contains("filename=\"My Resume.txt\""))
        let marker = "Content-Disposition: attachment; filename=\"My Resume.txt\"\r\n\r\n"
        let attachment = try XCTUnwrap(exported.components(separatedBy:marker).last)
        let payload = try XCTUnwrap(attachment.components(separatedBy:"\r\n--").first)
        XCTAssertEqual(Data(base64Encoded:payload,options:.ignoreUnknownCharacters),resume.bytes)
    }

    func testPublicDirectoryRotatesBoardsAndSkipsSavedOrInvalidEntries() throws {
        let rows = (0..<15).map { #"["employer\#($0)",10]"# }.joined(separator:",")
        let json = #"{"providers":{"greenhouse":{"live":[\#(rows),["../unexpected",10]]},"ashby":{"live":[["another-company",4]]}}}"#
        let directory = try JSONDecoder().decode(PublicBoardDirectory.self,from:Data(json.utf8))
        let excluded: Set<String> = ["Greenhouse:employer0"]
        let first = directory.boards(page:0,excluding:excluded)
        let second = directory.boards(page:1,excluding:excluded)
        XCTAssertEqual(first.filter { $0.portal == .greenhouse }.count,12)
        XCTAssertEqual(second.map(\.id),["Greenhouse:employer13","Greenhouse:employer14","Ashby:another-company"])
        XCTAssertFalse(first.contains { excluded.contains($0.id) || $0.slug.contains("/") })
    }

    func testPortalSearchPreservesPostingLinksAndExpiresRemoteListings() throws {
        let google = """
        {"jobs_results":[
          {"title":"Backend Engineer","company_name":"Fixture","location":"Bengaluru, India",
           "apply_options":[{"link":"https://www.indeed.com/viewjob?jk=fixture"},{"link":"https://jobs.lever.co/fixture/123/apply"}]},
          {"title":"API Engineer","company_name":"Another Fixture","link":"https://www.indeed.com/viewjob?jk=fixture"},
          {"title":"Invalid","company_name":"Fixture","link":"http://example.invalid/job"}
        ],"serpapi_pagination":{"next_page_token":"next-fixture"}}
        """
        let indexed = try PortalSearch.decode(Data(google.utf8),source:.google)
        XCTAssertEqual(indexed.jobs.count,2)
        XCTAssertEqual(indexed.jobs[0].jobUrl?.absoluteString,"https://jobs.lever.co/fixture/123")
        XCTAssertEqual(indexed.jobs[0].applicationURL?.absoluteString,"https://jobs.lever.co/fixture/123/apply")
        XCTAssertEqual(indexed.jobs[0].browserApplication,false)
        XCTAssertEqual(indexed.jobs[1].browserApplication,true)
        XCTAssertEqual(indexed.next,"next-fixture")

        let remote = """
        {"jobs":[{"title":"API Engineer","companyName":"Fixture","locationRestrictions":["India"],"timezoneRestrictions":[],
                  "expiryDate":2000,"guid":"https://himalayas.app/companies/fixture/jobs/api",
                  "applicationLink":"https://himalayas.app/companies/fixture/jobs/api?utm_source=api"}]}
        """
        let listing = try PortalSearch.decode(Data(remote.utf8),source:.himalayas,now:Date(timeIntervalSince1970:1000))
        let job = try XCTUnwrap(listing.jobs.first)
        XCTAssertEqual(job.applicationURL?.query,"utm_source=api")
        XCTAssertEqual(listing.next,"2")
        XCTAssertTrue(SearchOptions(countries:["IN"],arrangement:.remote).includes(job))
        XCTAssertTrue(try PortalSearch.decode(Data(remote.utf8),source:.himalayas,now:Date(timeIntervalSince1970:3000)).jobs.isEmpty)
    }

    func testIndexedPortalSearchKeepsIndividualPostingsAndLeavesJobDescriptionsUnverified() throws {
        let routes: [(PortalSearch.Source,String)] = [
            (.yCombinator,"https://www.ycombinator.com/companies/fixture/jobs/A12-backend-engineer"),
            (.wellfound,"https://wellfound.com/jobs/321-backend-engineer"),
            (.welcomeToTheJungle,"https://app.welcometothejungle.com/jobs/W48XX-61"),
            (.zipRecruiter,"https://www.ziprecruiter.com/c/fixture/Job/Backend-Engineer/-in-New-York?jid=fixture"),
            (.linkedin,"https://uk.linkedin.com/jobs/view/backend-engineer-at-fixture-98765"),
            (.indeed,"https://in.indeed.com/viewjob?jk=0123456789abcdef")
        ]
        for (source,route) in routes {
            let payload = ["organic_results":[
                ["title":"Backend Engineer at Fixture | Search Portal","link":route,"snippet":"Public result preview."],
                ["title":"Backend Engineer at Fixture","link":"https://example.invalid/jobs/123","snippet":"Wrong host."]
            ]]
            let results = try PortalSearch.decodeIndex(JSONSerialization.data(withJSONObject:payload),source:source)
            XCTAssertEqual(results.jobs.count,1,source.rawValue)
            let job = try XCTUnwrap(results.jobs.first)
            XCTAssertEqual(job.title,"Backend Engineer")
            XCTAssertEqual(job.company,"Fixture")
            XCTAssertEqual(job.discoverySource,source.rawValue)
            XCTAssertEqual(job.discoverySnippet,"Public result preview.")
            XCTAssertNil(job.jobDescription)
            XCTAssertEqual(job.browserApplication,true)
            if source == .linkedin { XCTAssertEqual(job.jobUrl?.absoluteString,"https://www.linkedin.com/jobs/view/98765") }
        }
        XCTAssertNil(PortalSearch.Source.zipRecruiter.indexedPosting(URL(string:"https://www.ziprecruiter.com/jobs/backend-engineer")!))
        XCTAssertNil(PortalSearch.Source.linkedin.indexedPosting(URL(string:"https://linkedin.com.evil.invalid/jobs/view/98765")!))
    }

    func testDirectPortalResultsPreserveAttributionAndExcludeExpiredRows() throws {
        let xml = """
        <rss><channel>
        <item><title>Fixture: Backend Engineer</title><region>Anywhere in the World</region>
          <link>https://weworkremotely.com/remote-jobs/fixture-engineer?utm_source=rss&amp;utm_medium=rss</link>
          <description><![CDATA[<p>Build APIs.</p>]]></description><expires_at>Tue, 05 Jan 2027 19:20:01 +0000</expires_at>
        </item>
        <item><title>Fixture: Expired role</title><link>https://weworkremotely.com/remote-jobs/fixture-expired</link>
          <expires_at>Wed, 01 Jan 2020 00:00:00 +0000</expires_at>
        </item></channel></rss>
        """
        let feed = try RemoteJobsFeed.decode(Data(xml.utf8),now:Date(timeIntervalSince1970:1_795_000_000))
        XCTAssertEqual(feed.map(\.title),["Backend Engineer"])
        XCTAssertEqual(feed.first?.applicationURL?.query,"utm_source=rss&utm_medium=rss")
        XCTAssertEqual(feed.first?.jobDescription,"Build APIs.")
        XCTAssertEqual(feed.first?.worldwideRemote,true)

        let hiringCafe = """
        {"jobs":[{"title":"Backend Engineer","company":"Fixture","location":"Pune, India","workplaceType":"Onsite",
                  "requirementsSummary":"Swift and PostgreSQL",
                  "applyUrl":"https://hiringcafe.com/job/fixture-123?utm_source=chatgpt"},
                 {"title":"Wrong host","company":"Fixture","applyUrl":"https://example.invalid/job/example"}]}
        """
        let jobs = try HiringCafeSearch.decode(Data(hiringCafe.utf8))
        XCTAssertEqual(jobs.map(\.title),["Backend Engineer"])
        XCTAssertEqual(jobs.first?.applicationURL?.query,"utm_source=chatgpt")
        XCTAssertEqual(jobs.first?.discoverySnippet,"Swift and PostgreSQL")
        XCTAssertTrue(jobs.first.map { SearchOptions(countries:["IN"],indiaCities:["Pune"]).includes($0) } ?? false)
    }

    func testDirectoryAndFeedUpgradePreservePreviouslySavedJobs() throws {
        var workspace = PhoneWorkspace()
        workspace.boards = [EmployerBoard(company:"Custom",portal:.lever,slug:"custom",europe:false)]
        workspace.sourceCatalogVersion = nil
        workspace.updateCatalog()
        XCTAssertTrue(workspace.boards.contains { $0.company == "Custom" })
        XCTAssertTrue(workspace.boards.contains { $0.portal == .ashby })
        XCTAssertTrue(workspace.boards.contains { $0.portal == .smartRecruiters })
        XCTAssertEqual(JobSourceLink.employers.count,8)
        XCTAssertTrue(JobSourceLink.platforms.contains { $0.name == "Instahyre" })
        let posting = try SavedPosting(title:"Engineer",company:"Fixture",address:"https://example.invalid/jobs/a?utm_source=fixture",
                                       source:"Instahyre",location:"Bengaluru",country:"IN",arrangement:.remote).job()
        XCTAssertEqual(posting.discoverySource,"Instahyre")
        XCTAssertEqual(posting.jobUrl?.absoluteString,"https://example.invalid/jobs/a")
        XCTAssertTrue(SearchOptions(countries:["IN"],indiaCities:["Bengaluru"],arrangement:.remote).includes(posting))
    }

    func testDiscardedDraftsRemainVisibleWithoutReturningToFoundJobs() throws {
        var phone = PhoneWorkspace()
        phone.resume = try PhoneResume.parse(filename:"resume.txt",bytes:Data(resumeText.utf8))
        phone.profile.roles = "Engineer"
        phone.jobs = [Job(id:"draft",title:"Engineer",company:"Fixture")]
        try phone.queue(["draft"])
        try phone.discard("draft")
        XCTAssertTrue(phone.state().pending.isEmpty)
        XCTAssertTrue(phone.state().found.isEmpty)
        XCTAssertEqual(phone.state().discarded?.map(\.id),["draft"])
    }

    func testDraftAnswerGuardsAndPrivateShortcutCallback() throws {
        let question = DraftQuestion(id:"a",label:"What is your experience with AI?",kind:"textarea")
        let protected = DraftQuestion(id:"b",label:"Did you use ChatGPT to write this answer?",kind:"text")
        let unsupported = DraftQuestion(id:"c",label:"Choose a skill",kind:"select",choices:["PostgreSQL","Python"])
        let context = DraftAnswerContext(job:Job(id:"x",title:"Engineer",company:"Fixture"),questions:[question,protected,unsupported],resume:resumeText)
        XCTAssertFalse(question.manual)
        XCTAssertTrue(protected.manual)
        XCTAssertTrue(DraftQuestion(id:"ai",label:"Are you using AI to answer this?",kind:"text").manual)
        let answer = """
        {"answers":[
          {"id":"a","value":"I built resilient APIs in Django and PostgreSQL.","evidence":"Built resilient APIs using Django and PostgreSQL."},
          {"id":"b","value":"No","evidence":"Built resilient APIs using Django and PostgreSQL."},
          {"id":"c","value":"C++","evidence":"I used C++ at a fictional company."}
        ]}
        """
        XCTAssertEqual(try context.parse(answer).map { $0.question.id },["a"])
        XCTAssertEqual(DraftAnswerContext.exactFacts("Choose a skill: Python",questions:context.questions).first?.value,"Python")
        let shortcut = ChatGPTShortcut(purpose:.draftAutofill)
        XCTAssertFalse(shortcut.url.absoluteString.contains("PostgreSQL"))
        XCTAssertFalse(shortcut.reply(from:URL(string:"openjobtracker://draft-autofill/complete?state=wrong&result=wrong")!).received)
        var returned = URLComponents(string:"openjobtracker://draft-autofill/complete")!
        returned.queryItems = [.init(name:"state",value:shortcut.nonce.uuidString),.init(name:"result",value:answer)]
        XCTAssertEqual(shortcut.reply(from:returned.url!).text,answer)
    }

    func testAIReplyKeepsSelectedTextOutOfURLsAndChecksCallbackPurposeAndAge() throws {
        XCTAssertNil(AIReplySelection(" \n\t "))
        let selection = try XCTUnwrap(AIReplySelection("  Can you explain Swift actors?  "))
        XCTAssertEqual(selection.text,"Can you explain Swift actors?")
        XCTAssertTrue(selection.prompt.hasSuffix(selection.text))
        let sent = Date(timeIntervalSince1970:1_700_000_000)
        let request = ChatGPTShortcut(purpose:.selectionReply,sentAt:sent)
        XCTAssertFalse(request.url.absoluteString.contains("Swift"))
        let input = URLComponents(url:request.url,resolvingAgainstBaseURL:false)?.queryItems
        XCTAssertEqual(input?.first(where: { $0.name == "input" })?.value,"clipboard")
        var completion = URLComponents(string:"openjobtracker://selection-reply/complete")!
        completion.queryItems = [.init(name:"state",value:request.nonce.uuidString),.init(name:"result",value:"A + B & Swift")]
        let url = try XCTUnwrap(completion.url)
        XCTAssertEqual(request.reply(from:url,now:sent).text,"A + B & Swift")
        XCTAssertFalse(request.reply(from:url,now:sent.addingTimeInterval(600)).received)
        completion.host = "draft-autofill"
        XCTAssertFalse(request.reply(from:completion.url!,now:sent).received)
        completion.host = "selection-reply"
        completion.queryItems?.append(.init(name:"state",value:request.nonce.uuidString))
        XCTAssertFalse(request.reply(from:completion.url!,now:sent).received)
    }

    @MainActor
    func testActualFormFillsOnlyApprovedValuesAndNeverSubmits() async throws {
        final class Loaded: NSObject, WKNavigationDelegate {
            var expectation: XCTestExpectation
            init(_ expectation: XCTestExpectation) { self.expectation = expectation }
            func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!) { expectation.fulfill() }
        }
        let ready = expectation(description:"Synthetic employer page loaded")
        let delegate = Loaded(ready)
        let browser = WKWebView()
        browser.navigationDelegate = delegate
        browser.loadHTMLString("""
        <form onsubmit="event.preventDefault(); window.submissions += 1;">
          <input name="first_name" required>
          <input name="email" type="email" required>
          <label>Did you use ChatGPT?<input name="authorization" required></label>
          <label>Describe your experience with PostgreSQL.<textarea name="experience" required></textarea></label>
          <input name="resume" type="file" required>
          <button type="submit">Submit test application</button>
        </form><script>window.submissions = 0;</script>
        """, baseURL:nil)
        await fulfillment(of:[ready],timeout:10)
        let origin = try await browser.evaluateJavaScript("location.origin") as? String ?? ""
        let path = (try await browser.evaluateJavaScript("location.pathname") as? String ?? "").trimmingCharacters(in:CharacterSet(charactersIn:"/"))
        let result = try await browser.callAsyncJavaScript(EmployerForm.formScript,arguments:[
            "expectedOrigin":origin,"expectedPath":path,"fill":true,"answers":["first_name":"Fixture","email":"tester@example.invalid"],
            "documentFile":["data":Data("synthetic".utf8).base64EncodedString(),"name":"fixture.txt","type":"text/plain"],
        ],in:nil,contentWorld:.defaultClient) as? [String:Any]
        XCTAssertEqual(result?["attached"] as? Bool,true)
        XCTAssertEqual(result?["missing"] as? Int,2)
        let raw = try JSONSerialization.data(withJSONObject:result?["questions"] ?? [])
        let fields = try JSONDecoder().decode([DraftQuestion].self,from:raw)
        let experience = try XCTUnwrap(fields.first { !$0.manual })
        let answer = DraftAnswer(question:experience,value:"Built resilient APIs using Django and PostgreSQL.")
        let patched = try await browser.callAsyncJavaScript(EmployerForm.formScript,arguments:[
            "expectedOrigin":origin,"expectedPath":path,"fill":false,"answers":[:],"documentFile":[:],
            "questionAnswers":[answer.browserArgument],
        ],in:nil,contentWorld:.defaultClient) as? [String:Any]
        XCTAssertEqual(patched?["missing"] as? Int,1)
        let inspected = try await browser.evaluateJavaScript("[document.forms[0].elements.first_name.value, document.forms[0].elements.authorization.value, document.forms[0].elements.experience.value, String(window.submissions)]") as? [String]
        XCTAssertEqual(inspected,["Fixture","","Built resilient APIs using Django and PostgreSQL.","0"])
        withExtendedLifetime(delegate) {}
    }
}

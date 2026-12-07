import SwiftUI
import UIKit

struct FoundView: View {
    @ObservedObject var model: TrackerModel
    var openSettings: () -> Void
    @State private var query = ""
    @State private var place = ""
    @State private var source = ""
    @State private var options = SearchOptions()
    @State private var allIDs: [String] = []
    @State private var confirmAll = false
    @State private var showFilters = false
    @FocusState private var searchFocused: Bool

    private var jobs: [Job] { model.state?.found ?? [] }
    private var filtered: [Job] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return jobs.filter { job in
            (place.isEmpty || job.place == place) &&
            (source.isEmpty || job.discoverySource == source) &&
            (term.isEmpty || [job.title, job.company, job.place, job.fitSummary ?? ""].contains { $0.localizedCaseInsensitiveContains(term) }) &&
            options.includes(job)
        }
    }

    var body: some View {
        let filtered = self.filtered
        List {
            if let state = model.state {
                Section {
                    HStack(spacing:12) {
                        TextField("Search jobs", text:$query)
                            .focused($searchFocused).submitLabel(.search)
                            .onSubmit { searchFocused = false }
                            .accessibilityIdentifier("jobSearch")
                        Button("Filters", systemImage:"line.3.horizontal.decrease") {
                            searchFocused = false
                            showFilters = true
                        }.buttonStyle(.borderless)
                    }
                }
                Section {
                    if state.profile.resumeName == nil || state.profile.roles.isEmpty {
                        Button("Add Resume or Edit Profile",systemImage:"person.crop.circle") { openSettings() }
                    }
                    if state.active != nil || state.run.status == "blocked" || (!model.connected && !state.run.message.isEmpty) {
                        Text(state.run.message).font(.footnote).foregroundStyle(.secondary)
                    }
                    Button("Find Jobs", systemImage: "magnifyingglass") {
                        Task { await model.send(.init(action:"discover")) }
                    }
                    .disabled(state.active != nil || state.profile.resumeName == nil || state.profile.roles.isEmpty || model.busy)
                    if !model.connected {
                        NavigationLink("Browse Job Sources") { SourceDirectoryView(model:model) }
                    }
                    Button("Apply All (\(filtered.count))", systemImage: "tray.and.arrow.down") {
                        allIDs = filtered.map(\.id)
                        confirmAll = true
                    }
                    .disabled(filtered.isEmpty || state.active != nil || filtered.count > state.remaining || model.busy)
                    Text("\(filtered.count) of \(jobs.count) jobs shown · Draft limit \(state.remaining)")
                        .font(.footnote).foregroundStyle(.secondary)
                    if filtered.count > state.remaining, state.remaining > 0 {
                        Text("Narrow your filters to prepare all visible jobs.").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if jobs.isEmpty {
                    ContentUnavailableView("No found jobs", systemImage:"briefcase", description: Text("Use Find Jobs to search with your saved profile."))
                } else if filtered.isEmpty {
                    ContentUnavailableView.search
                }
                ForEach(filtered) { job in
                    HStack {
                        NavigationLink { JobDetail(model:model, initial:job, mode:.found) } label: { JobRow(job:job) }
                        Button("Apply") { Task { await model.send(.init(action:"mobile_prepare", jobIds:[job.id])) } }
                            .buttonStyle(.bordered).disabled(state.active != nil || state.remaining == 0 || model.busy)
                    }
                }
            } else {
                ProgressView("Connecting to tracker…")
            }
        }
        .navigationTitle("Found Jobs")
        .refreshable { await model.refresh() }
        .sheet(isPresented:$showFilters) {
            NavigationStack {
                Form {
                    filterPicker("Location", selection:$place, values:jobs.map(\.place))
                    filterPicker("Source", selection:$source, values:jobs.compactMap(\.discoverySource))
                    SearchOptionsSection(options:$options)
                    Button("Clear Filters") { place = ""; source = ""; options = SearchOptions(); query = "" }
                }
                .navigationTitle("Filters")
                .toolbar { ToolbarItem(placement:.confirmationAction) { Button("Done") { showFilters = false } } }
            }
        }
        .confirmationDialog("Prepare \(allIDs.count) filtered applications?", isPresented:$confirmAll, titleVisibility:.visible) {
            Button(allIDs.count == 1 ? "Prepare 1 Draft" : "Prepare \(allIDs.count) Drafts") {
                let ids = allIDs
                Task { await model.send(.init(action:"mobile_prepare", jobIds:ids)) }
            }
        } message: { Text("Only the jobs visible when you tapped Apply All will be queued. You submit each application yourself.") }
    }

    private func filterPicker(_ title: String, selection: Binding<String>, values: [String]) -> some View {
        Picker(title, selection:selection) {
            Text("All").tag("")
            ForEach(Set(values.filter { !$0.isEmpty }).union(selection.wrappedValue.isEmpty ? [] : [selection.wrappedValue]).sorted(), id:\.self) {
                Text($0).tag($0)
            }
        }
    }
}

struct JobList: View {
    enum Kind {
        case pending, submitted, prepare
        var title: String {
            switch self {
            case .pending: "Pending Review"
            case .submitted: "Submitted"
            case .prepare: "Prepare for a Job"
            }
        }
        var empty: String {
            switch self {
            case .pending: "Drafts you queue appear here."
            case .submitted: "Applications with recorded employer confirmations appear here."
            case .prepare: "Record a submission to prepare for its interview."
            }
        }
    }

    @ObservedObject var model: TrackerModel
    let kind: Kind
    @State private var confirmPause = false

    var body: some View {
        List {
            if let state = model.state {
                let jobs = kind == .pending ? state.pending : state.submitted
                if kind == .pending {
                    NavigationLink {
                        DiscardedDraftList(model:model)
                    } label: {
                        LabeledContent("Discarded Drafts",value:String(state.discarded?.count ?? 0))
                    }
                }
                if kind == .pending, state.active != nil || state.run.status == "blocked" || state.run.status == "paused" {
                    Text(state.run.message).font(.footnote).foregroundStyle(.secondary)
                }
                if jobs.isEmpty {
                    ContentUnavailableView("No jobs here yet", systemImage:kind == .prepare ? "book" : "tray", description:Text(kind.empty))
                }
                ForEach(jobs) { job in
                    NavigationLink {
                        if kind == .prepare { InterviewView(model:model,job:job) }
                        else { JobDetail(model:model, initial:job, mode:kind == .pending ? .pending : .submitted) }
                    } label: {
                        JobRow(job:job, status:kind == .pending ? reviewStatus(job, state:state, phoneOnly:!model.connected) : nil)
                    }
                }
            } else {
                ProgressView("Connecting to tracker…")
            }
        }
        .navigationTitle(kind.title)
        .refreshable { await model.refresh() }
        .toolbar {
            if kind == .pending, let active = model.state?.active, !["pausing"].contains(active.status),
               ["discover","mobile_prepare"].contains(active.purpose), model.state?.run.status != "awaiting_review" {
                Button("Pause", systemImage:"pause.circle") { confirmPause = true }.disabled(model.busy)
            }
        }
        .confirmationDialog("Pause this run?", isPresented:$confirmPause, titleVisibility:.visible) {
            Button("Pause Run", role:.destructive) { Task { await model.send(.init(action:"pause"),path:"api/pause") } }
        }
    }
}

private func reviewStatus(_ job: Job, state: TrackerState, phoneOnly: Bool = false) -> String {
    if phoneOnly { return job.status == "ready_for_review" ? "Pending Submit" : "Draft" }
    if job.status == "blocked" { return "Couldn’t prepare draft" }
    if let review = job.review, state.reviewing(job) {
        if review.expired { return "Draft expired" }
        if review.editableURL != nil { return "Pending Submit" }
        return "Review on desktop"
    }
    if state.active?.status == "queued" { return "Queued" }
    return "Preparing"
}

struct DiscardedDraftList: View {
    @ObservedObject var model: TrackerModel
    var body: some View {
        List {
            let drafts = model.state?.discarded ?? []
            if drafts.isEmpty {
                ContentUnavailableView("No discarded drafts",systemImage:"archivebox")
            }
            ForEach(drafts) { job in
                NavigationLink { JobDetail(model:model,initial:job,mode:.discarded) } label: {
                    JobRow(job:job,status:"Discarded")
                }
            }
        }
        .navigationTitle("Discarded Drafts")
        .refreshable { await model.refresh() }
    }
}

struct JobDetail: View {
    enum Mode { case found, pending, submitted, discarded }
    @ObservedObject var model: TrackerModel
    let initial: Job
    let mode: Mode
    @Environment(\.dismiss) private var dismiss
    @State private var showReceipt = false
    @State private var showDiscard = false
    @State private var showEmployer = false
    @State private var employerForm: EmployerForm?
    @State private var hiringContact: HiringManagerContact?
    @State private var aiSelection: AIReplySelection?

    private var liveJob: Job? {
        guard let state = model.state else { return nil }
        return (state.pending + state.submitted + state.found + (state.discarded ?? [])).first { $0.id == initial.id }
    }

    private var canQueue: Bool {
        switch mode {
        case .found: model.state?.found.contains { $0.id == initial.id } == true
        case .discarded: model.state?.discarded?.contains { $0.id == initial.id } == true
        case .pending, .submitted: false
        }
    }

    var body: some View {
        let job = liveJob ?? initial
        let description = job.jobDescription ?? ""
        let contacts = HiringManagerContact.listed(in:description.localizedCaseInsensitiveContains("mailto:") ?
                                                   plainPosting(description) : description)
        List {
            Section { JobRow(job:job,status: mode == .discarded ? "Discarded" : nil) }
            if canQueue, let state = model.state {
                Section {
                    Button(mode == .discarded ? "Reapply" : "Apply", systemImage:"tray.and.arrow.down") {
                        Task { if await model.send(.init(action:"mobile_prepare",jobIds:[job.id])) { dismiss() } }
                    }
                    .disabled(state.active != nil || state.remaining == 0 || model.busy || !job.postingIsOpen)
                    if mode == .discarded {
                        Text("Start a new draft in Pending Review. You submit it yourself.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            if !contacts.isEmpty {
                Section("Hiring contact") {
                    ForEach(contacts) { contact in
                        Button {
                            hiringContact = contact
                        } label: {
                            VStack(alignment:.leading,spacing:4) {
                                Label("Email Hiring Manager",systemImage:"envelope")
                                Text(contact.address).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityIdentifier("emailHiringManager")
                    }
                }
            }
            if let receipt = job.confirmation {
                Section("Employer confirmation") {
                    AIReplyText(text:receipt) { aiSelection = $0 }
                    if let appliedAt = job.appliedAt.flatMap(parseDate) { Text(appliedAt.formatted(date:.abbreviated,time:.shortened)).foregroundStyle(.secondary) }
                }
            }
            if mode == .pending, let state = model.state, state.pending.contains(where: {$0.id == job.id}) {
                Section("Application") {
                    Text(reviewStatus(job,state:state,phoneOnly:!model.connected)).font(.headline)
                    if !model.connected {
                        if job.browserApplication == true, let url = job.applicationURL ?? job.jobUrl {
                            Link(destination:url) { Label("Open Application in Browser",systemImage:"arrow.up.right.square") }
                            Text("Sign in on the portal if required, then review and submit your application there.")
                                .font(.footnote).foregroundStyle(.secondary)
                        } else {
                            Button("Open Employer Form",systemImage:"arrow.up.right.square") {
                                employerForm = model.employerForm(job)
                                showEmployer = true
                            }
                            Text("Use Autofill Draft on the employer form, review the answers, then submit yourself.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        Button("Record Employer Confirmation") { showReceipt = true }.disabled(model.busy)
                        Button("Discard Draft",role:.destructive) { showDiscard = true }.disabled(model.busy)
                    }
                    if let reason = job.reason { Text(reason).foregroundStyle(.secondary) }
                    if job.status == "blocked" {
                        Button("Retry Preparation") {
                            Task { await model.send(.init(action:"mobile_prepare",jobIds:[job.id])) }
                        }.disabled(state.active != nil || state.remaining == 0 || model.busy)
                    }
                    if let review = job.review, state.reviewing(job) {
                        Text(review.summary)
                        Text(review.instructions)
                        LabeledContent("Uploaded files", value:review.uploadedFiles.joined(separator:", "))
                        if let url = review.editableURL, !review.expired {
                            Link(destination:url) { Label("Open Filled Application",systemImage:"arrow.up.right.square") }
                            Text("Review and edit the actual fields in your browser. Submit on the employer’s page, then record its receipt here.")
                                .font(.footnote).foregroundStyle(.secondary)
                        } else {
                            Text(review.expired ? "Reopen the original employer session to check whether the draft or a receipt is still available." :
                                "Open the original prepared application from the desktop tracker.").font(.footnote).foregroundStyle(.secondary)
                        }
                        Button("Record Employer Confirmation") { showReceipt = true }.disabled(model.busy)
                        Button("Discard Draft", role:.destructive) { showDiscard = true }.disabled(model.busy)
                    }
                }
            }
            if let summary = job.fitSummary { Section("Why it matches") { Text(summary) } }
            if let snippet = job.discoverySnippet, !snippet.isEmpty {
                Section("Search result excerpt") { AIReplyText(text:snippet) { aiSelection = $0 } }
            }
            if let description = job.jobDescription {
                Section("Job description") {
                    AIReplyText(text:description,identifier:"replyableJobDescription") { aiSelection = $0 }
                }
            }
            Section("Posting") {
                let arrangement = WorkArrangement.detect(job)
                let visa = VisaSupport.detect(job)
                LabeledContent("Work arrangement",value:arrangement.label)
                LabeledContent("Visa sponsorship",value:visa.status.label)
                if let evidence = visa.evidence { Text(evidence).font(.footnote).foregroundStyle(.secondary) }
                if let salary = job.advertisedSalary { LabeledContent("Compensation",value:salary) }
                if let source = job.discoverySource { LabeledContent("Source",value:source) }
                if let url = job.jobUrl, url.scheme == "https", url.user == nil, url.password == nil {
                    Link(destination:url) {
                        let source = job.discoverySource.flatMap(PortalSearch.Source.init(rawValue:))
                        let name = job.browserApplication == true && source != .google ? source?.rawValue : nil
                        Label(name.map { "View on \($0)" } ?? "View Job Posting",systemImage:"arrow.up.right.square")
                    }
                }
            }
        }
        .navigationTitle("Job Details").navigationBarTitleDisplayMode(.inline)
        .task(id:initial.id) { await model.loadPostingDetails(initial) }
        .sheet(isPresented:$showReceipt) {
            NavigationStack { ReceiptView(model:model, job:job) }
        }
        .sheet(isPresented:$showEmployer) {
            if let employerForm {
                EmployerReviewView(form:employerForm,profile:model.phone.profile,resume:model.phone.resume)
            }
        }
        .sheet(item:$hiringContact) { contact in
            HiringOutreachView(model:model,contact:contact,job:job)
        }
        .aiReplySheet(selection:$aiSelection)
        .confirmationDialog("Discard this draft?",isPresented:$showDiscard,titleVisibility:.visible) {
            Button("Discard Draft",role:.destructive) {
                Task { if await model.send(.init(action:"discard",id:job.id),path:"api/review") { dismiss() } }
            }
        } message: { Text("If you already submitted, record the employer confirmation instead.") }
        .refreshable { await model.refresh() }
    }
}

struct ReceiptView: View {
    @ObservedObject var model: TrackerModel
    let job: Job
    @Environment(\.dismiss) private var dismiss
    @State private var evidence = ""
    @State private var time = Date()
    @State private var attested = false
    @FocusState private var evidenceFocused: Bool

    var body: some View {
        Form {
            Section {
                Text(job.title).font(.headline)
                Text(job.company)
            }
            Section {
                TextField("Confirmation text or receipt reference",text:$evidence,axis:.vertical)
                    .lineLimit(3...8).focused($evidenceFocused).accessibilityIdentifier("receiptEvidence")
                DatePicker("Submitted at",selection:$time,in:...Date())
                Button {
                    attested.toggle()
                    evidenceFocused = false
                } label: {
                    Label("I submitted it and saw this confirmation", systemImage:attested ? "checkmark.square.fill" : "square")
                        .frame(maxWidth:.infinity,alignment:.leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(attested ? "Confirmed" : "Unconfirmed")
                .accessibilityIdentifier("receiptAttestation")
            } header: {
                Text("Employer receipt")
            } footer: {
                Text("Use the employer’s success page or confirmation email. A completed form alone doesn’t count.")
            }
            Section {
                Button("Save Confirmed Submission") {
                    let action = TrackerAPI.Action(action:"record_submission",id:job.id,
                        confirmation:evidence,appliedAt:time.ISO8601Format(Date.ISO8601FormatStyle(includingFractionalSeconds:true)),confirmedByUser:attested)
                    Task { if await model.send(action,path:"api/review") { dismiss() } }
                }.disabled(!attested || evidence.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || model.busy)
            }
        }
        .navigationTitle("Record Confirmation").navigationBarTitleDisplayMode(.inline)
        .alert("Couldn’t Save Confirmation", isPresented: Binding(
            get: { model.error != nil }, set: { if !$0 { model.error = nil } }
        )) {
            Button("OK", role: .cancel) { model.error = nil }
        } message: { Text(model.error ?? "") }
        .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Cancel") { dismiss() }.disabled(model.busy) } }
    }
}

struct InterviewView: View {
    @ObservedObject var model: TrackerModel
    let job: Job
    @State private var description = ""
    @State private var results: InterviewPlan?
    @State private var task: Task<Void, Never>?
    @State private var error: String?
    @State private var showChatGPT = false
    @State private var prompt = ""
    @State private var pastedPlan = ""
    @State private var chatError: String?
    @State private var aiSelection: AIReplySelection?

    private var interviewDescription: String {
        results?.description ?? job.jobDescription ?? description.trimmed
    }

    var body: some View {
        List {
            Section { JobRow(job:job) }
            Section("Job description") {
                if let saved = results?.description ?? job.jobDescription, !saved.isEmpty {
                    AIReplyText(text:saved) { aiSelection = $0 }
                } else {
                    if let url = job.jobUrl, url.scheme == "https", url.user == nil, url.password == nil {
                        Link("View Original Posting",destination:url)
                    }
                    TextField("Paste the job description",text:$description,axis:.vertical).lineLimit(4...10)
                }
                if let error { Text(error).foregroundStyle(.red) }
                if task != nil { ProgressView(model.connected ? "Generating with Codex…" : "Building your practice plan…") }
                if results == nil {
                    Button("Generate Interview Plan",systemImage:"sparkles") {
                        task = Task {
                            defer { task = nil }
                            error = nil
                            do { results = try await model.interview(job,description:description.trimmingCharacters(in:.whitespacesAndNewlines)) }
                            catch { if !Task.isCancelled { self.error = error.localizedDescription } }
                        }
                    }.disabled(task != nil || ((job.jobDescription ?? "").isEmpty && description.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty))
                }
            }
            if !model.connected {
                Section("ChatGPT") {
                    Button("Prepare with ChatGPT",systemImage:"bubble.left.and.bubble.right") {
                        do {
                            prompt = try model.interviewPrompt(job,description:interviewDescription)
                            pastedPlan = ""
                            chatError = nil
                            showChatGPT = true
                        } catch { self.error = error.localizedDescription }
                    }.disabled(interviewDescription.trimmed.isEmpty)
                    Text("Review the prompt, use your own ChatGPT account, then paste the result here.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if let results {
                Section("Likely questions and sample answers") {
                    ForEach(Array(results.questions.enumerated()),id:\.offset) { _, item in
                        VStack(alignment:.leading,spacing:8) {
                            Text(item.question).font(.headline)
                            Text(item.sampleAnswer)
                            if !item.resumeEvidence.isEmpty {
                                Text("Resume evidence: “\(item.resumeEvidence)”").font(.footnote).foregroundStyle(.secondary)
                            }
                        }.padding(.vertical,4)
                    }
                }
                Section("Skills gaps") {
                    if results.gaps.isEmpty { Text("No gaps identified from the supplied material.") }
                    ForEach(Array(results.gaps.enumerated()),id:\.offset) { _, item in
                        VStack(alignment:.leading,spacing:8) {
                            Text(item.requirement).font(.headline)
                            Text(item.assessment)
                            Text(item.practice).foregroundStyle(.secondary)
                        }.padding(.vertical,4)
                    }
                }
                Section("Preparation plan") {
                    ForEach(Array(results.plan.enumerated()),id:\.offset) { _, item in
                        VStack(alignment:.leading,spacing:8) {
                            Text(item.session + " · " + item.duration).font(.headline)
                            ForEach(Array(item.tasks.enumerated()),id:\.offset) { _, step in Text("• " + step) }
                            Label(item.deliverable,systemImage:"checkmark.seal").foregroundStyle(Color.trackerAccent)
                        }.padding(.vertical,4)
                    }
                }
            }
        }
        .navigationTitle("Interview Prep").navigationBarTitleDisplayMode(.inline)
        .aiReplySheet(selection:$aiSelection)
        .sheet(isPresented:$showChatGPT) {
            NavigationStack {
                Form {
                    Section("Review the prompt") {
                        TextEditor(text:$prompt).frame(minHeight:170)
                        Button("Copy Prompt",systemImage:"doc.on.doc") {
                            UIPasteboard.general.setItems([["public.utf8-plain-text":prompt]],
                                options:[.localOnly:true,.expirationDate:Date().addingTimeInterval(900)])
                        }
                        ShareLink("Share Prompt",item:prompt)
                        Link("Open ChatGPT",destination:URL(string:"https://chatgpt.com/")!)
                    }
                    Section("Import your plan") {
                        TextField("Paste the ChatGPT response",text:$pastedPlan,axis:.vertical).lineLimit(4...12)
                        if let chatError { Text(chatError).foregroundStyle(.red) }
                        Button("Save ChatGPT Plan") {
                            do {
                                results = try model.importInterview(job,description:interviewDescription,text:pastedPlan)
                                showChatGPT = false
                            } catch { chatError = error.localizedDescription }
                        }.disabled(pastedPlan.trimmed.isEmpty)
                    }
                }
                .navigationTitle("Use ChatGPT").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Close") { showChatGPT = false } } }
            }
        }
        .onDisappear { task?.cancel() }
    }
}

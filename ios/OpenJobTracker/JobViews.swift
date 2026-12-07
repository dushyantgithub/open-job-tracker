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
    private var filtersActive: Bool { !place.isEmpty || !source.isEmpty || options != SearchOptions() }

    var body: some View {
        let filtered = self.filtered
        List {
            if let state = model.state {
                NeuCard {
                    HStack(spacing:12) {
                        TextField("Search jobs", text:$query)
                            .focused($searchFocused).submitLabel(.search)
                            .onSubmit { searchFocused = false }
                            .accessibilityIdentifier("jobSearch")
                        Button("Filters", systemImage:"line.3.horizontal.decrease") {
                            searchFocused = false
                            showFilters = true
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(NeuButtonStyle(kind:filtersActive ? .primary : .secondary, compact:true))
                        .accessibilityValue(filtersActive ? "On" : "")
                    }
                }
                NeuCard(spacing:14) {
                    HStack(spacing:16) {
                        DraftDial(value:state.remaining)
                        VStack(alignment:.leading, spacing:3) {
                            Text("Drafts left").font(.headline)
                            Text("\(filtered.count) of \(jobs.count) jobs shown")
                                .font(.subheadline).foregroundStyle(Neu.textSecondary)
                        }
                        Spacer(minLength:0)
                    }
                    .accessibilityElement(children:.combine)
                    if state.active != nil || state.run.status == "blocked" || (!model.connected && !state.run.message.isEmpty) {
                        NeuNote(state.run.message)
                    }
                    if state.profile.resumeName == nil || state.profile.roles.isEmpty {
                        Button("Add Resume or Edit Profile",systemImage:"person.crop.circle") { openSettings() }
                            .buttonStyle(NeuButtonStyle())
                    }
                    Button("Find Jobs", systemImage: "magnifyingglass") {
                        Task { await model.send(.init(action:"discover")) }
                    }
                    .buttonStyle(NeuButtonStyle(kind:.primary))
                    .disabled(state.active != nil || state.profile.resumeName == nil || state.profile.roles.isEmpty || model.busy)
                    Button("Apply All (\(filtered.count))", systemImage: "tray.and.arrow.down") {
                        allIDs = filtered.map(\.id)
                        confirmAll = true
                    }
                    .buttonStyle(NeuButtonStyle())
                    .disabled(filtered.isEmpty || state.active != nil || filtered.count > state.remaining || model.busy)
                    if filtered.count > state.remaining, state.remaining > 0 {
                        NeuNote("Narrow your filters to prepare all visible jobs.")
                    }
                }
                if !model.connected {
                    NavigationLink("Browse Job Sources") { SourceDirectoryView(model:model) }
                        .neuRow()
                }
                if jobs.isEmpty {
                    NeuEmptyState(title:"No found jobs", systemImage:"briefcase", message:"Use Find Jobs to search with your saved profile.")
                        .neuRow()
                } else if filtered.isEmpty {
                    NeuEmptyState(title:"No matching jobs", systemImage:"magnifyingglass", message:"Change your search or clear your filters.")
                        .neuRow()
                }
                if !filtered.isEmpty { NeuHeading("Jobs") }
                ForEach(filtered) { job in
                    HStack(spacing:12) {
                        NavigationLink { JobDetail(model:model, initial:job, mode:.found) } label: { JobRow(job:job) }
                        Button("Apply") { Task { await model.send(.init(action:"mobile_prepare", jobIds:[job.id])) } }
                            .buttonStyle(NeuButtonStyle(kind:.secondary, compact:true))
                            .disabled(state.active != nil || state.remaining == 0 || model.busy)
                    }
                    .neuRow()
                }
            } else {
                LoadingRow()
            }
        }
        .confirmationDialog("Prepare \(allIDs.count) filtered applications?", isPresented:$confirmAll, titleVisibility:.visible) {
            Button(allIDs.count == 1 ? "Prepare 1 Draft" : "Prepare \(allIDs.count) Drafts") {
                let ids = allIDs
                Task { await model.send(.init(action:"mobile_prepare", jobIds:ids)) }
            }
        } message: { Text("Only the jobs visible when you tapped Apply All will be queued. You submit each application yourself.") }
        .neuScreen()
        .navigationTitle("Found Jobs")
        .refreshable { await model.refresh() }
        .sheet(isPresented:$showFilters) {
            NavigationStack {
                List {
                    NeuHeading("Results")
                    filterPicker("Location", selection:$place, values:jobs.map(\.place)).neuRow(.top, vertical:8)
                    filterPicker("Source", selection:$source, values:jobs.compactMap(\.discoverySource)).neuRow(.bottom, vertical:8)
                    SearchOptionsSection(options:$options)
                    Button("Clear Filters") { place = ""; source = ""; options = SearchOptions(); query = "" }
                        .buttonStyle(NeuButtonStyle(kind:.destructive))
                        .neuRow()
                }
                .neuScreen()
                .navigationTitle("Filters")
                .toolbar { ToolbarItem(placement:.confirmationAction) { Button("Done") { showFilters = false } } }
            }
        }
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

/// Shown while the tracker state is loading.
struct LoadingRow: View {
    var body: some View {
        ProgressView("Connecting to tracker…")
            .frame(maxWidth:.infinity)
            .padding(.vertical, 16)
            .neuRow()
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
                    let showMessage = state.active != nil || state.run.status == "blocked" || state.run.status == "paused"
                    NavigationLink {
                        DiscardedDraftList(model:model)
                    } label: {
                        LabeledContent("Discarded Drafts",value:String(state.discarded?.count ?? 0))
                    }
                    .neuRow(showMessage ? .top : .single)
                    if showMessage {
                        NeuNote(state.run.message).neuRow(.bottom)
                    }
                }
                if jobs.isEmpty {
                    NeuEmptyState(title:"No jobs here yet", systemImage:kind == .prepare ? "book" : "tray", message:kind.empty)
                        .neuRow()
                }
                ForEach(jobs) { job in
                    NavigationLink {
                        if kind == .prepare { InterviewView(model:model,job:job) }
                        else { JobDetail(model:model, initial:job, mode:kind == .pending ? .pending : .submitted) }
                    } label: {
                        JobRow(job:job, status:kind == .pending ? reviewStatus(job, state:state, phoneOnly:!model.connected) : nil)
                    }
                    .neuRow()
                }
            } else {
                LoadingRow()
            }
        }
        .confirmationDialog("Pause this run?", isPresented:$confirmPause, titleVisibility:.visible) {
            Button("Pause Run", role:.destructive) { Task { await model.send(.init(action:"pause"),path:"api/pause") } }
        }
        .neuScreen()
        .navigationTitle(kind.title)
        .refreshable { await model.refresh() }
        .toolbar {
            if kind == .pending, let active = model.state?.active, !["pausing"].contains(active.status),
               ["discover","mobile_prepare"].contains(active.purpose), model.state?.run.status != "awaiting_review" {
                Button("Pause", systemImage:"pause.circle") { confirmPause = true }.disabled(model.busy)
            }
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
                NeuEmptyState(title:"No discarded drafts", systemImage:"archivebox", message:"Drafts you discard stay here so you can reapply.")
                    .neuRow()
            }
            ForEach(drafts) { job in
                NavigationLink { JobDetail(model:model,initial:job,mode:.discarded) } label: {
                    JobRow(job:job,status:"Discarded")
                }
                .neuRow()
            }
        }
        .neuScreen()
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
            JobRow(job:job,status: mode == .discarded ? "Discarded" : nil).neuRow()
            if canQueue, let state = model.state {
                NeuCard {
                    Button(mode == .discarded ? "Reapply" : "Apply", systemImage:"tray.and.arrow.down") {
                        Task { if await model.send(.init(action:"mobile_prepare",jobIds:[job.id])) { dismiss() } }
                    }
                    .buttonStyle(NeuButtonStyle(kind:.primary))
                    .disabled(state.active != nil || state.remaining == 0 || model.busy || !job.postingIsOpen)
                    if mode == .discarded {
                        NeuNote("Start a new draft in Pending Review. You submit it yourself.")
                    }
                }
            }
            if !contacts.isEmpty {
                NeuHeading("Hiring contact")
                ForEach(Array(contacts.enumerated()), id:\.element.id) { index, contact in
                    Button {
                        hiringContact = contact
                    } label: {
                        VStack(alignment:.leading,spacing:4) {
                            Label("Email Hiring Manager",systemImage:"envelope")
                            Text(contact.address).font(.caption).foregroundStyle(Neu.textSecondary)
                        }
                    }
                    .buttonStyle(NeuButtonStyle(kind:.plain))
                    .accessibilityIdentifier("emailHiringManager")
                    .neuRow(.of(index, in:contacts.count), vertical:8)
                }
            }
            if let receipt = job.confirmation {
                NeuHeading("Employer confirmation")
                NeuCard(spacing:6) {
                    AIReplyText(text:receipt) { aiSelection = $0 }
                    if let appliedAt = job.appliedAt.flatMap(parseDate) {
                        Text(appliedAt.formatted(date:.abbreviated,time:.shortened)).font(.footnote).foregroundStyle(Neu.textSecondary)
                    }
                }
            }
            if mode == .pending, let state = model.state, state.pending.contains(where: {$0.id == job.id}) {
                NeuHeading("Application")
                NeuCard(spacing:14) {
                    StatusChip(reviewStatus(job,state:state,phoneOnly:!model.connected))
                    if !model.connected {
                        if job.browserApplication == true, let url = job.applicationURL ?? job.jobUrl {
                            Link(destination:url) { Label("Open Application in Browser",systemImage:"arrow.up.right.square") }
                                .buttonStyle(NeuButtonStyle(kind:.primary))
                            NeuNote("Sign in on the portal if required, then review and submit your application there.")
                        } else {
                            Button("Open Employer Form",systemImage:"arrow.up.right.square") {
                                employerForm = model.employerForm(job)
                                showEmployer = true
                            }
                            .buttonStyle(NeuButtonStyle(kind:.primary))
                            NeuNote("Use Autofill Draft on the employer form, review the answers, then submit yourself.")
                        }
                        Button("Record Employer Confirmation") { showReceipt = true }
                            .buttonStyle(NeuButtonStyle()).disabled(model.busy)
                        Button("Discard Draft",role:.destructive) { showDiscard = true }
                            .buttonStyle(NeuButtonStyle(kind:.destructive)).disabled(model.busy)
                    }
                    if let reason = job.reason { Text(reason).foregroundStyle(Neu.textSecondary) }
                    if job.status == "blocked" {
                        Button("Retry Preparation") {
                            Task { await model.send(.init(action:"mobile_prepare",jobIds:[job.id])) }
                        }
                        .buttonStyle(NeuButtonStyle(kind:.primary))
                        .disabled(state.active != nil || state.remaining == 0 || model.busy)
                    }
                    if let review = job.review, state.reviewing(job) {
                        Text(review.summary)
                        Text(review.instructions)
                        LabeledContent("Uploaded files", value:review.uploadedFiles.joined(separator:", "))
                        if let url = review.editableURL, !review.expired {
                            Link(destination:url) { Label("Open Filled Application",systemImage:"arrow.up.right.square") }
                                .buttonStyle(NeuButtonStyle(kind:.primary))
                            NeuNote("Review and edit the actual fields in your browser. Submit on the employer’s page, then record its receipt here.")
                        } else {
                            NeuNote(review.expired ? "Reopen the original employer session to check whether the draft or a receipt is still available." :
                                "Open the original prepared application from the desktop tracker.")
                        }
                        Button("Record Employer Confirmation") { showReceipt = true }
                            .buttonStyle(NeuButtonStyle()).disabled(model.busy)
                        Button("Discard Draft", role:.destructive) { showDiscard = true }
                            .buttonStyle(NeuButtonStyle(kind:.destructive)).disabled(model.busy)
                    }
                }
            }
            if let summary = job.fitSummary {
                NeuHeading("Why it matches")
                NeuCard { Text(summary) }
            }
            if let snippet = job.discoverySnippet, !snippet.isEmpty {
                NeuHeading("Search result excerpt")
                NeuCard { AIReplyText(text:snippet) { aiSelection = $0 } }
            }
            if let description = job.jobDescription {
                NeuHeading("Job description")
                NeuCard { AIReplyText(text:description,identifier:"replyableJobDescription") { aiSelection = $0 } }
            }
            NeuHeading("Posting")
            NeuCard(spacing:10) {
                let arrangement = WorkArrangement.detect(job)
                let visa = VisaSupport.detect(job)
                LabeledContent("Work arrangement",value:arrangement.label)
                NeuDivider()
                LabeledContent("Visa sponsorship",value:visa.status.label)
                if let evidence = visa.evidence { NeuNote(evidence) }
                if let salary = job.advertisedSalary {
                    NeuDivider()
                    LabeledContent("Compensation",value:salary)
                }
                if let source = job.discoverySource {
                    NeuDivider()
                    LabeledContent("Source",value:source)
                }
                if let url = job.jobUrl, url.scheme == "https", url.user == nil, url.password == nil {
                    NeuDivider()
                    Link(destination:url) {
                        let source = job.discoverySource.flatMap(PortalSearch.Source.init(rawValue:))
                        let name = job.browserApplication == true && source != .google ? source?.rawValue : nil
                        Label(name.map { "View on \($0)" } ?? "View Job Posting",systemImage:"arrow.up.right.square")
                    }
                    .buttonStyle(NeuButtonStyle(kind:.plain))
                }
            }
        }
        .confirmationDialog("Discard this draft?",isPresented:$showDiscard,titleVisibility:.visible) {
            Button("Discard Draft",role:.destructive) {
                Task { if await model.send(.init(action:"discard",id:job.id),path:"api/review") { dismiss() } }
            }
        } message: { Text("If you already submitted, record the employer confirmation instead.") }
        .neuScreen()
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
        List {
            JobRow(job:job).neuRow()
            NeuHeading("Employer receipt")
            NeuCard(spacing:14) {
                TextField("Confirmation text or receipt reference",text:$evidence,axis:.vertical)
                    .lineLimit(3...8).focused($evidenceFocused).accessibilityIdentifier("receiptEvidence")
                DatePicker("Submitted at",selection:$time,in:...Date())
                Button {
                    attested.toggle()
                    evidenceFocused = false
                } label: {
                    HStack(spacing:12) {
                        ZStack {
                            if attested {
                                RoundedRectangle(cornerRadius:8, style:.continuous).fill(Neu.accent)
                                Image(systemName:"checkmark").font(.subheadline.weight(.bold)).foregroundStyle(Neu.onAccent)
                            } else {
                                NeuInset(shape:RoundedRectangle(cornerRadius:8, style:.continuous), depth:0.7)
                            }
                        }
                        .frame(width:26, height:26)
                        Text("I submitted it and saw this confirmation").foregroundStyle(Neu.text)
                    }
                    .frame(maxWidth:.infinity, minHeight:44, alignment:.leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(attested ? "Confirmed" : "Unconfirmed")
                .accessibilityIdentifier("receiptAttestation")
            }
            NeuFootnote("Use the employer’s success page or confirmation email. A completed form alone doesn’t count.")
            Button("Save Confirmed Submission") {
                let action = TrackerAPI.Action(action:"record_submission",id:job.id,
                    confirmation:evidence,appliedAt:time.ISO8601Format(Date.ISO8601FormatStyle(includingFractionalSeconds:true)),confirmedByUser:attested)
                Task { if await model.send(action,path:"api/review") { dismiss() } }
            }
            .buttonStyle(NeuButtonStyle(kind:.primary))
            .disabled(!attested || evidence.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || model.busy)
            .neuRow()
        }
        .alert("Couldn’t Save Confirmation", isPresented: Binding(
            get: { model.error != nil }, set: { if !$0 { model.error = nil } }
        )) {
            Button("OK", role: .cancel) { model.error = nil }
        } message: { Text(model.error ?? "") }
        .neuScreen()
        .navigationTitle("Record Confirmation").navigationBarTitleDisplayMode(.inline)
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
            JobRow(job:job).neuRow()
            NeuHeading("Job description")
            NeuCard(spacing:14) {
                if let saved = results?.description ?? job.jobDescription, !saved.isEmpty {
                    AIReplyText(text:saved) { aiSelection = $0 }
                } else {
                    if let url = job.jobUrl, url.scheme == "https", url.user == nil, url.password == nil {
                        Link(destination:url) { Label("View Original Posting", systemImage:"arrow.up.right.square") }
                            .buttonStyle(NeuButtonStyle(kind:.plain))
                    }
                    TextField("Paste the job description",text:$description,axis:.vertical).lineLimit(4...10)
                }
                if let error { NeuError(error) }
                if task != nil { ProgressView(model.connected ? "Generating with Codex…" : "Building your practice plan…") }
                if results == nil {
                    Button("Generate Interview Plan",systemImage:"sparkles") {
                        task = Task {
                            defer { task = nil }
                            error = nil
                            do { results = try await model.interview(job,description:description.trimmingCharacters(in:.whitespacesAndNewlines)) }
                            catch { if !Task.isCancelled { self.error = error.localizedDescription } }
                        }
                    }
                    .buttonStyle(NeuButtonStyle(kind:.primary))
                    .disabled(task != nil || ((job.jobDescription ?? "").isEmpty && description.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty))
                }
            }
            if !model.connected {
                NeuHeading("ChatGPT")
                NeuCard {
                    Button("Prepare with ChatGPT",systemImage:"bubble.left.and.bubble.right") {
                        do {
                            prompt = try model.interviewPrompt(job,description:interviewDescription)
                            pastedPlan = ""
                            chatError = nil
                            showChatGPT = true
                        } catch { self.error = error.localizedDescription }
                    }
                    .buttonStyle(NeuButtonStyle())
                    .disabled(interviewDescription.trimmed.isEmpty)
                    NeuNote("Review the prompt, use your own ChatGPT account, then paste the result here.")
                }
            }
            if let results {
                NeuHeading("Likely questions and sample answers")
                ForEach(Array(results.questions.enumerated()),id:\.offset) { index, item in
                    VStack(alignment:.leading,spacing:8) {
                        Text(item.question).font(.headline)
                        Text(item.sampleAnswer)
                        if !item.resumeEvidence.isEmpty {
                            NeuNote("Resume evidence: “\(item.resumeEvidence)”")
                        }
                    }
                    .frame(maxWidth:.infinity, alignment:.leading)
                    .neuRow(.of(index, in:results.questions.count))
                }
                NeuHeading("Skills gaps")
                if results.gaps.isEmpty {
                    Text("No gaps identified from the supplied material.")
                        .frame(maxWidth:.infinity, alignment:.leading)
                        .neuRow()
                }
                ForEach(Array(results.gaps.enumerated()),id:\.offset) { index, item in
                    VStack(alignment:.leading,spacing:8) {
                        Text(item.requirement).font(.headline)
                        Text(item.assessment)
                        Text(item.practice).foregroundStyle(Neu.textSecondary)
                    }
                    .frame(maxWidth:.infinity, alignment:.leading)
                    .neuRow(.of(index, in:results.gaps.count))
                }
                NeuHeading("Preparation plan")
                ForEach(Array(results.plan.enumerated()),id:\.offset) { index, item in
                    VStack(alignment:.leading,spacing:8) {
                        Text(item.session + " · " + item.duration).font(.headline)
                        ForEach(Array(item.tasks.enumerated()),id:\.offset) { _, step in Text("• " + step) }
                        Label(item.deliverable,systemImage:"checkmark.seal.fill").foregroundStyle(Neu.Status.green)
                    }
                    .frame(maxWidth:.infinity, alignment:.leading)
                    .neuRow(.of(index, in:results.plan.count))
                }
            }
        }
        .neuScreen()
        .navigationTitle("Interview Prep").navigationBarTitleDisplayMode(.inline)
        .aiReplySheet(selection:$aiSelection)
        .sheet(isPresented:$showChatGPT) {
            NavigationStack {
                List {
                    NeuHeading("Review the prompt")
                    NeuCard(spacing:14) {
                        TextEditor(text:$prompt).neuWell(minHeight:170)
                        Button("Copy Prompt",systemImage:"doc.on.doc") {
                            UIPasteboard.general.setItems([["public.utf8-plain-text":prompt]],
                                options:[.localOnly:true,.expirationDate:Date().addingTimeInterval(900)])
                        }
                        .buttonStyle(NeuButtonStyle())
                        ShareLink(item:prompt) { Label("Share Prompt", systemImage:"square.and.arrow.up") }
                            .buttonStyle(NeuButtonStyle(kind:.plain))
                        Link(destination:URL(string:"https://chatgpt.com/")!) { Label("Open ChatGPT", systemImage:"arrow.up.right.square") }
                            .buttonStyle(NeuButtonStyle(kind:.plain))
                    }
                    NeuHeading("Import your plan")
                    NeuCard(spacing:14) {
                        TextField("Paste the ChatGPT response",text:$pastedPlan,axis:.vertical).lineLimit(4...12)
                        if let chatError { NeuError(chatError) }
                        Button("Save ChatGPT Plan") {
                            do {
                                results = try model.importInterview(job,description:interviewDescription,text:pastedPlan)
                                showChatGPT = false
                            } catch { chatError = error.localizedDescription }
                        }
                        .buttonStyle(NeuButtonStyle(kind:.primary))
                        .disabled(pastedPlan.trimmed.isEmpty)
                    }
                }
                .neuScreen()
                .navigationTitle("Use ChatGPT").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Close") { showChatGPT = false } } }
            }
        }
        .onDisappear { task?.cancel() }
    }
}

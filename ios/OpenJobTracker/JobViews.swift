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
                DeskSection {
                    HStack(spacing:10) {
                        TextField("Search jobs", text:$query)
                            .focused($searchFocused).submitLabel(.search)
                            .onSubmit { searchFocused = false }
                            .accessibilityIdentifier("jobSearch")
                        Button("Filters", systemImage:"line.3.horizontal.decrease") {
                            searchFocused = false
                            showFilters = true
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(DeskKeyStyle(kind:.ivory, compact:true))
                        .overlay(alignment:.topTrailing) {
                            if filtersActive {
                                Circle().fill(Skeuo.StampInk.red).frame(width:9, height:9)
                                    .overlay(Circle().strokeBorder(.white.opacity(0.7), lineWidth:1))
                                    .offset(x:3, y:-3)
                                    .accessibilityHidden(true)
                            }
                        }
                        .accessibilityValue(filtersActive ? "On" : "")
                    }
                }
                DeskSection {
                    VStack(alignment:.leading, spacing:14) {
                        HStack(spacing:14) {
                            Odometer(value:state.remaining)
                            VStack(alignment:.leading, spacing:3) {
                                Text("Drafts left").font(Skeuo.typed(18, .headline))
                                Text("\(filtered.count) of \(jobs.count) jobs shown")
                                    .font(.footnote).foregroundStyle(Skeuo.inkSoft)
                            }
                        }
                        .accessibilityElement(children:.combine)
                        if state.active != nil || state.run.status == "blocked" || (!model.connected && !state.run.message.isEmpty) {
                            MarginNote(state.run.message)
                        }
                        if state.profile.resumeName == nil || state.profile.roles.isEmpty {
                            Button("Add Resume or Edit Profile",systemImage:"person.crop.circle") { openSettings() }
                                .buttonStyle(DeskKeyStyle(kind:.ivory))
                        }
                        Button("Find Jobs", systemImage: "magnifyingglass") {
                            Task { await model.send(.init(action:"discover")) }
                        }
                        .buttonStyle(DeskKeyStyle())
                        .disabled(state.active != nil || state.profile.resumeName == nil || state.profile.roles.isEmpty || model.busy)
                        Button("Apply All (\(filtered.count))", systemImage: "tray.and.arrow.down") {
                            allIDs = filtered.map(\.id)
                            confirmAll = true
                        }
                        .buttonStyle(DeskKeyStyle(kind:.ivory))
                        .disabled(filtered.isEmpty || state.active != nil || filtered.count > state.remaining || model.busy)
                        if filtered.count > state.remaining, state.remaining > 0 {
                            MarginNote("Narrow your filters to prepare all visible jobs.")
                        }
                    }
                    .padding(.vertical, 8)
                    if !model.connected {
                        NavigationLink("Browse Job Sources") { SourceDirectoryView(model:model) }
                    }
                }
                if jobs.isEmpty {
                    Section {
                        DeskEmptyState(title:"No found jobs", systemImage:"briefcase", message:"Use Find Jobs to search with your saved profile.")
                    }.onIndexCard()
                } else if filtered.isEmpty {
                    Section {
                        DeskEmptyState(title:"No matching jobs", systemImage:"magnifyingglass", message:"Change your search or clear your filters.")
                    }.onIndexCard()
                }
                ForEach(filtered) { job in
                    Section {
                        HStack(spacing:8) {
                            NavigationLink { JobDetail(model:model, initial:job, mode:.found) } label: { JobRow(job:job) }
                            Button("Apply") { Task { await model.send(.init(action:"mobile_prepare", jobIds:[job.id])) } }
                                .buttonStyle(DeskKeyStyle(kind:.ivory, compact:true))
                                .disabled(state.active != nil || state.remaining == 0 || model.busy)
                        }
                    }
                    .onIndexCard()
                }
            } else {
                LoadingCard()
            }
        }
        .listSectionSpacing(.compact)
        .confirmationDialog("Prepare \(allIDs.count) filtered applications?", isPresented:$confirmAll, titleVisibility:.visible) {
            Button(allIDs.count == 1 ? "Prepare 1 Draft" : "Prepare \(allIDs.count) Drafts") {
                let ids = allIDs
                Task { await model.send(.init(action:"mobile_prepare", jobIds:ids)) }
            }
        } message: { Text("Only the jobs visible when you tapped Apply All will be queued. You submit each application yourself.") }
        .deskScreen()
        .navigationTitle("Found Jobs")
        .refreshable { await model.refresh() }
        .sheet(isPresented:$showFilters) {
            NavigationStack {
                Form {
                    DeskSection("Results") {
                        filterPicker("Location", selection:$place, values:jobs.map(\.place))
                        filterPicker("Source", selection:$source, values:jobs.compactMap(\.discoverySource))
                    }
                    SearchOptionsSection(options:$options)
                    DeskSection {
                        Button("Clear Filters") { place = ""; source = ""; options = SearchOptions(); query = "" }
                            .buttonStyle(DeskKeyStyle(kind:.ivory))
                    }
                }
                .deskScreen()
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
struct LoadingCard: View {
    var body: some View {
        Section {
            ProgressView("Connecting to tracker…")
                .tint(Skeuo.inkGreen)
                .frame(maxWidth:.infinity)
                .padding(.vertical, 18)
        }
        .onIndexCard()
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
                    DeskSection {
                        NavigationLink {
                            DiscardedDraftList(model:model)
                        } label: {
                            LabeledContent("Discarded Drafts",value:String(state.discarded?.count ?? 0))
                        }
                        if state.active != nil || state.run.status == "blocked" || state.run.status == "paused" {
                            MarginNote(state.run.message)
                        }
                    }
                }
                if jobs.isEmpty {
                    Section {
                        DeskEmptyState(title:"No jobs here yet", systemImage:kind == .prepare ? "book" : "tray", message:kind.empty)
                    }.onIndexCard()
                }
                ForEach(jobs) { job in
                    Section {
                        NavigationLink {
                            if kind == .prepare { InterviewView(model:model,job:job) }
                            else { JobDetail(model:model, initial:job, mode:kind == .pending ? .pending : .submitted) }
                        } label: {
                            JobRow(job:job, status:kind == .pending ? reviewStatus(job, state:state, phoneOnly:!model.connected) : nil)
                        }
                    }
                    .onIndexCard()
                }
            } else {
                LoadingCard()
            }
        }
        .listSectionSpacing(.compact)
        .confirmationDialog("Pause this run?", isPresented:$confirmPause, titleVisibility:.visible) {
            Button("Pause Run", role:.destructive) { Task { await model.send(.init(action:"pause"),path:"api/pause") } }
        }
        .deskScreen()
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
                Section {
                    DeskEmptyState(title:"No discarded drafts", systemImage:"archivebox", message:"Drafts you discard are kept here so you can reapply.")
                }.onIndexCard()
            }
            ForEach(drafts) { job in
                Section {
                    NavigationLink { JobDetail(model:model,initial:job,mode:.discarded) } label: {
                        JobRow(job:job,status:"Discarded")
                    }
                }
                .onIndexCard()
            }
        }
        .listSectionSpacing(.compact)
        .deskScreen()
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
        List {
            Section { JobRow(job:job,status: mode == .discarded ? "Discarded" : nil) }.onIndexCard()
            if canQueue, let state = model.state {
                DeskSection(footer:mode == .discarded ? "Start a new draft in Pending Review. You submit it yourself." : nil) {
                    Button(mode == .discarded ? "Reapply" : "Apply", systemImage:"tray.and.arrow.down") {
                        Task { if await model.send(.init(action:"mobile_prepare",jobIds:[job.id])) { dismiss() } }
                    }
                    .buttonStyle(DeskKeyStyle())
                    .disabled(state.active != nil || state.remaining == 0 || model.busy || !job.postingIsOpen)
                }
            }
            if let receipt = job.confirmation {
                DeskSection("Employer confirmation") {
                    Text(receipt).textSelection(.enabled)
                    if let appliedAt = job.appliedAt.flatMap(parseDate) {
                        Text(appliedAt.formatted(date:.abbreviated,time:.shortened)).foregroundStyle(Skeuo.inkSoft)
                    }
                }
            }
            if mode == .pending, let state = model.state, state.pending.contains(where: {$0.id == job.id}) {
                DeskSection("Application") {
                    Stamp(reviewStatus(job,state:state,phoneOnly:!model.connected))
                    if !model.connected {
                        if job.browserApplication == true, let url = job.applicationURL ?? job.jobUrl {
                            Link(destination:url) { Label("Open Application in Browser",systemImage:"arrow.up.right.square") }
                            MarginNote("Sign in on the portal if required, then review and submit your application there.")
                        } else {
                            Button("Open Employer Form",systemImage:"arrow.up.right.square") {
                                employerForm = model.employerForm(job)
                                showEmployer = true
                            }
                            .buttonStyle(DeskKeyStyle())
                            MarginNote("Use Autofill Draft on the employer form, review the answers, then submit yourself.")
                        }
                        Button("Record Employer Confirmation") { showReceipt = true }
                            .buttonStyle(DeskKeyStyle(kind:.ivory)).disabled(model.busy)
                        Button("Discard Draft",role:.destructive) { showDiscard = true }
                            .buttonStyle(DeskKeyStyle(kind:.enamel)).disabled(model.busy)
                    }
                    if let reason = job.reason { Text(reason).foregroundStyle(Skeuo.inkSoft) }
                    if job.status == "blocked" {
                        Button("Retry Preparation") {
                            Task { await model.send(.init(action:"mobile_prepare",jobIds:[job.id])) }
                        }
                        .buttonStyle(DeskKeyStyle())
                        .disabled(state.active != nil || state.remaining == 0 || model.busy)
                    }
                    if let review = job.review, state.reviewing(job) {
                        Text(review.summary)
                        Text(review.instructions)
                        LabeledContent("Uploaded files", value:review.uploadedFiles.joined(separator:", "))
                        if let url = review.editableURL, !review.expired {
                            Link(destination:url) { Label("Open Filled Application",systemImage:"arrow.up.right.square") }
                            MarginNote("Review and edit the actual fields in your browser. Submit on the employer’s page, then record its receipt here.")
                        } else {
                            MarginNote(review.expired ? "Reopen the original employer session to check whether the draft or a receipt is still available." :
                                "Open the original prepared application from the desktop tracker.")
                        }
                        Button("Record Employer Confirmation") { showReceipt = true }
                            .buttonStyle(DeskKeyStyle(kind:.ivory)).disabled(model.busy)
                        Button("Discard Draft", role:.destructive) { showDiscard = true }
                            .buttonStyle(DeskKeyStyle(kind:.enamel)).disabled(model.busy)
                    }
                }
            }
            if let summary = job.fitSummary { DeskSection("Why it matches") { Text(summary) } }
            if let snippet = job.discoverySnippet, !snippet.isEmpty {
                DeskSection("Search result excerpt") { Text(snippet).textSelection(.enabled) }
            }
            if let description = job.jobDescription { DeskSection("Job description") { Text(description).textSelection(.enabled) } }
            DeskSection("Posting") {
                let arrangement = WorkArrangement.detect(job)
                let visa = VisaSupport.detect(job)
                LabeledContent("Work arrangement",value:arrangement.label)
                LabeledContent("Visa sponsorship",value:visa.status.label)
                if let evidence = visa.evidence { MarginNote(evidence) }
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
        .listSectionSpacing(.compact)
        .confirmationDialog("Discard this draft?",isPresented:$showDiscard,titleVisibility:.visible) {
            Button("Discard Draft",role:.destructive) {
                Task { if await model.send(.init(action:"discard",id:job.id),path:"api/review") { dismiss() } }
            }
        } message: { Text("If you already submitted, record the employer confirmation instead.") }
        .deskScreen()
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
            Section { JobRow(job:job) }.onIndexCard()
            DeskSection("Employer receipt", footer:"Use the employer’s success page or confirmation email. A completed form alone doesn’t count.") {
                TextField("Confirmation text or receipt reference",text:$evidence,axis:.vertical)
                    .lineLimit(3...8).focused($evidenceFocused).accessibilityIdentifier("receiptEvidence")
                DatePicker("Submitted at",selection:$time,in:...Date())
                Button {
                    attested.toggle()
                    evidenceFocused = false
                } label: {
                    Label {
                        Text("I submitted it and saw this confirmation").foregroundStyle(Skeuo.ink)
                    } icon: {
                        Image(systemName:attested ? "checkmark.square.fill" : "square")
                            .foregroundStyle(attested ? Skeuo.inkGreen : Skeuo.inkSoft)
                    }
                    .frame(maxWidth:.infinity,alignment:.leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(attested ? "Confirmed" : "Unconfirmed")
                .accessibilityIdentifier("receiptAttestation")
            }
            DeskSection {
                Button("Save Confirmed Submission") {
                    let action = TrackerAPI.Action(action:"record_submission",id:job.id,
                        confirmation:evidence,appliedAt:time.ISO8601Format(Date.ISO8601FormatStyle(includingFractionalSeconds:true)),confirmedByUser:attested)
                    Task { if await model.send(action,path:"api/review") { dismiss() } }
                }
                .buttonStyle(DeskKeyStyle())
                .disabled(!attested || evidence.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || model.busy)
            }
        }
        .alert("Couldn’t Save Confirmation", isPresented: Binding(
            get: { model.error != nil }, set: { if !$0 { model.error = nil } }
        )) {
            Button("OK", role: .cancel) { model.error = nil }
        } message: { Text(model.error ?? "") }
        .deskScreen()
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

    private var interviewDescription: String {
        results?.description ?? job.jobDescription ?? description.trimmed
    }

    var body: some View {
        List {
            Section { JobRow(job:job) }.onIndexCard()
            DeskSection("Job description") {
                if let saved = results?.description ?? job.jobDescription, !saved.isEmpty {
                    Text(saved).textSelection(.enabled)
                } else {
                    if let url = job.jobUrl, url.scheme == "https", url.user == nil, url.password == nil {
                        Link("View Original Posting",destination:url)
                    }
                    TextField("Paste the job description",text:$description,axis:.vertical).lineLimit(4...10)
                }
                if let error { InkError(error) }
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
                    .buttonStyle(DeskKeyStyle())
                    .disabled(task != nil || ((job.jobDescription ?? "").isEmpty && description.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty))
                }
            }
            if !model.connected {
                DeskSection("ChatGPT") {
                    Button("Prepare with ChatGPT",systemImage:"bubble.left.and.bubble.right") {
                        do {
                            prompt = try model.interviewPrompt(job,description:interviewDescription)
                            pastedPlan = ""
                            chatError = nil
                            showChatGPT = true
                        } catch { self.error = error.localizedDescription }
                    }
                    .buttonStyle(DeskKeyStyle(kind:.ivory))
                    .disabled(interviewDescription.trimmed.isEmpty)
                    MarginNote("Review the prompt, use your own ChatGPT account, then paste the result here.")
                }
            }
            if let results {
                DeskSection("Likely questions and sample answers") {
                    ForEach(Array(results.questions.enumerated()),id:\.offset) { _, item in
                        VStack(alignment:.leading,spacing:8) {
                            Text(item.question).font(Skeuo.typed(17, .headline))
                            Text(item.sampleAnswer)
                            if !item.resumeEvidence.isEmpty {
                                MarginNote("Resume evidence: “\(item.resumeEvidence)”")
                            }
                        }.padding(.vertical,4)
                    }
                }
                DeskSection("Skills gaps") {
                    if results.gaps.isEmpty { Text("No gaps identified from the supplied material.") }
                    ForEach(Array(results.gaps.enumerated()),id:\.offset) { _, item in
                        VStack(alignment:.leading,spacing:8) {
                            Text(item.requirement).font(Skeuo.typed(17, .headline))
                            Text(item.assessment)
                            Text(item.practice).foregroundStyle(Skeuo.inkSoft)
                        }.padding(.vertical,4)
                    }
                }
                DeskSection("Preparation plan") {
                    ForEach(Array(results.plan.enumerated()),id:\.offset) { _, item in
                        VStack(alignment:.leading,spacing:8) {
                            Text(item.session + " · " + item.duration).font(Skeuo.typed(17, .headline))
                            ForEach(Array(item.tasks.enumerated()),id:\.offset) { _, step in Text("• " + step) }
                            Label(item.deliverable,systemImage:"checkmark.seal.fill").foregroundStyle(Skeuo.StampInk.green)
                        }.padding(.vertical,4)
                    }
                }
            }
        }
        .listSectionSpacing(.compact)
        .deskScreen()
        .navigationTitle("Interview Prep").navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented:$showChatGPT) {
            NavigationStack {
                Form {
                    DeskSection("Review the prompt") {
                        TextEditor(text:$prompt).inkWell(minHeight:170)
                        Button("Copy Prompt",systemImage:"doc.on.doc") {
                            UIPasteboard.general.setItems([["public.utf8-plain-text":prompt]],
                                options:[.localOnly:true,.expirationDate:Date().addingTimeInterval(900)])
                        }
                        .buttonStyle(DeskKeyStyle(kind:.ivory))
                        ShareLink("Share Prompt",item:prompt)
                        Link("Open ChatGPT",destination:URL(string:"https://chatgpt.com/")!)
                    }
                    DeskSection("Import your plan") {
                        TextField("Paste the ChatGPT response",text:$pastedPlan,axis:.vertical).lineLimit(4...12)
                        if let chatError { InkError(chatError) }
                        Button("Save ChatGPT Plan") {
                            do {
                                results = try model.importInterview(job,description:interviewDescription,text:pastedPlan)
                                showChatGPT = false
                            } catch { chatError = error.localizedDescription }
                        }
                        .buttonStyle(DeskKeyStyle())
                        .disabled(pastedPlan.trimmed.isEmpty)
                    }
                }
                .deskScreen()
                .navigationTitle("Use ChatGPT").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Close") { showChatGPT = false } } }
            }
        }
        .onDisappear { task?.cancel() }
    }
}

import SwiftUI

@main
struct OpenJobTrackerApp: App {
    init() { Neu.installChrome() }

    var body: some Scene {
        WindowGroup { RootView() }
    }
}

/// Applies the chosen theme and plays the launch animation over the app.
struct RootView: View {
    @AppStorage(AppTheme.storageKey) private var theme: AppTheme = .system
    @State private var showSplash = true

    var body: some View {
        ZStack {
            TrackerView()
            if showSplash {
                SplashView { withAnimation(.easeOut(duration:0.35)) { showSplash = false } }
                    .transition(.opacity)
                    .zIndex(1)
                    // Touches and accessibility go to the app underneath, so the splash never blocks it.
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .preferredColorScheme(theme.colorScheme)
        .onChange(of:theme, initial:true) { _, value in value.apply() }
    }
}

@MainActor
final class TrackerModel: ObservableObject {
    @Published private(set) var state: TrackerState?
    @Published private(set) var connected = false
    @Published private(set) var busy = false
    @Published private(set) var phone: PhoneWorkspace
    @Published var error: String?
    private var api = Pairing.load().map(TrackerAPI.init)
    private var phoneLoaded = false
    private var checked = 0
    private var forms: [String: EmployerForm] = [:]
    private var ready: Set<String> = []
    private static let workspaceKey = "UseMacWorkspace"
    var address: String { api?.pairing.origin.absoluteString ?? "" }
    var macPaired: Bool { api != nil }

    init() {
        phone = PhoneWorkspace()
        loadPhone()
        connected = api != nil && UserDefaults.standard.bool(forKey:Self.workspaceKey)
        if connected { state = nil }
    }

    private func loadPhone() {
        do {
            phone = try PhoneStorage.load()
            phoneLoaded = true
        } catch {
            self.error = "Couldn’t open your saved iPhone workspace. Unlock your iPhone and try again."
        }
        state = phone.state(ready:ready)
    }

    func connect(address: String, key: String) async -> Bool {
        guard !busy else { return false }
        busy = true
        defer { busy = false }
        do {
            let pairing = try Pairing(address: address, key: key)
            let candidate = TrackerAPI(pairing: pairing)
            let latest = try await candidate.state()
            try pairing.save()
            checked += 1
            api = candidate
            state = latest
            connected = true
            UserDefaults.standard.set(true,forKey:Self.workspaceKey)
            error = nil
            return true
        } catch { self.error = error.localizedDescription; return false }
    }

    func switchToPhone() {
        checked += 1
        connected = false
        UserDefaults.standard.set(false,forKey:Self.workspaceKey)
        if !phoneLoaded { loadPhone() }
        state = phone.state(ready:ready)
    }

    func switchToMac() async -> Bool {
        guard let api else { return false }
        return await connect(address:api.pairing.origin.absoluteString,key:api.pairing.key)
    }

    func forgetMac() {
        do {
            try Pairing.remove()
            api = nil
            switchToPhone()
        } catch { self.error = error.localizedDescription }
    }

    func refresh(showError: Bool = true) async {
        guard connected, let api else {
            if !phoneLoaded { loadPhone() }
            return
        }
        checked += 1
        let request = checked
        do {
            let latest = try await api.state()
            if request == checked && !Task.isCancelled { state = latest; error = nil }
        } catch {
            if request == checked && showError && !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    private func updatePhone(_ change: (inout PhoneWorkspace) throws -> Void) throws {
        if !phoneLoaded { loadPhone() }
        guard phoneLoaded else { throw TrackerError.message("Your iPhone workspace could not be opened.") }
        var updated = phone
        try change(&updated)
        try PhoneStorage.save(updated)
        phone = updated
        if !connected { state = phone.state(ready:ready) }
    }

    @discardableResult
    func saveProfile(_ profile: PhoneProfile) -> Bool {
        do {
            try updatePhone {
                if $0.profile.targetRoles != profile.targetRoles || $0.profile.targetLocations != profile.targetLocations ||
                    $0.profile.searchOptions != profile.searchOptions {
                    $0.discoveryPage = nil
                    $0.portalSearchCursors = nil
                }
                $0.profile = profile
            }
            return true
        }
        catch { self.error = error.localizedDescription; return false }
    }

    func importResume(_ url: URL) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let resume = try await Task.detached(priority:.userInitiated) {
                try PhoneResume.read(url:url)
            }.value
            try updatePhone { workspace in
                workspace.resume = resume
                if workspace.profile.targetRoles.isEmpty {
                    workspace.profile.roles = resume.suggestedRoles.joined(separator:", ")
                }
            }
        } catch { self.error = error.localizedDescription }
    }

    func addBoard(company: String, address: String) -> Bool {
        do {
            let board = try EmployerBoard(company:company,address:address)
            try updatePhone { workspace in
                guard !workspace.boards.contains(where:{ $0.id == board.id }) else { throw TrackerError.message("This board is already on your list.") }
                guard workspace.boards.count < 12 else { throw TrackerError.message("Choose up to 12 boards.") }
                workspace.boards.append(board)
                workspace.disabledSources?.remove(board.id)
            }
            return true
        } catch { self.error = error.localizedDescription; return false }
    }

    func removeBoard(_ board: EmployerBoard) {
        do {
            try updatePhone {
                $0.boards.removeAll { $0.id == board.id }
                var disabled = $0.disabledSources ?? []
                disabled.insert(board.id)
                $0.disabledSources = disabled
                $0.jobs.removeAll { $0.sourceID == board.id && $0.status == "discovered" }
            }
        } catch { self.error = error.localizedDescription }
    }

    func setBoardEnabled(_ board: EmployerBoard, enabled: Bool) {
        do {
            try updatePhone {
                var disabled = $0.disabledSources ?? []
                if enabled { disabled.remove(board.id) } else { disabled.insert(board.id) }
                $0.disabledSources = disabled
                if !enabled { $0.jobs.removeAll { $0.sourceID == board.id && $0.status == "discovered" } }
            }
        } catch { self.error = error.localizedDescription }
    }

    func savePosting(_ input: SavedPosting) throws {
        let posting = try input.job()
        try updatePhone { workspace in
            guard let url = posting.jobUrl, !workspace.jobs.contains(where: {
                $0.jobUrl.map(canonicalPosting) == canonicalPosting(url)
            }) else { throw TrackerError.message("This posting is already in your tracker.") }
            workspace.merge([posting],searched:[])
        }
    }

    func loadPostingDetails(_ job: Job) async {
        guard !connected else { return }
        let enriched = await BoardSearch.enrichSmartRecruiters(job)
        guard enriched.jobDescription != job.jobDescription else { return }
        try? updatePhone { workspace in
            guard let index = workspace.jobs.firstIndex(where:{ $0.id == job.id }) else { return }
            workspace.jobs[index].jobDescription = enriched.jobDescription
            workspace.jobs[index].visaSupport = enriched.visaSupport
            workspace.jobs[index].visaEvidence = enriched.visaEvidence
        }
    }

    private func discover() async throws {
        guard let resume = phone.resume, !phone.profile.targetRoles.isEmpty else {
            throw TrackerError.message("Add a resume and target roles in Settings first.")
        }
        let profile = phone.profile
        let pinnedBoards = phone.enabledBoards
        let page = phone.discoveryPage ?? 0
        async let portalResults = PortalSearch.search(profile:profile,resume:resume,page:page,
                                                       cursors:phone.portalSearchCursors ?? [:],key:PortalSearchKey.load())
        let directory = try? await PublicBoardDirectory.load()
        let excluded = Set(pinnedBoards.map(\.id)).union(phone.disabledSources ?? [])
        let publicBoards = directory?.boards(page:page,excluding:excluded) ?? []
        let searched = await BoardSearch.search(profile:profile,resume:resume,boards:pinnedBoards + publicBoards)
        let portals = await portalResults
        try updatePhone {
            let refreshed = searched.searched.union(portals.flatMap(\.refreshed))
            $0.merge(searched.jobs + portals.flatMap(\.jobs),searched:refreshed)
            var cursors = $0.portalSearchCursors ?? [:]
            for result in portals {
                for (query,cursor) in result.continuation { cursors[query] = cursor.isEmpty ? nil : cursor }
            }
            $0.portalSearchCursors = cursors
            if !refreshed.isEmpty || portals.contains(where: { !$0.continuation.isEmpty }) {
                $0.discoveryPage = (page % 1_000_000) + 1
            }
            let missed = searched.unavailable.count
            let completed = portals.filter { !$0.continuation.isEmpty && !$0.incomplete }.map(\.source.rawValue)
            let incomplete = portals.filter(\.incomplete).map(\.source.rawValue)
            let checked = ["\(searched.searched.count) company feeds"] + completed
            var notes = ["\($0.found.count) matches. Searched \(checked.joined(separator:", "))."]
            if missed > 0 { notes.append("\(missed) company feeds unavailable.") }
            if directory == nil { notes.append("Public company directory unavailable.") }
            if !incomplete.isEmpty { notes.append("Incomplete search on \(incomplete.joined(separator:", ")).") }
            $0.lastMessage = notes.joined(separator:" ")
        }
    }

    @discardableResult
    func send(_ action: TrackerAPI.Action, path: String = "api/mobile") async -> Bool {
        guard !busy else { return false }
        busy = true
        defer { busy = false }
        do {
            if connected, let api {
                let _: TrackerAPI.Acknowledgement = try await api.call(path, action)
                await refresh()
            } else {
                switch action.action {
                case "discover":
                    try await discover()
                case "mobile_prepare":
                    try updatePhone { try $0.queue(action.jobIds ?? []) }
                case "record_submission":
                    let id = action.id ?? ""
                    try updatePhone {
                        try $0.record(id,receipt:action.confirmation ?? "",at:action.appliedAt.flatMap(parseDate),attested:action.confirmedByUser == true)
                    }
                    forms[id] = nil
                    ready.remove(id)
                case "discard":
                    let id = action.id ?? ""
                    try updatePhone { try $0.discard(id) }
                    forms[id] = nil
                    ready.remove(id)
                default:
                    throw TrackerError.message("This action is unavailable in the iPhone workspace.")
                }
            }
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    func employerForm(_ job: Job) -> EmployerForm {
        if let existing = forms[job.id] { return existing }
        let form = EmployerForm(job:job, board:phone.boards.first { $0.id == job.sourceID }) { [weak self] isReady in
            guard let self, self.phone.queued.contains(where: { $0.id == job.id && $0.queuedAt == job.queuedAt }) else { return }
            if isReady { self.ready.insert(job.id) } else { self.ready.remove(job.id) }
            if !self.connected { self.state = self.phone.state(ready:self.ready) }
        }
        // Keep ready checks tied to a retained, live form. Closing the app clears them.
        if forms.count >= 4, let first = forms.keys.first {
            forms.removeValue(forKey:first)
            ready.remove(first)
            state = phone.state(ready:ready)
        }
        forms[job.id] = form
        return form
    }

    func interview(_ job: Job, description: String) async throws -> InterviewPlan {
        if connected, let api {
            return try await api.call("api/interview", .init(id:job.id, description:description.isEmpty ? nil : description))
        }
        if let plan = phone.interviews[job.id], description.isEmpty || plan.description == description { return plan }
        let jd = description.isEmpty ? job.jobDescription ?? "" : description
        guard let resume = phone.resume else { throw TrackerError.message("Add your resume first.") }
        let plan = try PhoneInterview.make(job:job,description:jd,resume:resume.text)
        try updatePhone { $0.interviews[job.id] = plan }
        return plan
    }

    func interviewPrompt(_ job: Job, description: String) throws -> String {
        guard let resume = phone.resume else { throw TrackerError.message("Add your resume first.") }
        return try PhoneInterview.prompt(job:job,description:description,resume:resume.text,roles:phone.profile.targetRoles)
    }

    func importInterview(_ job: Job, description: String, text: String) throws -> InterviewPlan {
        guard let resume = phone.resume else { throw TrackerError.message("Add your resume first.") }
        let plan = try PhoneInterview.parse(text,description:description,resume:resume.text)
        try updatePhone { $0.interviews[job.id] = plan }
        return plan
    }
}

struct TrackerView: View {
    enum Tab: Hashable { case found, pending, submitted, prepare, settings }
    @StateObject private var model = TrackerModel()
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab: Tab = .found

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack { FoundView(model:model, openSettings:{ tab = .settings }) }
                .tabItem { Label("Found Jobs", systemImage:"magnifyingglass") }.tag(Tab.found)
            NavigationStack { JobList(model:model,kind:.pending) }
                .tabItem { Label("Review",systemImage:"tray.full") }.tag(Tab.pending)
            NavigationStack { JobList(model:model,kind:.submitted) }
                .tabItem { Label("Submitted",systemImage:"checkmark.circle") }.tag(Tab.submitted)
            NavigationStack { JobList(model:model,kind:.prepare) }
                .tabItem { Label("Prepare",systemImage:"book") }.tag(Tab.prepare)
            NavigationStack { SettingsView(model:model) { tab = .found } }
                .tabItem { Label("Settings",systemImage:"gearshape") }.tag(Tab.settings)
        }
        .tint(Neu.accent)
        .fontDesign(.rounded)
        .task(id: PollingKey(connected:model.connected,active:scenePhase == .active)) {
            guard scenePhase == .active else { return }
            await model.refresh()
            guard model.connected else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for:.seconds(7)) } catch { return }
                if !model.busy { await model.refresh(showError:false) }
            }
        }
        .alert(AppBrand.name, isPresented:Binding(
            get:{ model.error != nil },set:{ if !$0 { model.error = nil } }
        )) {
            Button("OK",role:.cancel) { model.error = nil }
        } message: { Text(model.error ?? "") }
    }

    private struct PollingKey: Equatable { let connected: Bool; let active: Bool }
}

struct JobRow: View {
    let job: Job
    var status: String? = nil

    var body: some View {
        HStack(alignment:.top, spacing:14) {
            CompanyBadge(name:job.company)
            VStack(alignment:.leading, spacing:4) {
                Text(job.title).font(.headline).foregroundStyle(Neu.text)
                Text(job.company).font(.subheadline.weight(.medium)).foregroundStyle(Neu.text)
                let arrangement = WorkArrangement.detect(job)
                Text(job.place + (arrangement == .unknown ? "" : " · " + arrangement.label))
                    .font(.footnote).foregroundStyle(Neu.textSecondary)
                if VisaSupport.detect(job).status == .confirmed {
                    Label("Sponsorship offered",systemImage:"checkmark.seal.fill")
                        .font(.caption.weight(.semibold)).foregroundStyle(Neu.Status.green)
                }
                if let status {
                    StatusChip(status).padding(.top, 4)
                }
            }
            .frame(maxWidth:.infinity, alignment:.leading)
        }
    }
}

extension Color {
    static let trackerAccent = Neu.accent
}

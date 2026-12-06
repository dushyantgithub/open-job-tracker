import SwiftUI

@main
struct OpenJobTrackerApp: App {
    var body: some Scene {
        WindowGroup { TrackerView() }
    }
}

@MainActor
final class TrackerModel: ObservableObject {
    @Published private(set) var state: TrackerState?
    @Published private(set) var connected = false
    @Published private(set) var busy = false
    @Published var error: String?
    private var api = Pairing.load().map(TrackerAPI.init)
    var address: String { api?.pairing.origin.absoluteString ?? "" }
    private var checked = 0

    init() { connected = api != nil }

    func connect(address: String, key: String) async -> Bool {
        guard !busy else { return false }
        busy = true
        defer { busy = false }
        do {
            let pairing = try Pairing(address: address, key: key)
            let candidate = TrackerAPI(pairing: pairing)
            let state = try await candidate.state()
            try pairing.save()
            checked += 1
            api = candidate
            self.state = state
            connected = true
            error = nil
            return true
        } catch { self.error = error.localizedDescription; return false }
    }

    func disconnect() {
        do {
            try Pairing.remove()
            checked += 1
            state = nil
            api = nil
            connected = false
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    func refresh(showError: Bool = true) async {
        guard let api else { return }
        checked += 1
        let request = checked
        do {
            let latest = try await api.state()
            if request == checked && !Task.isCancelled { state = latest; error = nil }
        } catch {
            if request == checked && showError && !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    @discardableResult
    func send(_ action: TrackerAPI.Action, path: String = "api/mobile") async -> Bool {
        guard let api, !busy else { return false }
        busy = true
        defer { busy = false }
        do {
            let _: TrackerAPI.Acknowledgement = try await api.call(path, action)
            await refresh()
            return true
        } catch {
            let message = error.localizedDescription
            await refresh(showError: false)
            self.error = message
            return false
        }
    }

    func interview(_ job: Job, description: String) async throws -> InterviewPlan {
        guard let api else { throw TrackerError.message("Pair with your private bridge first.") }
        return try await api.call("api/interview", .init(id:job.id, description:description.isEmpty ? nil : description))
    }
}

struct TrackerView: View {
    enum Tab: Hashable { case found, pending, submitted, prepare, settings }
    @StateObject private var model = TrackerModel()
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab: Tab = .found

    var body: some View {
        Group {
            if model.connected {
                TabView(selection: $tab) {
                    NavigationStack { FoundView(model: model) }
                        .tabItem { Label("Found Jobs", systemImage: "magnifyingglass") }.tag(Tab.found)
                    NavigationStack { JobList(model: model, kind: .pending) }
                        .tabItem { Label("Review", systemImage: "tray.full") }.tag(Tab.pending)
                    NavigationStack { JobList(model: model, kind: .submitted) }
                        .tabItem { Label("Submitted", systemImage: "checkmark.circle") }.tag(Tab.submitted)
                    NavigationStack { JobList(model: model, kind: .prepare) }
                        .tabItem { Label("Prepare", systemImage: "book") }.tag(Tab.prepare)
                    NavigationStack { SettingsView(model: model) { tab = .found } }
                        .tabItem { Label("Settings", systemImage: "gearshape") }.tag(Tab.settings)
                }
            } else {
                NavigationStack { SettingsView(model: model) { tab = .found } }
            }
        }
        .tint(.trackerAccent)
        .task(id: PollingKey(connected: model.connected, active: scenePhase == .active)) {
            guard model.connected, scenePhase == .active else { return }
            await model.refresh()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(7)) } catch { return }
                if !model.busy { await model.refresh(showError: false) }
            }
        }
        .alert("Job Tracker", isPresented: Binding(
            get: { model.error != nil }, set: { if !$0 { model.error = nil } }
        )) {
            Button("OK", role: .cancel) { model.error = nil }
        } message: { Text(model.error ?? "") }
    }

    private struct PollingKey: Equatable { let connected: Bool; let active: Bool }
}

struct SettingsView: View {
    @ObservedObject var model: TrackerModel
    var onConnect: () -> Void
    @State private var address = ""
    @State private var key = ""
    @FocusState private var focus: Field?
    private enum Field { case address, key }

    var body: some View {
        Form {
            Section("Private bridge") {
                TextField("HTTPS address", text: $address)
                    .textContentType(.URL).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($focus, equals:.address)
                    .accessibilityIdentifier("bridgeAddress")
                SecureField("Pairing key", text: $key)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($focus, equals:.key)
                    .accessibilityIdentifier("bridgeKey")
                Button(model.connected ? "Update Connection" : "Connect") {
                    focus = nil
                    Task {
                        if await model.connect(address: address, key: key.trimmingCharacters(in: .whitespacesAndNewlines)) {
                            key = ""
                            onConnect()
                        }
                    }
                }
                .disabled(address.isEmpty || key.isEmpty || model.busy)
                if model.connected {
                    Button("Disconnect", role: .destructive) { model.disconnect(); key = "" }
                        .disabled(model.busy)
                }
            }
            if let profile = model.state?.profile {
                Section("Search profile") {
                    LabeledContent("Resume", value: profile.resumeName ?? "Add on desktop")
                    if !profile.roles.isEmpty { LabeledContent("Roles", value: profile.roles.joined(separator: ", ")) }
                    if !profile.locations.isEmpty { LabeledContent("Regions", value: profile.locations.joined(separator: ", ")) }
                    if !profile.sources.isEmpty { LabeledContent("Sources", value: profile.sources.joined(separator: ", ")) }
                    Text("Edit your resume and search preferences in the desktop tracker.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Open Job Tracker")
        .onAppear { if address.isEmpty { address = model.address } }
    }
}

struct JobRow: View {
    let job: Job
    var status: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(job.title).font(.headline)
            Text(job.company).font(.subheadline)
            Text(job.place + (job.workMode.map { " · " + $0 } ?? ""))
                .font(.footnote).foregroundStyle(.secondary)
            if let status {
                Text(status).font(.caption.weight(.semibold))
                    .foregroundStyle(Color.trackerAccent).padding(.horizontal, 9).padding(.vertical, 4)
                    .background(Color.trackerAccent.opacity(0.12), in: Capsule())
            }
        }
        .padding(.vertical, 5)
    }
}

extension Color {
    static let trackerAccent = Color(red: 11.0/255, green: 105.0/255, blue: 90.0/255)
}

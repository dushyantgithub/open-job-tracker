import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var model: TrackerModel
    var onConnect: () -> Void
    @State private var importing = false

    var body: some View {
        Form {
            if model.connected {
                DeskSection("Mac workspace") {
                    Button("Use iPhone Workspace") { model.switchToPhone(); onConnect() }
                        .buttonStyle(DeskKeyStyle(kind:.ivory))
                    if let profile = model.state?.profile {
                        LabeledContent("Mac resume",value:profile.resumeName ?? "None")
                        if !profile.roles.isEmpty { LabeledContent("Roles",value:profile.roles.joined(separator:", ")) }
                    }
                }
            }
            DeskSection("iPhone Resume", footer:"Choose a text PDF, TXT, or Markdown file. Up to 1 MiB.") {
                if let resume = model.phone.resume { LabeledContent("Saved on iPhone",value:resume.filename) }
                Button(model.phone.resume == nil ? "Upload Resume" : "Replace Resume",systemImage:"doc.badge.plus") {
                    if model.connected { model.switchToPhone() }
                    importing = true
                }
                .buttonStyle(DeskKeyStyle(kind:model.phone.resume == nil ? .brass : .ivory))
                .accessibilityIdentifier("uploadPhoneResume")
                .disabled(model.busy)
            }
            DeskSection("Search & application profile") {
                NavigationLink {
                    PhoneProfileView(model:model)
                } label: {
                    LabeledContent("Edit iPhone Profile", value:model.phone.profile.targetRoles.isEmpty ? "Add roles" : "")
                }
                .disabled(model.busy)
                if !model.phone.profile.targetRoles.isEmpty {
                    LabeledContent("Roles",value:model.phone.profile.targetRoles.joined(separator:", "))
                }
            }
            DeskSection("Where to search") {
                NavigationLink {
                    SourceDirectoryView(model:model)
                } label: {
                    LabeledContent("Job Sources",value:"\(model.phone.enabledBoards.count) feeds")
                }
            }
            DeskSection("Optional desktop connection",
                        footer:model.connected ? nil : "The iPhone workspace works with the Mac off. Mac and iPhone workspaces have separate job histories.") {
                NavigationLink("Mac Workspace") { MacConnectionView(model:model,onConnect:onConnect) }
            }
        }
        .deskScreen()
        .navigationTitle("Settings")
        .fileImporter(isPresented:$importing,allowedContentTypes:[.pdf,.plainText,UTType(filenameExtension:"md") ?? .plainText]) { result in
            switch result {
            case .success(let url): Task { await model.importResume(url) }
            case .failure(let error): model.error = error.localizedDescription
            }
        }

    }
}

private struct PhoneProfileView: View {
    @ObservedObject var model: TrackerModel
    @State private var profile: PhoneProfile
    @State private var search: SearchOptions
    @Environment(\.dismiss) private var dismiss

    init(model: TrackerModel) {
        self.model = model
        _profile = State(initialValue:model.phone.profile)
        _search = State(initialValue:model.phone.profile.searchOptions ?? SearchOptions())
    }

    var body: some View {
        Form {
            DeskSection("Job search") {
                TextField("Target roles, separated by commas",text:$profile.roles,axis:.vertical).accessibilityIdentifier("phoneRoles")
                TextField("Additional location keywords (optional)",text:$profile.locations,axis:.vertical)
                Stepper("Draft limit: \(profile.batchLimit)",value:$profile.batchLimit,in:1...min(100,profile.totalLimit))
                Stepper("Total application limit: \(profile.totalLimit)",value:$profile.totalLimit,in:max(profile.batchLimit,model.phone.submitted.count)...1000,step:1)
            }
            SearchOptionsSection(options:$search)
            DeskSection("Contact fields for draft forms") {
                TextField("First name",text:$profile.givenName).textContentType(.givenName)
                TextField("Last name",text:$profile.familyName).textContentType(.familyName)
                TextField("Email",text:$profile.email).textContentType(.emailAddress).keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Phone",text:$profile.phone).textContentType(.telephoneNumber).keyboardType(.phonePad)
                TextField("Current city",text:$profile.city)
                TextField("LinkedIn URL",text:$profile.linkedin).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Portfolio URL",text:$profile.portfolio).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            DeskSection("Saved application answers",
                        footer:"Enter one exact application question and answer per line. The app fills matching fields from these answers on your iPhone.") {
                TextField("Question: Answer",text:Binding(get:{ profile.applicationFacts ?? "" },set:{ profile.applicationFacts = String($0.prefix(8000)) }),axis:.vertical)
                    .lineLimit(3...8)
            }
        }
        .deskScreen()
        .navigationTitle("iPhone Profile")
        .toolbar {
            ToolbarItem(placement:.confirmationAction) { Button("Save") {
                profile.searchOptions = search
                if model.saveProfile(profile) { dismiss() }
            } }
        }
    }
}

private struct MacConnectionView: View {
    @ObservedObject var model: TrackerModel
    let onConnect: () -> Void
    @State private var address = ""
    @State private var key = ""
    @FocusState private var focus: Field?
    private enum Field { case address, key }

    var body: some View {
        Form {
            DeskSection("Private bridge") {
                if model.macPaired && !model.connected {
                    Button("Use Saved Mac Workspace") { Task { if await model.switchToMac() { onConnect() } } }
                        .buttonStyle(DeskKeyStyle(kind:.ivory))
                }
                TextField("HTTPS address",text:$address)
                    .textContentType(.URL).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($focus,equals:.address).accessibilityIdentifier("bridgeAddress")
                SecureField("Pairing key",text:$key)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($focus,equals:.key).accessibilityIdentifier("bridgeKey")
                Button("Connect") {
                    focus = nil
                    Task {
                        if await model.connect(address:address,key:key.trimmed) {
                            key = ""
                            onConnect()
                        }
                    }
                }
                .buttonStyle(DeskKeyStyle())
                .disabled(address.isEmpty || key.isEmpty || model.busy)
                if model.macPaired {
                    Button("Forget Mac Connection",role:.destructive) { model.forgetMac(); address = ""; key = "" }
                        .buttonStyle(DeskKeyStyle(kind:.enamel))
                }
            }
        }
        .deskScreen()
        .navigationTitle("Mac Workspace")
        .onAppear { address = model.address }
    }
}

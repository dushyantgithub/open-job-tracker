import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var model: TrackerModel
    var onConnect: () -> Void
    @State private var importing = false
    @AppStorage(AppTheme.storageKey) private var theme: AppTheme = .system

    var body: some View {
        List {
            if model.connected {
                NeuHeading("Mac workspace")
                NeuCard(spacing:12) {
                    if let profile = model.state?.profile {
                        LabeledContent("Mac resume",value:profile.resumeName ?? "None")
                        if !profile.roles.isEmpty {
                            NeuDivider()
                            LabeledContent("Roles",value:profile.roles.joined(separator:", "))
                        }
                    }
                    Button("Use iPhone Workspace") { model.switchToPhone(); onConnect() }
                        .buttonStyle(NeuButtonStyle())
                }
            }
            NeuHeading("iPhone Resume")
            NeuCard(spacing:12) {
                if let resume = model.phone.resume {
                    LabeledContent("Saved on iPhone",value:resume.filename)
                }
                Button(model.phone.resume == nil ? "Upload Resume" : "Replace Resume",systemImage:"doc.badge.plus") {
                    if model.connected { model.switchToPhone() }
                    importing = true
                }
                .buttonStyle(NeuButtonStyle(kind:model.phone.resume == nil ? .primary : .secondary))
                .accessibilityIdentifier("uploadPhoneResume")
                .disabled(model.busy)
            }
            NeuFootnote("Choose a text PDF, TXT, or Markdown file. Up to 1 MiB.")
            NeuHeading("Search & application profile")
            NavigationLink {
                PhoneProfileView(model:model)
            } label: {
                LabeledContent("Edit iPhone Profile", value:model.phone.profile.targetRoles.isEmpty ? "Add roles" : "")
            }
            .disabled(model.busy)
            .neuRow(model.phone.profile.targetRoles.isEmpty ? .single : .top)
            if !model.phone.profile.targetRoles.isEmpty {
                LabeledContent("Roles",value:model.phone.profile.targetRoles.joined(separator:", "))
                    .neuRow(.bottom)
            }
            NeuHeading("Where to search")
            NavigationLink {
                SourceDirectoryView(model:model)
            } label: {
                LabeledContent("Job Sources",value:"\(model.phone.enabledBoards.count) feeds")
            }
            .neuRow()
            NeuHeading("Optional desktop connection")
            NavigationLink("Mac Workspace") { MacConnectionView(model:model,onConnect:onConnect) }
                .neuRow()
            if !model.connected {
                NeuFootnote("The iPhone workspace works with the Mac off. Mac and iPhone workspaces have separate job histories.")
            }
            NeuHeading("Appearance")
            Picker("Theme", selection:$theme) {
                ForEach(AppTheme.allCases) { option in Text(option.label).tag(option) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("themePicker")
            .neuRow()
            NeuFootnote("System follows your iPhone’s light or dark setting.")
        }
        .neuScreen()
        .navigationTitle("Settings")
        .fileImporter(isPresented:$importing,allowedContentTypes:PhoneResume.allowedTypes) { result in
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
        List {
            NeuHeading("Job search")
            NeuCard(spacing:12) {
                TextField("Target roles, separated by commas",text:$profile.roles,axis:.vertical).accessibilityIdentifier("phoneRoles")
                TextField("Additional location keywords (optional)",text:$profile.locations,axis:.vertical)
                Stepper("Draft limit: \(profile.batchLimit)",value:$profile.batchLimit,in:1...min(100,profile.totalLimit))
                NeuDivider()
                Stepper("Total application limit: \(profile.totalLimit)",value:$profile.totalLimit,in:max(profile.batchLimit,model.phone.submitted.count)...1000,step:1)
            }
            SearchOptionsSection(options:$search)
            NeuHeading("Contact fields for draft forms")
            NeuCard(spacing:12) {
                TextField("First name",text:$profile.givenName).textContentType(.givenName)
                TextField("Last name",text:$profile.familyName).textContentType(.familyName)
                TextField("Email",text:$profile.email).textContentType(.emailAddress).keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Phone",text:$profile.phone).textContentType(.telephoneNumber).keyboardType(.phonePad)
                TextField("Current city",text:$profile.city)
                TextField("LinkedIn URL",text:$profile.linkedin).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Portfolio URL",text:$profile.portfolio).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            NeuHeading("Saved application answers")
            NeuCard {
                TextField("Question: Answer",text:Binding(get:{ profile.applicationFacts ?? "" },set:{ profile.applicationFacts = String($0.prefix(8000)) }),axis:.vertical)
                    .lineLimit(3...8)
            }
            NeuFootnote("Enter one exact application question and answer per line. The app fills matching fields from these answers on your iPhone.")
        }
        .neuScreen()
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
        List {
            NeuHeading("Private bridge")
            NeuCard(spacing:12) {
                if model.macPaired && !model.connected {
                    Button("Use Saved Mac Workspace") { Task { if await model.switchToMac() { onConnect() } } }
                        .buttonStyle(NeuButtonStyle())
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
                .buttonStyle(NeuButtonStyle(kind:.primary))
                .disabled(address.isEmpty || key.isEmpty || model.busy)
                if model.macPaired {
                    Button("Forget Mac Connection",role:.destructive) { model.forgetMac(); address = ""; key = "" }
                        .buttonStyle(NeuButtonStyle(kind:.destructive))
                }
            }
        }
        .neuScreen()
        .navigationTitle("Mac Workspace")
        .onAppear { address = model.address }
    }
}

import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var model: TrackerModel
    var onConnect: () -> Void
    @State private var importing = false
    @State private var addingBoard = false
    @State private var boardName = ""
    @State private var boardAddress = ""

    var body: some View {
        Form {
            if model.connected {
                Section("Mac workspace") {
                    Button("Use iPhone Workspace") { model.switchToPhone(); onConnect() }
                    if let profile = model.state?.profile {
                        LabeledContent("Mac resume",value:profile.resumeName ?? "None")
                        if !profile.roles.isEmpty { LabeledContent("Roles",value:profile.roles.joined(separator:", ")) }
                    }
                }
            }
            Section("iPhone Resume") {
                if let resume = model.phone.resume { LabeledContent("Saved on iPhone",value:resume.filename) }
                Button(model.phone.resume == nil ? "Upload Resume" : "Replace Resume",systemImage:"doc.badge.plus") {
                    if model.connected { model.switchToPhone() }
                    importing = true
                }
                .accessibilityIdentifier("uploadPhoneResume")
                .disabled(model.busy)
                Text("Choose a text PDF, TXT, or Markdown file. Up to 1 MiB.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Search & application profile") {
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
            Section("Employer job boards") {
                ForEach(model.phone.boards) { board in
                    LabeledContent(board.company,value:board.portal.rawValue)
                }
                .onDelete { offsets in
                    let selected = offsets.map { model.phone.boards[$0] }
                    for board in selected { model.removeBoard(board) }
                }
                Button("Add Job Board",systemImage:"plus") { addingBoard = true }.disabled(model.busy)
            }
            Section("Optional desktop connection") {
                NavigationLink("Mac Workspace") { MacConnectionView(model:model,onConnect:onConnect) }
                if !model.connected {
                    Text("The iPhone workspace works with the Mac off. Mac and iPhone workspaces have separate job histories.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Settings")
        .fileImporter(isPresented:$importing,allowedContentTypes:[.pdf,.plainText,UTType(filenameExtension:"md") ?? .plainText]) { result in
            switch result {
            case .success(let url): Task { await model.importResume(url) }
            case .failure(let error): model.error = error.localizedDescription
            }
        }
        .sheet(isPresented:$addingBoard) {
            NavigationStack {
                Form {
                    TextField("Company name",text:$boardName)
                    TextField("Public board URL",text:$boardAddress)
                        .keyboardType(.URL).textContentType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Text("Use the company’s public Greenhouse or Lever board address.").foregroundStyle(.secondary)
                }
                .navigationTitle("Add Job Board").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement:.cancellationAction) { Button("Cancel") { addingBoard = false } }
                    ToolbarItem(placement:.confirmationAction) {
                        Button("Add") {
                            if model.addBoard(company:boardName,address:boardAddress) {
                                boardAddress = ""; boardName = ""; addingBoard = false
                            }
                        }.disabled(boardAddress.trimmed.isEmpty)
                    }
                }
            }
        }
    }
}

private struct PhoneProfileView: View {
    @ObservedObject var model: TrackerModel
    @State private var profile: PhoneProfile
    @Environment(\.dismiss) private var dismiss

    init(model: TrackerModel) {
        self.model = model
        _profile = State(initialValue:model.phone.profile)
    }

    var body: some View {
        Form {
            Section("Job search") {
                TextField("Target roles, separated by commas",text:$profile.roles,axis:.vertical).accessibilityIdentifier("phoneRoles")
                TextField("Locations, separated by commas",text:$profile.locations,axis:.vertical)
                Text("Leave locations blank to include all locations.").font(.footnote).foregroundStyle(.secondary)
                Stepper("Draft limit: \(profile.batchLimit)",value:$profile.batchLimit,in:1...min(100,profile.totalLimit))
                Stepper("Total application limit: \(profile.totalLimit)",value:$profile.totalLimit,in:max(profile.batchLimit,model.phone.submitted.count)...1000,step:1)
            }
            Section("Contact fields for draft forms") {
                TextField("First name",text:$profile.givenName).textContentType(.givenName)
                TextField("Last name",text:$profile.familyName).textContentType(.familyName)
                TextField("Email",text:$profile.email).textContentType(.emailAddress).keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Phone",text:$profile.phone).textContentType(.telephoneNumber).keyboardType(.phonePad)
                TextField("Current city",text:$profile.city)
                TextField("LinkedIn URL",text:$profile.linkedin).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Portfolio URL",text:$profile.portfolio).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
        }
        .navigationTitle("iPhone Profile")
        .toolbar {
            ToolbarItem(placement:.confirmationAction) { Button("Save") { if model.saveProfile(profile) { dismiss() } } }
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
            Section("Private bridge") {
                if model.macPaired && !model.connected {
                    Button("Use Saved Mac Workspace") { Task { if await model.switchToMac() { onConnect() } } }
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
                }.disabled(address.isEmpty || key.isEmpty || model.busy)
                if model.macPaired {
                    Button("Forget Mac Connection",role:.destructive) { model.forgetMac(); address = ""; key = "" }
                }
            }
        }
        .navigationTitle("Mac Workspace")
        .onAppear { address = model.address }
    }
}

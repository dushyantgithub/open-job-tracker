import SwiftUI

struct SearchOptionsSection: View {
    @Binding var options: SearchOptions

    var body: some View {
        DeskSection("Where and how") {
            NavigationLink {
                LocationSelection(title:"Countries",choices:SearchGeography.popular + SearchGeography.all,selected:$options.countries,display:SearchGeography.label)
            } label: {
                LabeledContent("Countries",value:options.countries.isEmpty ? "Any" : "\(options.countries.count) selected")
            }
            NavigationLink {
                LocationSelection(title:"Indian Cities",choices:SearchGeography.cityAliases.keys.sorted(),selected:$options.indiaCities,display:{ $0 == "Bengaluru" ? "Bengaluru (Bangalore)" : $0 })
            } label: {
                LabeledContent("Indian cities",value:options.indiaCities.isEmpty ? "Any" : "\(options.indiaCities.count) selected")
            }
            Picker("Work arrangement",selection:$options.arrangement) {
                Text("Any").tag(WorkArrangement?.none)
                ForEach(WorkArrangement.allCases) { mode in Text(mode.label).tag(Optional(mode)) }
            }
            Picker("Visa sponsorship",selection:$options.sponsorship) {
                Text("Any").tag(VisaSupport?.none)
                ForEach(VisaSupport.allCases) { policy in Text(policy.label).tag(Optional(policy)) }
            }
        }
    }
}

private struct LocationSelection: View {
    let title: String
    let choices: [String]
    @Binding var selected: Set<String>
    let display: (String) -> String
    @State private var search = ""

    var body: some View {
        List {
            Section {
                ForEach(choices.filter { search.trimmed.isEmpty || display($0).localizedCaseInsensitiveContains(search.trimmed) || $0.localizedCaseInsensitiveContains(search.trimmed) },id:\.self) { code in
                    Toggle(display(code),isOn:Binding(
                        get:{ selected.contains(code) },
                        set:{ if $0 { selected.insert(code) } else { selected.remove(code) } }
                    ))
                }
            }
            .onManila()
        }
        .deskScreen()
        .navigationTitle(title)
        .searchable(text:$search)
        .toolbar {
            if !selected.isEmpty { Button("Clear") { selected.removeAll() } }
        }
    }
}

struct SourceDirectoryView: View {
    @ObservedObject var model: TrackerModel
    @State private var addingBoard = false
    @State private var savingJob = false
    @State private var boardName = ""
    @State private var boardAddress = ""

    var body: some View {
        List {
            DeskSection {
                NavigationLink("Automatic Portal Search") { PortalSearchSettings() }
            }
            DeskSection("Saved company boards",
                        footer:"Find Jobs also checks a rotating selection of live Greenhouse, Lever, and Ashby company boards.") {
                ForEach(model.phone.boards) { board in
                    Toggle(isOn:Binding(get:{ model.phone.enabledBoards.contains(board) },
                                       set:{ model.setBoardEnabled(board,enabled:$0) })) {
                        VStack(alignment:.leading,spacing:4) {
                            Text(board.company).font(Skeuo.typed(16, .body))
                            Text(board.portal.rawValue).font(.caption).foregroundStyle(Skeuo.inkSoft)
                        }
                    }
                }
                .onDelete { offsets in
                    for board in offsets.map({ model.phone.boards[$0] }) { model.removeBoard(board) }
                }
                Button("Add Job Board",systemImage:"plus") { addingBoard = true }
                    .buttonStyle(DeskKeyStyle(kind:.ivory))
            }
            DeskSection(footer:"Open a source below, then save a posting link to include it in Found Jobs. Some sites require sign-in.") {
                Button("Save Job Link",systemImage:"bookmark") { savingJob = true }
                    .buttonStyle(DeskKeyStyle(kind:.ivory))
            }
            DeskSection("Employer career sites") { links(JobSourceLink.employers) }
            DeskSection("Job platforms") { links(JobSourceLink.platforms) }
        }
        .disabled(model.busy)
        .deskScreen()
        .navigationTitle("Job Sources")
        .sheet(isPresented:$savingJob) { SavePostingView(model:model) }
        .sheet(isPresented:$addingBoard) {
            NavigationStack {
                Form {
                    DeskSection(footer:"Use the employer’s public Greenhouse, Lever, Ashby, or SmartRecruiters board URL.") {
                        TextField("Company name",text:$boardName)
                        TextField("Public board URL",text:$boardAddress)
                            .keyboardType(.URL).textContentType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                }
                .deskScreen()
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

    private func links(_ sources: [JobSourceLink]) -> some View {
        ForEach(sources) { source in
            Link(destination:source.url) {
                HStack {
                    Text(source.name).foregroundStyle(Skeuo.ink)
                    Spacer()
                    Image(systemName:"arrow.up.right").font(.caption.weight(.semibold)).foregroundStyle(Skeuo.inkGreen)
                }
            }
        }
    }
}

private struct PortalSearchSettings: View {
    @State private var expiresAt = PortalSearchKey.load()?.expiresAt
    @State private var key = ""
    @State private var error: String?

    var body: some View {
        Form {
            DeskSection(footer:"A SerpApi key enables Google Jobs, Indeed, and public job results from Y Combinator, Wellfound, Welcome to the Jungle, ZipRecruiter, and LinkedIn. Find Jobs uses up to eight SerpApi searches per tap. The key is kept on this iPhone for 30 days.") {
                ForEach(PortalSearch.Source.publicSources,id:\.self) { source in
                    LabeledContent(source.rawValue,value:"On")
                }
                LabeledContent("Search key",value:expiresAt == nil ? "Setup needed" : "Saved")
                if let expiresAt {
                    LabeledContent("Search key expires",value:expiresAt.formatted(date:.abbreviated,time:.omitted))
                }
                SecureField("SerpApi key",text:$key)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Save Search Key") {
                    do {
                        expiresAt = try PortalSearchKey.save(key).expiresAt
                        key = ""
                        error = nil
                    } catch { self.error = error.localizedDescription }
                }
                .buttonStyle(DeskKeyStyle())
                .disabled(key.trimmed.isEmpty)
                if expiresAt != nil {
                    Button("Remove Search Key",role:.destructive) {
                        do {
                            try PortalSearchKey.remove()
                            expiresAt = nil
                            error = nil
                        } catch { self.error = error.localizedDescription }
                    }
                    .buttonStyle(DeskKeyStyle(kind:.enamel))
                }
                Link("Open SerpApi Dashboard",destination:URL(string:"https://serpapi.com/dashboard")!)
                if let error { InkError(error) }
            }
            DeskSection("Portal sign-in") {
                Text("When a posting requires an account, sign in on the portal in your browser. Choose your Google account there if the portal offers that option. The browser keeps the session according to the portal’s settings.")
            }
        }
        .deskScreen()
        .navigationTitle("Automatic Portal Search")
    }
}

private struct SavePostingView: View {
    @ObservedObject var model: TrackerModel
    @Environment(\.dismiss) private var dismiss
    @State private var draft = SavedPosting()
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                DeskSection("Posting") {
                    TextField("Job title",text:$draft.title)
                    TextField("Employer",text:$draft.company)
                    TextField("Posting link",text:$draft.address).keyboardType(.URL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Picker("Source",selection:$draft.source) {
                        Text("Company careers").tag("")
                        ForEach(JobSourceLink.all) { source in Text(source.name).tag(source.name) }
                    }
                }
                DeskSection("Location") {
                    Picker("Country",selection:$draft.country) {
                        Text("Not stated").tag("")
                        ForEach(SearchGeography.popular.filter { $0 != "EU" } + SearchGeography.all,id:\.self) {
                            Text(SearchGeography.label($0)).tag($0)
                        }
                    }
                    TextField("City or listed location",text:$draft.location)
                    Picker("Work arrangement",selection:$draft.arrangement) {
                        Text("Not stated").tag(WorkArrangement?.none)
                        ForEach(WorkArrangement.allCases.filter { $0 != .unknown }) { mode in Text(mode.label).tag(Optional(mode)) }
                    }
                }
                DeskSection("Job description", footer:"Include the employer’s visa language if it’s stated.") {
                    TextField("Paste the description from the posting",text:$draft.description,axis:.vertical).lineLimit(4...9)
                }
                if let error { DeskSection { InkError(error) } }
            }
            .deskScreen()
            .navigationTitle("Save Job Link").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) {
                    Button("Save") {
                        do { try model.savePosting(draft); dismiss() }
                        catch { self.error = error.localizedDescription }
                    }.disabled(draft.title.trimmed.isEmpty || draft.company.trimmed.isEmpty || draft.address.trimmed.isEmpty)
                }
            }
        }
    }
}

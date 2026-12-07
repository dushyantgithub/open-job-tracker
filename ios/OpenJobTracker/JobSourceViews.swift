import SwiftUI

struct SearchOptionsSection: View {
    @Binding var options: SearchOptions

    var body: some View {
        Group {
            NeuHeading("Where and how")
            NavigationLink {
                LocationSelection(title:"Countries",choices:SearchGeography.popular + SearchGeography.all,selected:$options.countries,display:SearchGeography.label)
            } label: {
                LabeledContent("Countries",value:options.countries.isEmpty ? "Any" : "\(options.countries.count) selected")
            }
            .neuRow(.top, vertical:12)
            NavigationLink {
                LocationSelection(title:"Indian Cities",choices:SearchGeography.cityAliases.keys.sorted(),selected:$options.indiaCities,display:{ $0 == "Bengaluru" ? "Bengaluru (Bangalore)" : $0 })
            } label: {
                LabeledContent("Indian cities",value:options.indiaCities.isEmpty ? "Any" : "\(options.indiaCities.count) selected")
            }
            .neuRow(.middle, vertical:12)
            Picker("Work arrangement",selection:$options.arrangement) {
                Text("Any").tag(WorkArrangement?.none)
                ForEach(WorkArrangement.allCases) { mode in Text(mode.label).tag(Optional(mode)) }
            }
            .neuRow(.middle, vertical:8)
            Picker("Visa sponsorship",selection:$options.sponsorship) {
                Text("Any").tag(VisaSupport?.none)
                ForEach(VisaSupport.allCases) { policy in Text(policy.label).tag(Optional(policy)) }
            }
            .neuRow(.bottom, vertical:8)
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
        let visible = choices.filter { search.trimmed.isEmpty || display($0).localizedCaseInsensitiveContains(search.trimmed) || $0.localizedCaseInsensitiveContains(search.trimmed) }
        List {
            ForEach(Array(visible.enumerated()),id:\.element) { index, code in
                Toggle(display(code),isOn:Binding(
                    get:{ selected.contains(code) },
                    set:{ if $0 { selected.insert(code) } else { selected.remove(code) } }
                ))
                .neuRow(.of(index, in:visible.count), vertical:6)
            }
        }
        .neuScreen()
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
            NavigationLink("Automatic Portal Search") { PortalSearchSettings() }
                .neuRow()
            NeuHeading("Saved company boards")
            ForEach(Array(model.phone.boards.enumerated()),id:\.element.id) { index, board in
                Toggle(isOn:Binding(get:{ model.phone.enabledBoards.contains(board) },
                                   set:{ model.setBoardEnabled(board,enabled:$0) })) {
                    VStack(alignment:.leading,spacing:4) {
                        Text(board.company)
                        Text(board.portal.rawValue).font(.caption).foregroundStyle(Neu.textSecondary)
                    }
                }
                .neuRow(index == 0 ? .top : .middle, vertical:10)
            }
            .onDelete { offsets in
                for board in offsets.map({ model.phone.boards[$0] }) { model.removeBoard(board) }
            }
            Button("Add Job Board",systemImage:"plus") { addingBoard = true }
                .buttonStyle(NeuButtonStyle())
                .neuRow(model.phone.boards.isEmpty ? .single : .bottom)
            NeuFootnote("Find Jobs also checks a rotating selection of live Greenhouse, Lever, and Ashby company boards. Swipe left on a board to remove it.")
            Button("Save Job Link",systemImage:"bookmark") { savingJob = true }
                .buttonStyle(NeuButtonStyle())
                .neuRow()
            NeuFootnote("Open a source below, then save a posting link to include it in Found Jobs. Some sites require sign-in.")
            NeuHeading("Employer career sites")
            links(JobSourceLink.employers)
            NeuHeading("Job platforms")
            links(JobSourceLink.platforms)
        }
        .disabled(model.busy)
        .neuScreen()
        .navigationTitle("Job Sources")
        .sheet(isPresented:$savingJob) { SavePostingView(model:model) }
        .sheet(isPresented:$addingBoard) {
            NavigationStack {
                List {
                    NeuCard(spacing:12) {
                        TextField("Company name",text:$boardName)
                        TextField("Public board URL",text:$boardAddress)
                            .keyboardType(.URL).textContentType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    NeuFootnote("Use the employer’s public Greenhouse, Lever, Ashby, or SmartRecruiters board URL.")
                }
                .neuScreen()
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
        ForEach(Array(sources.enumerated()),id:\.element.id) { index, source in
            Link(destination:source.url) {
                HStack {
                    Text(source.name).foregroundStyle(Neu.text)
                    Spacer()
                    Image(systemName:"arrow.up.right").font(.caption.weight(.semibold)).foregroundStyle(Neu.accent)
                }
                .frame(minHeight:30)
                .contentShape(Rectangle())
            }
            .neuRow(.of(index, in:sources.count), vertical:7)
        }
    }
}

private struct PortalSearchSettings: View {
    @State private var expiresAt = PortalSearchKey.load()?.expiresAt
    @State private var key = ""
    @State private var error: String?

    var body: some View {
        List {
            NeuHeading("Portals")
            NeuCard(spacing:10) {
                ForEach(PortalSearch.Source.publicSources,id:\.self) { source in
                    LabeledContent(source.rawValue,value:"On")
                }
                NeuDivider()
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
                .buttonStyle(NeuButtonStyle(kind:.primary))
                .disabled(key.trimmed.isEmpty)
                if expiresAt != nil {
                    Button("Remove Search Key",role:.destructive) {
                        do {
                            try PortalSearchKey.remove()
                            expiresAt = nil
                            error = nil
                        } catch { self.error = error.localizedDescription }
                    }
                    .buttonStyle(NeuButtonStyle(kind:.destructive))
                }
                Link(destination:URL(string:"https://serpapi.com/dashboard")!) { Label("Open SerpApi Dashboard", systemImage:"arrow.up.right.square") }
                    .buttonStyle(NeuButtonStyle(kind:.plain))
                if let error { NeuError(error) }
            }
            NeuFootnote("A SerpApi key enables Google Jobs, Indeed, and public job results from Y Combinator, Wellfound, Welcome to the Jungle, ZipRecruiter, and LinkedIn. Find Jobs uses up to eight SerpApi searches per tap. The key is kept on this iPhone for 30 days.")
            NeuHeading("Portal sign-in")
            NeuCard {
                Text("When a posting requires an account, sign in on the portal in your browser. Choose your Google account there if the portal offers that option. The browser keeps the session according to the portal’s settings.")
            }
        }
        .neuScreen()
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
            List {
                NeuHeading("Posting")
                NeuCard(spacing:12) {
                    TextField("Job title",text:$draft.title)
                    TextField("Employer",text:$draft.company)
                    TextField("Posting link",text:$draft.address).keyboardType(.URL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Picker("Source",selection:$draft.source) {
                        Text("Company careers").tag("")
                        ForEach(JobSourceLink.all) { source in Text(source.name).tag(source.name) }
                    }
                }
                NeuHeading("Location")
                NeuCard(spacing:12) {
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
                NeuHeading("Job description")
                NeuCard {
                    TextField("Paste the description from the posting",text:$draft.description,axis:.vertical).lineLimit(4...9)
                }
                NeuFootnote("Include the employer’s visa language if it’s stated.")
                if let error { NeuError(error).neuRow() }
            }
            .neuScreen()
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

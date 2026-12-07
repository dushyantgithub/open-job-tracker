import SwiftUI
import WebKit

@MainActor
final class EmployerForm: NSObject, ObservableObject, WKNavigationDelegate {
    @Published private(set) var message = ""
    @Published private(set) var working = false
    @Published private(set) var supportedPage = false
    @Published private(set) var questions: [DraftQuestion] = []
    @Published private(set) var inspected = false
    private let board: EmployerBoard?
    private let job: Job
    private let readiness: (Bool) -> Void
    private let world = WKContentWorld.world(name:"JobTrackerApplication")
    private(set) var webView: WKWebView!

    init(job: Job, board: EmployerBoard?, readiness: @escaping (Bool) -> Void) {
        self.job = job
        self.board = board
        self.readiness = readiness
        super.init()
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(FormChanges(self),contentWorld:world,name:"draftChanged")
        webView = WKWebView(frame:.zero,configuration:config)
        webView.navigationDelegate = self
        reload()
    }

    func reload() {
        guard let url = job.applicationURL ?? job.jobUrl, url.scheme == "https" else { return }
        webView.load(URLRequest(url:url))
    }

    func selectionForReply() async -> AIReplySelection? {
        guard supportedPage, let url = webView.url, samePosting(url) else { return nil }
        let selected = try? await webView.callAsyncJavaScript("""
        const field = document.activeElement;
        if (field instanceof HTMLInputElement &&
            (field.type === 'password' || /password|one-time-code|cc-/i.test(field.autocomplete))) return '';
        if (field instanceof HTMLInputElement || field instanceof HTMLTextAreaElement) {
            const start = field.selectionStart;
            const end = field.selectionEnd;
            if (Number.isInteger(start) && Number.isInteger(end) && end > start) {
                return field.value.slice(start, end);
            }
        }
        return window.getSelection()?.toString() ?? '';
        """,arguments:[:],in:nil,contentWorld:world) as? String
        guard webView.url == url, supportedPage, let selected else { return nil }
        return AIReplySelection(selected)
    }

    private func samePosting(_ current: URL?) -> Bool {
        guard let current, current.scheme == "https", current.user == nil, current.password == nil,
              let original = job.applicationURL ?? job.jobUrl,
              let hosted = job.jobUrl else { return false }
        if let board, board.posting(current) == nil { return false }
        return [original,hosted].contains { reference in
            current.host == reference.host && current.port == reference.port &&
            current.path.trimmingCharacters(in:CharacterSet(charactersIn:"/")) ==
            reference.path.trimmingCharacters(in:CharacterSet(charactersIn:"/"))
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        supportedPage = false
        questions = []
        inspected = false
        readiness(false)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        supportedPage = samePosting(webView.url)
        if supportedPage { message = "" }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        message = "The employer page couldn’t be loaded. Try loading it again."
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard ["https","about"].contains(action.request.url?.scheme ?? "") else { decisionHandler(.cancel); return }
        // Keep popups from opening outside the review context.
        if action.targetFrame == nil { decisionHandler(.cancel); return }
        decisionHandler(.allow)
    }

    func invalidate() { readiness(false) }

    func inspect(profile: PhoneProfile, resume: PhoneResume?, fill: Bool, extra: [DraftAnswer] = []) async {
        guard supportedPage, let current = webView.url, let host = current.host?.lowercased(),
              samePosting(current), !working else { return }
        working = true
        defer { working = false }
        do {
            let document: [String:String] = fill ? (resume.map { ["data":$0.bytes.base64EncodedString(),"name":$0.filename,"type":$0.mime] } ?? [:]) : [:]
            var contact = profile.contact
            if contact["email"]?.isEmpty == true, let email = resume?.headerEmail { contact["email"] = email }
            let apply: ([DraftAnswer],Bool) async throws -> [String:Any]? = { answers, fillContact in
                try await self.webView.callAsyncJavaScript(Self.formScript, arguments:[
                    "expectedOrigin":"https://"+host+(current.port.map { ":\($0)" } ?? ""), "expectedPath":current.path.trimmingCharacters(in:CharacterSet(charactersIn:"/")),
                    "answers":fillContact ? contact : [:], "documentFile":fillContact ? document : [:],
                    "fill":fillContact, "questionAnswers":answers.map(\.browserArgument)
                ], in:nil, contentWorld:self.world) as? [String:Any]
            }
            func readQuestions(_ value: [String:Any]) -> [DraftQuestion] {
                guard let data = try? JSONSerialization.data(withJSONObject:value["questions"] ?? []),
                      let decoded = try? JSONDecoder().decode([DraftQuestion].self,from:data) else { return [] }
                return decoded
            }
            guard var result = try await apply(extra,fill), samePosting(webView.url), result["found"] as? Bool == true else {
                readiness(false)
                message = "Open the employer’s application form to use autofill."
                questions = []
                inspected = false
                return
            }
            if fill, let facts = profile.applicationFacts {
                let known = DraftAnswerContext.exactFacts(facts,questions:readQuestions(result))
                if !known.isEmpty, let after = try await apply(known,false), after["found"] as? Bool == true {
                    result = after
                }
            }
            guard samePosting(webView.url) else { readiness(false); return }
            questions = readQuestions(result)
            inspected = true
            let missing = result["missing"] as? Int ?? 1
            let hasFile = result["attached"] as? Bool == true
            let ready = missing == 0 && hasFile
            readiness(ready)
            if ready {
                message = "The resume and required fields are present. Review the form before you submit."
            } else if !hasFile {
                message = "Attach your resume if the employer’s upload control requires it."
            } else {
                message = ""
            }
        } catch {
            readiness(false)
            message = "This form couldn’t be checked. Open it again or review it on the employer’s site."
        }
    }

    func answerContext(resume: PhoneResume?) -> DraftAnswerContext? {
        guard let resume else { return nil }
        let candidates = Array(questions.filter { !$0.manual }.prefix(24))
        return candidates.isEmpty ? nil : DraftAnswerContext(job:job,questions:candidates,resume:resume.text)
    }

    private class FormChanges: NSObject, WKScriptMessageHandler {
        weak var owner: EmployerForm?
        init(_ owner: EmployerForm) { self.owner = owner }
        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            if message.frameInfo.isMainFrame { owner?.invalidate() }
        }
    }

    // A bounded set of candidate contact fields, with no submit or click calls.
    // Arguments are serialized by WebKit and never interpolated into the script.
    static let formScript = """
    if (location.origin !== expectedOrigin || location.pathname.replace(/^\\/+|\\/+$/g, '') !== expectedPath) {
      return {found:false};
    }
    const rules = {
      first_name: ['first_name','firstname','first-name','given-name','candidate_first_name'],
      last_name: ['last_name','lastname','last-name','family-name','candidate_last_name'],
      name: ['name','full_name','fullname','full-name','candidate_name'],
      email: ['email','email_address','candidate_email'],
      phone: ['phone','phone_number','phonenumber','tel','candidate_phone'],
      location: ['location','current_location','candidate_location','address-level2'],
      linkedin: ['linkedin','linkedin_url','linkedin_profile'],
      website: ['website','portfolio','portfolio_url','personal_website']
    };
    const tokens = el => [el.id, el.name, el.getAttribute('autocomplete')]
      .map(s => (s || '').toLowerCase().replace(/^urls\\[|\\]$/g, ''));
    const isVisible = el => !!el.getClientRects().length && getComputedStyle(el).visibility !== 'hidden';
    const active = el => !el.disabled && !el.readOnly && el.type !== 'hidden';
    const textFields = form => Array.from(form.querySelectorAll('input'))
      .filter(el => active(el) && isVisible(el) && ['', 'text', 'email', 'tel', 'url'].includes(el.type));
    const mapped = (el, key) => tokens(el).some(t => rules[key].includes(t));
    const form = Array.from(document.forms).find(f =>
      textFields(f).some(el => mapped(el, 'email')) &&
      (f.querySelector('input[type=file]') || textFields(f).some(el => mapped(el, 'name') || mapped(el, 'first_name'))) &&
      !!f.querySelector('button[type=submit],input[type=submit],button:not([type])'));
    if (!form) return {found:false};
    const fileFields = Array.from(form.querySelectorAll('input[type=file]')).filter(el => !el.disabled);
    const fileInput = fileFields.find(el => tokens(el).some(t => ['resume','resume_file','cv'].includes(t)));
    if (fill) {
      for (const [key, value] of Object.entries(answers)) {
        if (!value || !rules[key]) continue;
        const matches = textFields(form).filter(el => mapped(el, key));
        if (matches.length !== 1 || matches[0].value.trim()) continue;
        const el = matches[0];
        const nativeSetter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
        nativeSetter.call(el, value);
        el.dispatchEvent(new Event('input', { bubbles:true }));
        el.dispatchEvent(new Event('change', { bubbles:true }));
      }
      if (fileInput && !fileInput.files.length && documentFile.data) {
        try {
          const bytes = Uint8Array.from(atob(documentFile.data), ch => ch.charCodeAt(0));
          const transfer = new DataTransfer();
          transfer.items.add(new File([bytes], documentFile.name, {type:documentFile.type}));
          fileInput.files = transfer.files;
          fileInput.dispatchEvent(new Event('change', { bubbles:true }));
        } catch (_) { /* The owner can select the attachment manually. */ }
      }
    }
    const labelText = el => {
      const labels = Array.from(el.labels || []).map(label => label.innerText || label.textContent);
      const ids = (el.getAttribute('aria-labelledby') || '').split(/\\s+/).filter(Boolean);
      const aria = ids.map(id => document.getElementById(id)?.textContent).filter(Boolean);
      return [el.getAttribute('aria-label'), ...aria, ...labels, el.placeholder].find(value => value?.trim())?.trim().slice(0,280) || '';
    };
    const isEmpty = el => (el.type === 'checkbox' || el.type === 'radio') ? !el.checked : !String(el.value || '').trim();
    const kindFor = el => el.tagName === 'SELECT' ? 'select' : el.tagName === 'TEXTAREA' ? 'textarea' : el.type;
    const doc = document;
    if (!doc.__ojtFormIdentity) doc.__ojtFormIdentity = String(Date.now()) + '-' + Math.random().toString(36).slice(2);
    const candidateFields = Array.from(form.elements).map((el,index) => {
      const required = el.required || el.getAttribute('aria-required') === 'true';
      if (!isVisible(el) || !active(el) || el.type === 'file' || !isEmpty(el)) return null;
      const kind = kindFor(el);
      const label = labelText(el);
      const knownContact = Object.keys(rules).some(key => mapped(el,key));
      if (!label || ['submit','button','reset','password'].includes(kind) || (knownContact && !required)) return null;
      if (!required && !['textarea','select','number'].includes(kind)) return null;
      const choices = kind === 'select' ? Array.from(el.options).filter(option =>
        !option.disabled && option.value && option.text.trim()).slice(0,35).map(option => option.text.trim().slice(0,150)) : [];
      return {el, id:doc.__ojtFormIdentity + ':' + index, label, kind, choices, required:!!required};
    }).filter(Boolean);
    const incoming = typeof questionAnswers === 'undefined' ? [] : questionAnswers;
    for (const answer of incoming) {
      const item = candidateFields.find(entry => entry.id === answer.id && entry.label === answer.label);
      if (!item || !isEmpty(item.el) || !isVisible(item.el) || !active(item.el)) continue;
      const el = item.el;
      if (!['select','textarea','text','number','url'].includes(item.kind) ||
          el.maxLength >= 0 && answer.value.length > el.maxLength) continue;
      if (item.kind === 'select') {
        const match = Array.from(el.options).filter(option => !option.disabled && option.value && option.text.trim() === answer.value);
        if (match.length !== 1) continue;
        el.value = match[0].value;
      } else {
        const type = item.kind === 'textarea' ? HTMLTextAreaElement : HTMLInputElement;
        Object.getOwnPropertyDescriptor(type.prototype, 'value').set.call(el, answer.value);
      }
      el.dispatchEvent(new Event('input', {bubbles:true}));
      el.dispatchEvent(new Event('change', {bubbles:true}));
    }
    const questions = candidateFields.filter(item => isEmpty(item.el)).slice(0,40)
      .map(({id,label,kind,choices,required}) => ({id,label,kind,choices,required}));
    if (!document.__jobTrackerObserving) {
      document.__jobTrackerObserving = true;
      for (const event of ['input','change','reset','submit']) {
        document.addEventListener(event, () => window.webkit.messageHandlers.draftChanged.postMessage(true), true);
      }
    }
    const invalid = Array.from(form.elements).filter(el => active(el) &&
      (el.type === 'file' || isVisible(el)) && el.validity && !el.validity.valid).length;
    const ariaMissing = Array.from(form.querySelectorAll('[aria-required=true]:not([required])')).filter(el => {
      if (!isVisible(el) || el.getAttribute('aria-disabled') === 'true') return false;
      if ('value' in el) return !String(el.value).trim();
      return !el.getAttribute('aria-valuetext') && !el.getAttribute('aria-activedescendant');
    }).length;
    const submit = form.querySelector('button[type=submit],input[type=submit],button:not([type])');
    const notAvailable = !submit || submit.disabled || submit.getAttribute('aria-disabled') === 'true';
    return {found:true, missing:invalid + ariaMissing + (notAvailable ? 1 : 0), attached:!!fileInput?.files.length, questions};
    """
}

struct EmployerReviewView: View {
    @ObservedObject var form: EmployerForm
    let profile: PhoneProfile
    let resume: PhoneResume?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @AppStorage("AutomaticChatGPTDraftShortcut") private var automaticShortcut = false
    @AppStorage("ChatGPTShortcutValidated") private var shortcutValidated = false
    @State private var showAssistant = false
    @State private var pendingContext: DraftAnswerContext?
    @State private var shortcut: ChatGPTShortcut?
    @State private var prompt = ""
    @State private var paste = ""
    @State private var answerError: String?
    @State private var appliedChatGPT = false
    @State private var showShortcutHelp = false
    @State private var aiSelection: AIReplySelection?
    @State private var showSelectionHelp = false

    private var questionsForOwner: [DraftQuestion] {
        form.questions.filter { $0.required == true && ($0.manual || appliedChatGPT) }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing:0) {
                let hasControls = !form.message.isEmpty || !questionsForOwner.isEmpty || form.supportedPage
                VStack(alignment:.leading, spacing:12) {
                    if !form.message.isEmpty {
                        Text(form.message).font(.footnote).foregroundStyle(Neu.textSecondary)
                            .frame(maxWidth:.infinity,alignment:.leading)
                    }
                    if !questionsForOwner.isEmpty {
                        DisclosureGroup("Questions for you (\(questionsForOwner.count))") {
                            ForEach(questionsForOwner) { question in
                                AIReplyText(text:question.label) { aiSelection = $0 }.padding(.vertical,3)
                            }
                        }
                        .font(.footnote.weight(.medium)).foregroundStyle(Neu.text).tint(Neu.accent)
                    }
                    if form.supportedPage {
                        HStack(spacing:12) {
                            Button("Autofill Draft",systemImage:"wand.and.stars") {
                                Task {
                                    appliedChatGPT = false
                                    await form.inspect(profile:profile,resume:resume,fill:true)
                                    if let context = form.answerContext(resume:resume) {
                                        start(context)
                                    }
                                }
                            }
                            .buttonStyle(NeuButtonStyle(kind:.primary, compact:true))
                            Spacer(minLength:0)
                            Button("Check Form") { Task { await form.inspect(profile:profile,resume:nil,fill:false) } }
                                .buttonStyle(NeuButtonStyle(kind:.secondary, compact:true))
                        }
                        .disabled(form.working)
                    }
                }
                .padding(.horizontal, Neu.cardMargin)
                .padding(.vertical, hasControls ? 14 : 0)
                .background(Neu.base)
                EmployerWebView(webView:form.webView,onReply:replyToSelection)
            }
            .navigationTitle("Employer Application")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItemGroup(placement:.primaryAction) {
                    if form.supportedPage { Button("AI Reply",systemImage:"sparkles",action:replyToSelection) }
                    Button("Reload",systemImage:"arrow.clockwise") { form.reload() }
                }
            }
        }
        .aiReplySheet(selection:$aiSelection)
        .alert("Select text first",isPresented:$showSelectionHelp) {
            Button("OK",role:.cancel) {}
        } message: {
            Text("Highlight a question or passage on the employer form, then tap AI Reply.")
        }
        .sheet(isPresented:$showAssistant) {
            NavigationStack {
                List {
                    NeuHeading("Send to your ChatGPT account")
                    NeuCard(spacing:14) {
                        TextEditor(text:$prompt).neuWell(minHeight:150)
                        Button("Run ChatGPT Shortcut",systemImage:"bolt") { runShortcut() }
                            .buttonStyle(NeuButtonStyle(kind:.primary))
                        Toggle("Use the shortcut on future drafts",isOn:$automaticShortcut)
                        Button("Copy Prompt",systemImage:"doc.on.doc") { copyPrompt() }
                            .buttonStyle(NeuButtonStyle())
                        Button("Shortcut setup") { showShortcutHelp = true }
                            .buttonStyle(NeuButtonStyle(kind:.plain))
                        Link(destination:URL(string:"https://chatgpt.com/")!) { Label("Open ChatGPT", systemImage:"arrow.up.right.square") }
                            .buttonStyle(NeuButtonStyle(kind:.plain))
                    }
                    NeuHeading("Paste a reply manually")
                    NeuCard(spacing:14) {
                        TextField("ChatGPT JSON reply",text:$paste,axis:.vertical).lineLimit(3...9)
                        Button("Fill Answers") { accept(paste) }
                            .buttonStyle(NeuButtonStyle(kind:.primary))
                            .disabled(paste.trimmed.isEmpty || form.working)
                    }
                    if let answerError { NeuError(answerError).neuRow() }
                }
                .neuScreen()
                .navigationTitle("Autofill with ChatGPT").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Close") { showAssistant = false } } }
                .alert("Set up the ChatGPT shortcut",isPresented:$showShortcutHelp) {
                    Button("Open Shortcuts") { openURL(URL(string:"shortcuts://")!) }
                    Button("Done",role:.cancel) {}
                } message: {
                    Text("In Shortcuts, create Job Tracker Autofill. Add Ask ChatGPT from the ChatGPT app, pass it Shortcut Input, then add Stop and Output with the ChatGPT reply.")
                }
            }
        }
        .onOpenURL { url in
            guard let shortcut else { return }
            let returned = shortcut.reply(from:url)
            guard returned.received else { return }
            self.shortcut = nil
            if let text = returned.text {
                shortcutValidated = !text.trimmed.isEmpty
                accept(text)
            } else {
                answerError = "The shortcut didn’t return answers. Set it up or use Copy Prompt."
                showAssistant = true
            }
        }
    }

    private func replyToSelection() {
        Task {
            if let selection = await form.selectionForReply() { aiSelection = selection }
            else { showSelectionHelp = true }
        }
    }

    private func start(_ context: DraftAnswerContext) {
        do {
            shortcut = nil
            pendingContext = context
            prompt = try context.prompt()
            paste = ""
            answerError = nil
            showAssistant = true
            if automaticShortcut { runShortcut() }
        } catch {
            answerError = error.localizedDescription
            showAssistant = true
        }
    }

    private func copyPrompt() {
        copyChatGPTText(prompt)
    }

    private func runShortcut() {
        guard pendingContext != nil else { return }
        let task = ChatGPTShortcut(purpose:.draftAutofill)
        shortcut = task
        copyPrompt()
        openURL(task.url) { accepted in
            if !accepted {
                shortcut = nil
                answerError = "Shortcuts couldn’t open. Use Copy Prompt or set up the shortcut."
                showAssistant = true
            }
        }
    }

    private func accept(_ text: String) {
        guard let pendingContext else { return }
        do {
            let answers = try pendingContext.parse(text)
            appliedChatGPT = true
            showAssistant = false
            Task { await form.inspect(profile:profile,resume:nil,fill:false,extra:answers) }
        } catch {
            answerError = error.localizedDescription
            showAssistant = true
        }
    }
}

private struct EmployerWebView: UIViewControllerRepresentable {
    let webView: WKWebView
    let onReply: () -> Void

    func makeUIViewController(context: Context) -> Controller { Controller(webView:webView,onReply:onReply) }
    func updateUIViewController(_ controller: Controller, context: Context) { controller.onReply = onReply }

    final class Controller: UIViewController {
        let webView: WKWebView
        var onReply: () -> Void

        init(webView: WKWebView, onReply: @escaping () -> Void) {
            self.webView = webView
            self.onReply = onReply
            super.init(nibName:nil,bundle:nil)
        }

        required init?(coder: NSCoder) { nil }

        override func loadView() { view = webView }

        override func buildMenu(with builder: UIMenuBuilder) {
            super.buildMenu(with:builder)
            guard builder.system == .context else { return }
            let action = UIAction(title:"AI Reply",image:UIImage(systemName:"sparkles")) { [weak self] _ in self?.onReply() }
            builder.insertSibling(UIMenu(options:.displayInline,children:[action]),afterMenu:.standardEdit)
        }
    }
}

import SwiftUI
import WebKit

@MainActor
final class EmployerForm: NSObject, ObservableObject, WKNavigationDelegate {
    @Published private(set) var message = ""
    @Published private(set) var working = false
    @Published private(set) var supportedPage = false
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

    private func samePosting(_ current: URL?) -> Bool {
        guard let current, board?.posting(current) != nil,
              let original = job.applicationURL ?? job.jobUrl,
              let hosted = job.jobUrl else { return false }
        return [original,hosted].contains { reference in
            current.path.trimmingCharacters(in:CharacterSet(charactersIn:"/")) ==
            reference.path.trimmingCharacters(in:CharacterSet(charactersIn:"/"))
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        supportedPage = false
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

    func inspect(profile: PhoneProfile, resume: PhoneResume?, fill: Bool) async {
        guard supportedPage, let current = webView.url, let host = current.host?.lowercased(),
              samePosting(current), !working else { return }
        working = true
        defer { working = false }
        do {
            let resumeArgument: [String:String] = fill ? (resume.map { ["data":$0.bytes.base64EncodedString(),"name":$0.filename,"type":$0.mime] } ?? [:]) : [:]
            let result = try await webView.callAsyncJavaScript(Self.formScript, arguments:[
                "expectedOrigin":"https://"+host, "expectedPath":current.path.trimmingCharacters(in:CharacterSet(charactersIn:"/")),
                "answers":fill ? profile.contact : [:], "documentFile":resumeArgument, "fill":fill
            ], in:nil, contentWorld:world) as? [String:Any]
            guard samePosting(webView.url), let result, result["found"] as? Bool == true else {
                readiness(false)
                message = "Open the employer’s application form. This page has no supported form to check."
                return
            }
            let missing = result["missing"] as? Int ?? 1
            let hasFile = result["attached"] as? Bool == true
            let ready = missing == 0 && hasFile
            readiness(ready)
            if ready {
                message = "Required fields and the resume are present. Review the employer’s form before submitting."
            } else {
                let fields = missing > 0 ? "\(missing) required fields still need attention." : "The required fields look complete."
                message = fields + (hasFile ? "" : " Attach your resume on the employer’s form.")
            }
        } catch {
            readiness(false)
            message = "This form couldn’t be checked. Review and complete it yourself on the employer’s page."
        }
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
    return {found:true, missing:invalid + ariaMissing + (notAvailable ? 1 : 0), attached:!!fileInput?.files.length};
    """
}

struct EmployerReviewView: View {
    @ObservedObject var form: EmployerForm
    let profile: PhoneProfile
    let resume: PhoneResume?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing:0) {
                if !form.message.isEmpty {
                    Text(form.message).font(.footnote).frame(maxWidth:.infinity,alignment:.leading).padding(12)
                }
                if form.supportedPage {
                    HStack {
                        Button("Fill Profile & Resume") { Task { await form.inspect(profile:profile,resume:resume,fill:true) } }
                        Spacer()
                        Button("Check Form") { Task { await form.inspect(profile:profile,resume:nil,fill:false) } }
                    }
                    .font(.footnote.weight(.semibold)).padding(12).disabled(form.working)
                }
                EmployerWebView(webView:form.webView)
            }
            .navigationTitle("Employer Application")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement:.primaryAction) { Button("Reload",systemImage:"arrow.clockwise") { form.reload() } }
            }
        }
    }
}

private struct EmployerWebView: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

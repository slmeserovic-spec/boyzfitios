import UIKit
import WebKit

/// Arayüz www/index.html içinde; telefonla ilgili her şeyi buradan ister.
final class WebScreen: UIViewController, WKUIDelegate, WKNavigationDelegate {
    private let recorder: Recorder
    private var web: WKWebView!
    private let dark = UIColor(red: 21 / 255, green: 24 / 255, blue: 27 / 255, alpha: 1)

    // prompt() yanıtı beklediği için arayüz sonucu anında alır
    private static let bridge = """
    (() => {
      const call = (...a) => prompt(JSON.stringify(a));
      window.BoyzNative = {
        web: true,
        get: k => call('get', k) || 'null',
        put: (k, v) => { call('put', k, v); },
        poll: (s, p) => call('poll', s, p),
        who: b => { call('who', b); },
        mute: on => { call('mute', on ? 1 : 0); },
        plan: (r, w, n) => { call('plan', r, w, n); },
        toggle: () => call('toggle'),
        finish: (s, p) => call('finish', s, p),
        share: (d, n) => { call('share', d, n); },
      };
    })();
    """

    init(recorder: Recorder) {
        self.recorder = recorder
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("kullanılmıyor") }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = dark
        let c = WKWebViewConfiguration()
        c.setURLSchemeHandler(Files(), forURLScheme: "boyzfit")
        c.userContentController.addUserScript(
            WKUserScript(source: WebScreen.bridge, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        c.mediaTypesRequiringUserActionForPlayback = []
        c.applicationNameForUserAgent = "BoyzFit/2.0"
        web = WKWebView(frame: .zero, configuration: c)
        web.uiDelegate = self
        web.navigationDelegate = self
        web.isOpaque = false
        web.backgroundColor = dark
        web.scrollView.backgroundColor = dark
        web.scrollView.isScrollEnabled = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(web)
        let s = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            web.topAnchor.constraint(equalTo: s.topAnchor), web.bottomAnchor.constraint(equalTo: s.bottomAnchor),
            web.leadingAnchor.constraint(equalTo: s.leadingAnchor), web.trailingAnchor.constraint(equalTo: s.trailingAnchor),
        ])
        open()
        #if DEBUG
        // Bulut Mac'teki deneme: koşuyu kendisi başlatır
        if CommandLine.arguments.contains("-deneme") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                self?.web.evaluateJavaScript("document.querySelector('.go').click()", completionHandler: nil)
            }
        }
        #endif
    }

    private func open() {
        if let u = URL(string: "boyzfit://app/index.html") { web.load(URLRequest(url: u)) }
    }

    // iOS belleği boşaltırsa sayfa yeniden açılır; koşu Recorder içinde sürer
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { open() }

    @objc(webView:decidePolicyForNavigationAction:decisionHandler:)
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.request.url?.scheme == "boyzfit" ? .allow : .cancel)
    }

    @objc(webView:runJavaScriptTextInputPanelWithPrompt:defaultText:initiatedByFrame:completionHandler:)
    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (String?) -> Void) {
        guard frame.isMainFrame,
              let a = (try? JSONSerialization.jsonObject(with: Data(prompt.utf8))) as? [Any],
              let name = a.first as? String else {
            completionHandler(nil)
            return
        }
        func str(_ i: Int) -> String { i < a.count ? a[i] as? String ?? "" : "" }
        func int(_ i: Int) -> Int { i < a.count ? max(0, a[i] as? Int ?? 0) : 0 }
        switch name {
        case "get":
            completionHandler(Store.read(str(1)).map { String(decoding: $0, as: UTF8.self) })
        case "put":
            Store.write(str(1), Data(str(2).utf8))
            completionHandler("ok")
        case "poll":
            completionHandler(recorder.poll(int(1), int(2)))
        case "who":
            recorder.who(int(1))
            completionHandler("ok")
        case "mute":
            recorder.mute(int(1) == 1)
            completionHandler("ok")
        case "plan":
            recorder.setPlan(int(1), int(2), int(3))
            completionHandler("ok")
        case "toggle":
            completionHandler(recorder.toggle())
        case "finish":
            completionHandler(recorder.finish(int(1), int(2)))
        case "share":
            completionHandler("ok")
            share(str(1), str(2))
        default:
            completionHandler(nil)
        }
    }

    /// PNG dosya olarak paylaşılır, böylece saydam zemin korunur.
    private func share(_ dataUrl: String, _ name: String) {
        guard let comma = dataUrl.firstIndex(of: ","),
              let png = Data(base64Encoded: String(dataUrl[dataUrl.index(after: comma)...])) else { return }
        let safe = (name as NSString).lastPathComponent
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(safe.isEmpty ? "boyzfit.png" : safe)
        do { try png.write(to: file) } catch { return }
        present(UIActivityViewController(activityItems: [file], applicationActivities: nil), animated: true)
    }
}

/// boyzfit://app/... adreslerini uygulamanın içindeki www klasöründen verir.
final class Files: NSObject, WKURLSchemeHandler {
    private let types = ["html": "text/html; charset=utf-8", "css": "text/css; charset=utf-8", "js": "text/javascript; charset=utf-8",
                         "svg": "image/svg+xml", "png": "image/png", "woff2": "font/woff2"]

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url,
              let file = Bundle.main.resourceURL?.appendingPathComponent("www").appendingPathComponent(url.lastPathComponent),
              let data = try? Data(contentsOf: file),
              let r = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [
                "Content-Type": types[file.pathExtension] ?? "application/octet-stream",
                "Content-Length": String(data.count),
              ]) else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        task.didReceive(r)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}

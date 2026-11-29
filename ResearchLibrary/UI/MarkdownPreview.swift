import SwiftUI
import WebKit

struct MarkdownField: View {
    let label: String
    @Binding var source: String
    @State private var preview = false
    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Text(label).font(.headline)
                Spacer()
                Picker(label + " mode", selection: $preview) {
                    Text("Edit").tag(false)
                    Text("Preview").tag(true)
                }.labelsHidden().pickerStyle(.segmented).fixedSize().accessibilityLabel(label + " mode")
            }
            if preview { MarkdownPreview(source: source).frame(minHeight: 185) }
            else { TextEditor(text: $source).font(.body).frame(minHeight: 95).accessibilityLabel(label + " Markdown source") }
        }
    }
}

struct MarkdownPreview: NSViewRepresentable {
    let source: String
    final class Coordinator: NSObject, WKNavigationDelegate {
        var source = ""
        var ready = false
        var page: URL?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            ready = true
            render(webView)
        }
        func render(_ web: WKWebView) {
            guard ready else { return }
            web.callAsyncJavaScript("window.showSource(source)", arguments: ["source":source], in: nil, in: .page, completionHandler: nil)
        }
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            decisionHandler(action.request.url == page && action.targetFrame?.isMainFrame == true ? .allow : .cancel)
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        if let dir = Bundle.main.url(forResource: "Render", withExtension: "bundle") {
            let page = dir.appendingPathComponent("preview.html")
            context.coordinator.page = page
            web.loadFileURL(page, allowingReadAccessTo: dir)
        }
        return web
    }
    func updateNSView(_ web: WKWebView, context: Context) {
        if context.coordinator.source != source {
            context.coordinator.source = source
            context.coordinator.render(web)
        }
    }
}

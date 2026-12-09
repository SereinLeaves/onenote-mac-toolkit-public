import Foundation
import WebKit

/// A visible heading extracted from a page or selection HTML fragment.
public struct Heading: Equatable, Sendable {
    public let level: Int
    public let title: String
    public let id: String?

    public init(level: Int, title: String, id: String? = nil) {
        self.level = level
        self.title = title
        self.id = id
    }
}

/// Extracts visible markup data without loading the input as a web page.
public enum PageMarkup {
    public struct Analysis: Equatable, Sendable {
        public let tags: [[String]]
        public let headings: [Heading]
        public let imageCount: Int

        public init(tags: [[String]], headings: [Heading], imageCount: Int) {
            self.tags = tags
            self.headings = headings
            self.imageCount = imageCount
        }
    }

    public enum MarkupError: Error {
        case inertDocumentLoadFailed
        case unexpectedEvaluationResult
        case serializationFailure
    }

    /// Parses HTML once and returns visible tag rows, headings, and image count.
    @MainActor
    public static func analyze(in html: String) async throws -> Analysis {
        let document = try await makeInertDocument()
        defer { document.close() }
        return try await document.analyze(html: html)
    }

    /// Returns `[tag, text]` rows in document order. Empty tag names are ignored.
    @MainActor
    public static func tags(in html: String) async throws -> [[String]] {
        try await analyze(in: html).tags
    }

    /// Returns nonempty visible `h1`...`h6` headings in document order.
    @MainActor
    public static func headings(in html: String) async throws -> [Heading] {
        try await analyze(in: html).headings
    }

    /// Counts visible `img` elements; images in excluded subtrees are not counted.
    @MainActor
    public static func imageCount(in html: String) async throws -> Int {
        try await analyze(in: html).imageCount
    }

    /// Builds a directory for this selection HTML only. Fragment links refer to
    /// IDs in exported selection HTML, not to addressable OneNote paragraphs.
    @MainActor
    public static func headingContentsHTML(in selectionHTML: String) async throws -> String {
        let headings = try await headings(in: selectionHTML)
        var html = "<nav class=\"page-markup-contents\" aria-label=\"页内标题目录\"><ol>"
        for heading in headings {
            html += "<li class=\"heading-level-\(heading.level)\">"
            if let id = heading.id {
                html += "<a href=\"#\(escapeHTML(id))\">\(escapeHTML(heading.title))</a>"
            } else {
                html += "<span>\(escapeHTML(heading.title))</span>"
            }
            html += "</li>"
        }
        return html + "</ol></nav>"
    }

    /// Encodes tag rows as RFC 4180-style CSV, including empty fields.
    /// Kept independent of TableText so this module has no reverse dependency.
    public static func tagsCSV(_ rows: [[String]]) -> String {
        guard !rows.isEmpty else { return "" }
        var result = ""
        for row in rows {
            let cells = row.isEmpty ? [""] : row
            for (index, cell) in cells.enumerated() {
                if index > 0 { result.append(",") }
                result += csvField(cell)
            }
            result += "\r\n"
        }
        return result
    }

    /// Serializes rows as UTF-8 XML: `<tags><tag><name/><text/></tag></tags>`.
    public static func tagsXML(_ rows: [[String]]) throws -> String {
        let root = XMLElement(name: "tags")
        let document = XMLDocument(rootElement: root)
        document.version = "1.0"
        document.characterEncoding = "UTF-8"

        for row in rows {
            let entry = XMLElement(name: "tag")
            entry.addChild(XMLElement(name: "name", stringValue: row.count > 0 ? row[0] : ""))
            entry.addChild(XMLElement(name: "text", stringValue: row.count > 1 ? row[1] : ""))
            root.addChild(entry)
        }

        let data = document.xmlData(options: [])
        guard let xml = String(data: data, encoding: .utf8) else {
            throw MarkupError.serializationFailure
        }
        return xml
    }

    @MainActor
    private static func makeInertDocument() async throws -> InertMarkupDocument {
        // This is a second line of defense: DOMParser documents are inert, and
        // WebKit must still block every subresource if a parser engine changes.
        let rules = #"[{"trigger":{"url-filter":".*"},"action":{"type":"block"}}]"#
        let ruleList = try await WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "PageMarkup.BlockAllResources",
            encodedContentRuleList: rules
        )
        guard let ruleList else { throw MarkupError.inertDocumentLoadFailed }
        let document = InertMarkupDocument(ruleList: ruleList)
        try await document.prepare()
        return document
    }

    private static func csvField(_ field: String) -> String {
        let needsQuotes = field.contains(",")
            || field.contains("\"")
            || field.contains(where: { $0 == "\n" || $0 == "\r" || $0 == "\r\n" })
        guard needsQuotes else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private static func escapeHTML(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }
}

@MainActor
private final class InertMarkupDocument: NSObject, WKNavigationDelegate {
    private let webView: WKWebView
    private var allowsInitialNavigation = true
    private var loadContinuation: CheckedContinuation<Void, Error>?

    init(ruleList: WKContentRuleList) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        configuration.userContentController.add(ruleList)
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: configuration)
        super.init()
        webView.navigationDelegate = self
    }

    func prepare() async throws {
        try await withCheckedThrowingContinuation { continuation in
            loadContinuation = continuation
            // Only this fixed, trusted shell is ever loaded. Untrusted input is
            // passed later as a JavaScript argument, never interpolated as code.
            let shell = """
            <!doctype html><html><head><meta charset="utf-8">
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'none'; base-uri 'none'; form-action 'none'">
            </head><body></body></html>
            """
            webView.loadHTMLString(shell, baseURL: nil)
        }
    }

    func analyze(html: String) async throws -> PageMarkup.Analysis {
        // callAsyncJavaScript 把该字符串作为函数体执行，参数以同名局部变量注入。
        // 外来 HTML 只作为字符串实参传入，绝不插入这段代码。
        let function = #"""
        const parsed = new DOMParser().parseFromString(html, "text/html");
        const body = parsed.body;
        if (!body) return {tags: [], headings: [], imageCount: 0};

        const excludedNames = new Set(["head", "template", "script", "style"]);
        const blockNames = new Set([
            "address", "article", "aside", "blockquote", "dd", "div", "dl", "dt",
            "fieldset", "figcaption", "figure", "footer", "form", "h1", "h2", "h3",
            "h4", "h5", "h6", "header", "hr", "li", "main", "nav", "ol", "p", "pre",
            "section", "table", "tbody", "td", "tfoot", "th", "thead", "tr", "ul"
        ]);
        const asciiWhitespace = /[ \t\n\r\v\f]/;

        const isVisible = (element) => {
            for (let current = element; current; current = current.parentElement) {
                const name = current.localName;
                if (excludedNames.has(name) || current.hasAttribute("hidden")) return false;
                const aria = current.getAttribute("aria-hidden");
                if (aria && aria.trim().toLowerCase() === "true") return false;
                if (current === body) break;
            }
            return true;
        };

        const appendSeparator = (buffer) => {
            if (buffer.value.length > 0 && !asciiWhitespace.test(buffer.value.slice(-1))) {
                buffer.value += " ";
            }
        };

        const collectText = (node, buffer) => {
            for (const child of node.childNodes) {
                if (child.nodeType === Node.TEXT_NODE) {
                    buffer.value += child.data;
                    continue;
                }
                if (child.nodeType !== Node.ELEMENT_NODE || !isVisible(child)) continue;
                const name = child.localName;
                if (name === "br") {
                    appendSeparator(buffer);
                    continue;
                }
                const isBlock = blockNames.has(name);
                if (isBlock) appendSeparator(buffer);
                collectText(child, buffer);
                if (isBlock) appendSeparator(buffer);
            }
        };

        const visibleText = (element) => {
            const buffer = {value: ""};
            collectText(element, buffer);
            return buffer.value
                .replace(/[ \t\n\r\v\f]+/g, " ")
                .replace(/^[ \t\n\r\v\f]+|[ \t\n\r\v\f]+$/g, "");
        };

        const tags = [];
        for (const element of body.querySelectorAll("[data-tag]")) {
            if (!isVisible(element)) continue;
            const text = visibleText(element);
            for (const piece of element.getAttribute("data-tag").split(",")) {
                const name = piece.trim();
                if (name.length > 0) tags.push([name, text]);
            }
        }

        const headings = [];
        for (const element of body.querySelectorAll("h1,h2,h3,h4,h5,h6")) {
            if (!isVisible(element)) continue;
            const title = visibleText(element);
            if (title.length === 0) continue;
            const level = Number(element.localName.substring(1));
            const id = element.getAttribute("id");
            const dataID = element.getAttribute("data-id");
            const identifier = id && id.trim().length > 0 ? id.trim()
                : dataID && dataID.trim().length > 0 ? dataID.trim() : null;
            const heading = {level, title};
            if (identifier !== null) heading.id = identifier;
            headings.push(heading);
        }

        let imageCount = 0;
        for (const image of body.querySelectorAll("img")) {
            if (isVisible(image)) imageCount += 1;
        }
        return {tags, headings, imageCount};
        """#

        let value = try await withCheckedThrowingContinuation { continuation in
            webView.callAsyncJavaScript(
                function,
                arguments: ["html": html],
                in: nil,
                in: .page
            ) { result in
                switch result {
                case .success(let value): continuation.resume(returning: value)
                case .failure(let error): continuation.resume(throwing: error)
                }
            }
        }
        guard let result = value as? [String: Any],
              let tags = result["tags"] as? [[String]],
              let rawHeadings = result["headings"] as? [[String: Any]],
              let imageCount = result["imageCount"] as? NSNumber else {
            throw PageMarkup.MarkupError.unexpectedEvaluationResult
        }

        var headings: [Heading] = []
        headings.reserveCapacity(rawHeadings.count)
        for raw in rawHeadings {
            guard let title = raw["title"] as? String,
                  let level = raw["level"] as? NSNumber else {
                throw PageMarkup.MarkupError.unexpectedEvaluationResult
            }
            headings.append(Heading(level: level.intValue, title: title, id: raw["id"] as? String))
        }
        return PageMarkup.Analysis(tags: tags, headings: headings, imageCount: imageCount.intValue)
    }

    func close() {
        webView.stopLoading()
        webView.navigationDelegate = nil
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        let isTrustedShell = allowsInitialNavigation
            && navigationAction.targetFrame?.isMainFrame == true
            && navigationAction.request.url?.absoluteString == "about:blank"
        allowsInitialNavigation = false
        decisionHandler(isTrustedShell ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loadContinuation?.resume()
        loadContinuation = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        failLoad(with: error)
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error
    ) {
        failLoad(with: error)
    }

    private func failLoad(with error: Error) {
        loadContinuation?.resume(throwing: error)
        loadContinuation = nil
    }
}

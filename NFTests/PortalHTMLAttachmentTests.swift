import Foundation
import Testing
@testable import NF

struct PortalHTMLAttachmentTests {
    private let source = URL(string: "https://portal.example/api/artifacts/files/report")!

    @Test func identifiesHTMLAttachmentsAndRejectsLoginRedirects() throws {
        let html = try #require(HTTPURLResponse(url: source, statusCode: 200, httpVersion: nil,
            headerFields: ["Content-Type": "application/xhtml+xml"]))
        let login = try #require(HTTPURLResponse(url: source.deletingLastPathComponent().appendingPathComponent("login"),
            statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/html"]))
        #expect(PortalTextAttachment.isHTML(html, for: source))
        #expect(!PortalTextAttachment.isHTML(login, for: source))
        #expect(PortalTextAttachment.isHTMLFileName("보고서.HTM"))
        #expect(!PortalTextAttachment.isHTMLFileName("보고서.md"))
    }

    @Test func externalBrowserUsesOnlyTheAuthenticatedOriginalAttachmentURL() {
        let origin = "https://portal.example"
        let incoming = URL(string: source.absoluteString + "?download=1#section")!
        let url = PortalMarkdownEditorURL.forArtifact(incoming, origin: origin, mode: .externalHTML)
        #expect(url?.absoluteString == source.absoluteString + "?original=1")
        for address in [
            "https://other.example/api/artifacts/files/report",
            "https://portal.example:8443/api/artifacts/files/report",
            "https://user@portal.example/api/artifacts/files/report",
            "https://portal.example/api/artifacts/files/report/markdown",
        ] {
            #expect(PortalMarkdownEditorURL.forArtifact(URL(string: address)!, origin: origin, mode: .externalHTML) == nil)
        }
    }

    @Test func preservesHTMLBytesAndUsesBOMThenDeclaredEncoding() throws {
        let html = Data("<meta charset='EUC-KR'><h1>보고서</h1>".utf8)
        let response = try #require(HTTPURLResponse(url: source, statusCode: 200, httpVersion: nil,
            headerFields: ["Content-Type": "text/html; charset=utf-8"]))
        let withoutCharset = try #require(HTTPURLResponse(url: source, statusCode: 200, httpVersion: nil,
            headerFields: ["Content-Type": "text/html"]))
        let withBOM = Data([0xFF, 0xFE, 0x41, 0x00])
        #expect(PortalTextAttachment.html(html, response: response) == .html(html, encoding: "utf-8"))
        #expect(PortalTextAttachment.html(html, response: withoutCharset) == .html(html, encoding: "EUC-KR"))
        #expect(PortalTextAttachment.html(withBOM, response: response) == .html(withBOM, encoding: "UTF-16LE"))
    }
}

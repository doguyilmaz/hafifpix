import Foundation

/// Conservative native SVG minifier: strips comments, editor metadata,
/// DOCTYPE/XML declaration, and inter-element whitespace. Deliberately avoids
/// risky transforms (path rewriting, precision reduction) — correctness first.
public enum SVGMinifier {
    private static let junkElements: Set<String> = [
        "sodipodi:namedview",
    ]
    private static let junkNamespaces = ["inkscape", "sodipodi", "sketch", "figma", "dc", "cc", "rdf"]

    public static func minify(_ data: Data) throws -> Data {
        let document = try XMLDocument(data: data, options: [.nodePreserveCDATA, .nodePreserveWhitespace, .nodeLoadExternalEntitiesNever])
        guard let root = document.rootElement(), root.name?.lowercased() == "svg" else {
            throw MinifyError.notSVG
        }

        guard document.dtd == nil || document.dtd?.children?.isEmpty != false else { throw MinifyError.verificationFailed }
        clean(element: root)
        let xml = root.xmlString
        for prefix in junkNamespaces where !xml.contains("\(prefix):") {
            root.removeNamespace(forPrefix: prefix)
        }

        var output = root.xmlString(options: [.nodeCompactEmptyElement])
        // XMLDocument can leave runs of whitespace between attributes/tags intact;
        // the tree walk already removed whitespace-only text nodes, so what's
        // left is semantic. Just trim the outside.
        output = output.trimmingCharacters(in: .whitespacesAndNewlines)

        guard let result = output.data(using: .utf8) else { throw MinifyError.encodingFailed }

        // Sanity: the result must still parse and keep the svg root.
        let reparsed = try XMLDocument(data: result, options: [.nodeLoadExternalEntitiesNever])
        guard reparsed.rootElement()?.name?.lowercased() == "svg" else {
            throw MinifyError.verificationFailed
        }
        return result
    }

    private static func clean(element: XMLElement) {
        let name = element.localName?.lowercased() ?? ""
        guard !["text", "tspan", "textpath", "title", "desc", "style", "script", "foreignobject", "metadata"].contains(name),
              element.attribute(forName: "xml:space")?.stringValue != "preserve" else { return }
        var indicesToRemove: [Int] = []

        let children = element.children ?? []
        for (index, child) in children.enumerated() {
            switch child.kind {
            case .comment, .processingInstruction, .DTDKind:
                indicesToRemove.append(index)
            case .text:
                if let text = child.stringValue,
                   text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   children.count > 1 {
                    indicesToRemove.append(index)
                }
            case .element:
                guard let childElement = child as? XMLElement, let name = childElement.name?.lowercased() else { break }
                if junkElements.contains(name) || junkNamespaces.contains(where: { name.hasPrefix("\($0):") }) {
                    indicesToRemove.append(index)
                } else {
                    clean(element: childElement)
                }
            default:
                break
            }
        }

        for index in indicesToRemove.reversed() {
            element.removeChild(at: index)
        }

        for attribute in element.attributes ?? [] {
            guard let name = attribute.name?.lowercased() else { continue }
            let isJunkAttr = junkNamespaces.contains { name.hasPrefix("\($0):") }
            let isJunkNamespaceDecl = junkNamespaces.contains { name == "xmlns:\($0)" }
            if isJunkAttr || isJunkNamespaceDecl {
                element.removeAttribute(forName: attribute.name!)
            }
        }
    }

    public enum MinifyError: Error, LocalizedError {
        case notSVG
        case encodingFailed
        case verificationFailed

        public var errorDescription: String? {
            switch self {
            case .notSVG: LC("Not an SVG document")
            case .encodingFailed: LC("Could not encode minified SVG")
            case .verificationFailed: LC("Minified SVG failed verification")
            }
        }
    }
}

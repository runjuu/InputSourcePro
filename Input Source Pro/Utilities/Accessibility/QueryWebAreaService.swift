import AXSwift
import Cocoa

class QueryWebAreaService {
    enum Failure: Error {
        case traversalLimitReached
    }

    private static let maxVisitedNodes = 2048
    private static let newTabFooterSchemes: Set<String> = ["chrome", "edge", "ego"]

    let windowElement: Element
    private let fetchChildren: (Element) throws -> [Element]?

    init(
        windowElement: Element,
        fetchChildren: @escaping (Element) throws -> [Element]? = QueryWebAreaService.accessibilityChildren
    ) {
        self.windowElement = windowElement
        self.fetchChildren = fetchChildren
    }

    func perform(documentURL: URL? = nil) throws -> Element? {
        try fetchScrollArea(documentURL: documentURL)
    }

    func whaleContent(focusedElement: UIElement?) throws -> (
        urls: [URL], focusedURL: URL?, addressBarValue: String?, searchIncomplete: Bool
    ) {
        var stack = [windowElement]
        var webAreas: [Element] = []
        var addressBarValue: String?
        var visitedCount = 0
        var childReadFailed = false

        func collectedWebArea(for element: UIElement) -> Element? {
            webAreas.first { CFEqual($0.rawElement, element.element) }
        }

        while visitedCount < Self.maxVisitedNodes, let element = stack.popLast() {
            visitedCount += 1
            let uiElement = UIElement(element.rawElement)
            let classes = uiElement.domClassList()
            if classes.contains("SidebarHost") {
                continue
            }

            if element.role == "AXWebArea" {
                webAreas.append(element)
                continue
            }

            if classes.contains("OmniboxViewViews") {
                addressBarValue = uiElement.safeString(attribute: .value)
            }
            do {
                stack.append(contentsOf: try fetchChildren(element) ?? [])
            } catch {
                if webAreas.isEmpty && addressBarValue == nil {
                    throw error
                }
                if error as? AXError == .cannotComplete {
                    let focusedURL = focusedElement.flatMap(collectedWebArea(for:))?.url
                    return (webAreas.compactMap(\.url), focusedURL, addressBarValue, true)
                }
                childReadFailed = true
            }
        }

        let searchIncomplete = childReadFailed || !stack.isEmpty
        var focusedURL: URL?
        var outermostWebArea: UIElement?
        var ancestor = focusedElement
        for _ in 0..<128 {
            guard let element = ancestor else { break }
            if CFEqual(element.element, windowElement.rawElement) {
                focusedURL = try? outermostWebArea?.attribute(.url)
                break
            }
            if let webArea = collectedWebArea(for: element) {
                focusedURL = webArea.url
                break
            }
            if searchIncomplete {
                do {
                    let role: String? = try element.attribute(.role)
                    let classes: [String] = try element.attribute("AXDOMClassList") ?? []
                    if role == nil || classes.contains("SidebarHost") {
                        outermostWebArea = nil
                    } else if role == "AXWebArea" {
                        outermostWebArea = element
                    }
                } catch {
                    if error as? AXError == .cannotComplete { break }
                    outermostWebArea = nil
                }
            }
            ancestor = try? element.attribute(.parent)
        }

        var urls = webAreas.compactMap(\.url)
        if let focusedURL, !urls.contains(focusedURL) {
            urls.append(focusedURL)
        }

        return (urls, focusedURL, addressBarValue, searchIncomplete)
    }

    private func fetchScrollArea(documentURL: URL?) throws -> Element? {
        var stack: [Element] = [windowElement]
        var fallback: Element?
        var visitedCount = 0

        while visitedCount < Self.maxVisitedNodes, let element = stack.popLast() {
            visitedCount += 1
            if element.role == "AXWebArea" {
                let url = element.url
                let scheme = url?.scheme?.lowercased()
                let host = url?.host?.lowercased()
                // Chromium keeps this hidden footer in the window after an NTP closes.
                // Other internal pages, including the real NTP, are still eligible.
                guard scheme != "chrome-extension",
                      !(host == "newtab-footer" && scheme.map(Self.newTabFooterSchemes.contains) == true)
                else { continue }

                if documentURL == nil || url == documentURL {
                    return element
                }
                if fallback == nil {
                    fallback = element
                }
                // Only inspect sibling web areas, not the page's DOM or iframes.
                continue
            }

            do {
                stack.append(contentsOf: try fetchChildren(element) ?? [])
            } catch {
                // Searching for a document match must not discard a usable fallback
                // if another part of the accessibility tree disappears.
                if fallback == nil { throw error }
            }
        }

        guard stack.isEmpty else { throw Failure.traversalLimitReached }
        return fallback
    }

    private static func accessibilityChildren(_ element: Element) throws -> [Element]? {
        let rawElementsOptional: [AXUIElement]? = try {
            if element.role == "AXTable" || element.role == "AXOutline" {
                return try UIElement(element.rawElement).attribute(.visibleRows)
            }
            return try UIElement(element.rawElement).attribute(.children)
        }()

        guard let rawElements = rawElementsOptional else {
            return nil
        }

        return rawElements
            .map { Element.initialize(rawElement: $0) }
            .compactMap { $0 }
    }
}

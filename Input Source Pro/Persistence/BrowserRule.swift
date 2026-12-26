import Cocoa

enum BrowserRuleType: Int32, CaseIterable {
    case domainSuffix = 0
    case domain = 1
    case urlRegex = 2

    var name: String {
        switch self {
        case .domainSuffix:
            return "DOMAIN-SUFFIX"
        case .domain:
            return "DOMAIN"
        case .urlRegex:
            return "URL-REGEX"
        }
    }

    var explanation: String {
        return "\(name) Explanation".i18n()
    }

    var placeholder: String {
        switch self {
        case .domainSuffix:
            return "Domain".i18n()
        case .domain:
            return "Exact Host".i18n()
        case .urlRegex:
            return "Regular Expression".i18n()
        }
    }
}

extension BrowserRule {
    @MainActor
    var forcedKeyboard: InputSource? {
        forcedKeyboard(in: InputSource.sources)
    }

    @MainActor
    func forcedKeyboard(in sources: @autoclosure () -> [InputSource]) -> InputSource? {
        guard let inputSourceId, !inputSourceId.isEmpty else { return nil }
        return InputSource.resolvePersistedIdentifier(inputSourceId, in: sources())
    }

    var type: BrowserRuleType {
        get {
            return BrowserRuleType(rawValue: typeValue) ?? .domainSuffix
        }

        set {
            typeValue = newValue.rawValue
        }
    }

    @MainActor
    var hasConfiguredAction: Bool {
        hasConfiguredAction(in: InputSource.sources)
    }

    @MainActor
    func hasConfiguredAction(in sources: @autoclosure () -> [InputSource]) -> Bool {
        hideIndicator || forceEnglishPunctuation || functionKeyMode != nil || keyboardRestoreStrategy != nil
            || forcedKeyboard(in: sources()) != nil
    }

    var trimmedFriendlyName: String {
        (friendlyName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var displayTitle: String {
        if type == .urlRegex, !trimmedFriendlyName.isEmpty {
            return trimmedFriendlyName
        }
        return (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func validate(url: URL) -> Bool {
        return Self.validate(type: type, url: url, value: value)
    }

    func id() -> String {
        return "\(type.name)_\(value ?? "")_\(createdAt?.timeIntervalSince1970 ?? 0)"
    }
}

extension BrowserRule {
    @MainActor
    static func firstEnabledRule(
        matching url: URL,
        in rules: [BrowserRule],
        inputSources: @MainActor () -> [InputSource] = { InputSource.sources }
    ) -> BrowserRule? {
        lazy var sources = inputSources()
        if let override = rules.first(where: {
            $0.isHostKeyboardOverride && !$0.disabled && $0.type == .domain
                && $0.validate(url: url) && $0.forcedKeyboard(in: sources) != nil
        }) {
            return override
        }
        return rules.first { !$0.disabled && $0.validate(url: url) && $0.hasConfiguredAction(in: sources) }
    }

    static func sampleURL(from sampleValue: String) -> URL? {
        guard !sampleValue.isEmpty else { return nil }
        let hasScheme = sampleValue.range(of: #"^[^:/?#]+://"#, options: .regularExpression) != nil
        let allowsMissingHost = sampleValue.range(
            of: #"^(file:/|(about|blob|data|view-source):(?![0-9]))"#, options: [.regularExpression, .caseInsensitive]
        ) != nil
        let prefix = sampleValue.hasPrefix("//") ? "http:" : "http://"
        let address = hasScheme || allowsMissingHost ? sampleValue : prefix + sampleValue
        guard let url = URL(string: address) else { return nil }
        let normalized = Browser.normalizeNewTab(url)
        guard normalized.host?.isEmpty == false || (allowsMissingHost && !normalized.path.isEmpty) else { return nil }
        return normalized.removeFragment()
    }

    static func validate(type: BrowserRuleType, url: URL, value: String?) -> Bool {
        switch type {
        case .domainSuffix:
            guard let suffix = normalizedDomain(value),
                  let host = normalizedDomain(url.host)
            else { return false }

            return host == suffix || host.hasSuffix(".\(suffix)")
        case .domain:
            guard let domain = normalizedDomain(value),
                  let host = normalizedDomain(url.host)
            else { return false }

            return host == domain
        case .urlRegex:
            guard let pattern = value?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !pattern.isEmpty
            else { return false }
            if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) {
                return regex.matches(url.absoluteString)
            }
            return false
        }
    }

    static func normalizedDomain(_ value: String?) -> String? {
        let domain = value?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            .lowercased()

        guard let domain, !domain.isEmpty else { return nil }
        return domain
    }
}

extension BrowserRule {
    var keyboardRestoreStrategy: KeyboardRestoreStrategy? {
        guard let rawValue = keyboardRestoreStrategyRaw
        else { return nil }

        return KeyboardRestoreStrategy(rawValue: rawValue)
    }

    var functionKeyMode: FKeyMode? {
        get {
            guard let rawValue = functionKeyModeRaw else { return nil }
            return FKeyMode(rawValue: rawValue)
        }
        set {
            functionKeyModeRaw = newValue?.rawValue
        }
    }
}

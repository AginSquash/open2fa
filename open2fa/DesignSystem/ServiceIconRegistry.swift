import UIKit

/// Offline icon and monogram registry for service badges.
/// Never performs network requests.
enum ServiceIconRegistry: Sendable {
    struct Entry: Identifiable, Hashable, Sendable {
        let id: String
        let title: String
        let symbolName: String
        let keywords: [String]
    }

    enum ResolvedBadge: Equatable, Sendable {
        case symbol(String)
        case monogram(String)
    }

    /// Curated offline catalog of monochrome SF Symbols for popular services and categories.
    static let catalog: [Entry] = [
        Entry(id: "github", title: L10n.About.github, symbolName: "chevron.left.forwardslash.chevron.right", keywords: ["github", "gitlab", "bitbucket", "code", "git"]),
        Entry(id: "google", title: "Google", symbolName: "g.circle", keywords: ["google", "gmail", "youtube", "gcp"]),
        Entry(id: "apple", title: "Apple", symbolName: "apple.logo", keywords: ["apple", "icloud", "mac"]),
        Entry(id: "steam", title: "Steam", symbolName: "gamecontroller", keywords: ["steam", "xbox", "playstation", "nintendo", "epic", "battle.net", "gaming", "game"]),
        Entry(id: "cloud", title: L10n.Icons.cloud, symbolName: "cloud", keywords: ["aws", "amazon", "azure", "cloudflare", "digitalocean", "hetzner", "vercel", "netlify", "heroku", "dropbox", "onedrive"]),
        Entry(id: "mail", title: L10n.Icons.mail, symbolName: "envelope", keywords: ["mail", "proton", "fastmail", "outlook", "yahoo", "tutanota", "zoho"]),
        Entry(id: "finance", title: L10n.Icons.finance, symbolName: "creditcard", keywords: ["bank", "pay", "paypal", "stripe", "wise", "revolut", "chase", "mercury", "tinkoff", "sber", "alfa"]),
        Entry(id: "crypto", title: L10n.Icons.crypto, symbolName: "bitcoinsign.circle", keywords: ["binance", "coinbase", "kraken", "bybit", "okx", "bitcoin", "crypto", "wallet"]),
        Entry(id: "chat", title: L10n.Icons.messaging, symbolName: "bubble.left.and.bubble.right", keywords: ["slack", "discord", "telegram", "signal", "whatsapp", "teams", "zoom"]),
        Entry(id: "social", title: L10n.Icons.social, symbolName: "at", keywords: ["twitter", "reddit", "instagram", "facebook", "linkedin", "mastodon", "vk", "bluesky"]),
        Entry(id: "server", title: L10n.Icons.server, symbolName: "server.rack", keywords: ["ssh", "vpn", "wireguard", "tailscale", "synology", "proxmox", "docker", "kubernetes", "linode"]),
        Entry(id: "shop", title: L10n.Icons.shopping, symbolName: "bag", keywords: ["ebay", "shopify", "etsy", "aliexpress", "ozon", "wildberries"]),
        Entry(id: "work", title: L10n.Icons.work, symbolName: "briefcase", keywords: ["okta", "atlassian", "jira", "notion", "figma", "linear", "microsoft", "office", "365", "work"]),
        Entry(id: "vault", title: L10n.Settings.security, symbolName: "lock.shield", keywords: ["1password", "bitwarden", "keepass", "dashlane", "auth", "vault", "security"]),
        Entry(id: "globe", title: L10n.Icons.web, symbolName: "globe", keywords: ["domain", "namecheap", "godaddy", "dns", "web", "site"]),
        Entry(id: "key", title: L10n.Icons.key, symbolName: "key", keywords: ["key", "token", "otp", "2fa"])
    ]

    /// Resolves what to display inside `ServiceBadgeView`.
    /// Priority:
    /// 1. Explicit `customIcon` (matching a catalog entry `id` or direct SF Symbol name).
    /// 2. Matched catalog entry for `issuer` (case-insensitive, trimmed).
    /// 3. Clean 1–2 character monogram derived from `issuer` (or `name` if `issuer` is empty).
    /// 4. Fallback `lock.shield` symbol if both `issuer` and `name` have no usable characters.
    static func resolve(customIcon: String? = nil, issuer: String, name: String = "") -> ResolvedBadge {
        if let custom = customIcon?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            if let entry = entry(forID: custom) {
                return .symbol(entry.symbolName)
            }
            // A backup may refer to a symbol added in a newer OS. Keep the
            // stored value, but use the automatic badge until it can render.
            if UIImage(systemName: custom) != nil {
                return .symbol(custom)
            }
        }

        let normalizedIssuer = issuer.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !normalizedIssuer.isEmpty, let entry = matchCatalog(for: normalizedIssuer) {
            return .symbol(entry.symbolName)
        }

        if let letters = monogram(issuer: issuer, name: name) {
            return .monogram(letters)
        }

        return .symbol("lock.shield")
    }

    /// Looks up a catalog entry by its stable identifier (case-insensitive).
    static func entry(forID id: String) -> Entry? {
        let lower = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return catalog.first { $0.id == lower }
    }

    /// Generates a 1–2 character uppercase monogram for display when no known icon matches.
    static func monogram(issuer: String, name: String = "") -> String? {
        let primary = issuer.trimmingCharacters(in: .whitespacesAndNewlines)
        let source = primary.isEmpty ? name.trimmingCharacters(in: .whitespacesAndNewlines) : primary
        guard !source.isEmpty else { return nil }

        let words = source
            .split(whereSeparator: { $0.isWhitespace || $0 == "." || $0 == "-" || $0 == "_" || $0 == "@" })
            .map { word in word.filter { $0.isLetter || $0.isNumber } }
            .filter { !$0.isEmpty }

        guard let firstWord = words.first else {
            let fallback = source.filter { !$0.isWhitespace }
            guard let firstChar = fallback.first else { return nil }
            return String(firstChar).uppercased()
        }

        if words.count >= 2, let first = firstWord.first, let second = words[1].first {
            return (String(first) + String(second)).uppercased()
        }

        let prefix = firstWord.prefix(2)
        return String(prefix).uppercased()
    }

    /// Backward-compatible SF Symbol lookup (replaces `IssuerIcon.symbol(for:)`).
    static func symbol(for issuer: String) -> String {
        switch resolve(issuer: issuer) {
        case .symbol(let name):
            return name
        case .monogram:
            return "key"
        }
    }

    private static func matchCatalog(for normalizedIssuer: String) -> Entry? {
        for entry in catalog {
            if entry.keywords.contains(where: { normalizedIssuer.contains($0) }) {
                return entry
            }
        }
        return nil
    }
}

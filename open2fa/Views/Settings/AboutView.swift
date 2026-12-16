import SwiftUI

/// Calm Vault About screen (`Col 16 · About`).
/// Uses dynamic Bundle version, real dependencies (no SwiftOTP), and the repository's permissive LICENSE wording.
struct AboutView: View {
    private var versionString: String {
        let info = Bundle.main.infoDictionary
        let short = (info?["CFBundleShortVersionString"] as? String) ?? "1.0"
        let build = (info?["CFBundleVersion"] as? String) ?? "1"
        return "\(short) (\(build))"
    }

    var body: some View {
        ZStack {
            CalmColor.canvas.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    heroHeader
                    privacyCard
                    linksCard
                    licenseCard
                    librariesCard
                }
                .padding(.horizontal, CalmLayout.screenHorizontalPadding)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
        }
        .navigationTitle(L10n.About.title)
        .navigationBarTitleDisplayMode(.inline)
        .tint(CalmColor.ink)
    }

    private var heroHeader: some View {
        VStack(spacing: 12) {
            VaultMarkView(size: 68)

            VStack(spacing: 4) {
                Text(L10n.Common.appName)
                    .font(CalmTypography.pageTitle)
                    .foregroundStyle(CalmColor.ink)

                Text(L10n.About.version(versionString))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(CalmColor.secondary)

                Text(L10n.About.author)
                    .font(.footnote)
                    .foregroundStyle(CalmColor.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    private var privacyCard: some View {
        CalmCard(contentPadding: EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16)) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(CalmColor.ink)
                    .frame(width: 36, height: 36)
                    .background(CalmColor.surfaceSubtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.About.privacy)
                        .font(CalmTypography.issuer)
                        .foregroundStyle(CalmColor.ink)
                    Text(L10n.About.privacySummary)
                        .font(.footnote)
                        .foregroundStyle(CalmColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var linksCard: some View {
        CalmCard(contentPadding: EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0)) {
            externalLinkRow(
                icon: "chevron.left.forwardslash.chevron.right",
                title: L10n.About.github,
                subtitle: "AginSquash/open2fa",
                urlString: "https://github.com/AginSquash/open2fa"
            )
            CalmDivider(leadingInset: 60, trailingInset: 16)
            externalLinkRow(
                icon: "lock.doc",
                title: L10n.About.privacyPolicy,
                subtitle: "aginsquash.github.io/open2fa",
                urlString: "https://aginsquash.github.io/open2fa/about/privacy-policy"
            )
            CalmDivider(leadingInset: 60, trailingInset: 16)
            externalLinkRow(
                icon: "envelope",
                title: L10n.About.contact,
                subtitle: "vladislav.vrublevsky@gmail.com",
                urlString: "mailto:vladislav.vrublevsky@gmail.com"
            )
        }
    }

    private var licenseCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            CalmSectionHeader(L10n.About.license)
            CalmCard(contentPadding: EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16)) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L10n.About.copyright)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(CalmColor.ink)
                    Text(L10n.About.warranty)
                        .font(.footnote)
                        .foregroundStyle(CalmColor.secondary)
                    Text(L10n.About.liability)
                        .font(.footnote)
                        .foregroundStyle(CalmColor.secondary)
                }
            }
        }
    }

    private var librariesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            CalmSectionHeader(L10n.About.acknowledgements)
            CalmCard(contentPadding: EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0)) {
                libraryRow(
                    name: "CryptoSwift",
                    description: L10n.About.legacyCrypto,
                    urlString: "https://github.com/krzyzanowskim/CryptoSwift"
                )
                CalmDivider(leadingInset: 16, trailingInset: 16)
                libraryRow(
                    name: "CodeScanner",
                    description: L10n.About.scanner,
                    urlString: "https://github.com/twostraws/CodeScanner"
                )
                CalmDivider(leadingInset: 16, trailingInset: 16)
                libraryRow(
                    name: "GAuthDecrypt",
                    description: L10n.About.migrationDecoder,
                    urlString: "https://github.com/AginSquash/GAuthDecrypt"
                )
                CalmDivider(leadingInset: 16, trailingInset: 16)
                libraryRow(
                    name: "KeychainAccess",
                    description: L10n.About.keychain,
                    urlString: "https://github.com/kishikawakatsumi/KeychainAccess"
                )
                CalmDivider(leadingInset: 16, trailingInset: 16)
                libraryRow(
                    name: "RealmSwift",
                    description: L10n.About.migration,
                    urlString: "https://github.com/realm/realm-swift"
                )
            }

            CalmCard(contentPadding: EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.About.notes)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(CalmColor.secondary)
                    Text(L10n.About.attribution)
                        .font(.footnote)
                        .foregroundStyle(CalmColor.ink)
                    if let url = URL(string: "http://krzyzanowskim.com/") {
                        Link("krzyzanowskim.com", destination: url)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(CalmColor.secondary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func externalLinkRow(icon: String, title: String, subtitle: String, urlString: String) -> some View {
        if let url = URL(string: urlString) {
            Link(destination: url) {
                HStack(spacing: 12) {
                    Image(systemName: icon)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(CalmColor.ink)
                        .frame(width: 32, height: 32)
                        .background(CalmColor.surfaceSubtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.body)
                            .foregroundStyle(CalmColor.ink)
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(CalmColor.secondary)
                    }

                    Spacer()

                    Image(systemName: "arrow.up.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(CalmColor.secondary)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .contentShape(Rectangle())
            }
        }
    }

    @ViewBuilder
    private func libraryRow(name: String, description: String, urlString: String) -> some View {
        if let url = URL(string: urlString) {
            Link(destination: url) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name)
                            .font(CalmTypography.issuer)
                            .foregroundStyle(CalmColor.ink)
                        Text(description)
                            .font(.caption)
                            .foregroundStyle(CalmColor.secondary)
                    }
                    Spacer()
                    Image(systemName: "arrow.up.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(CalmColor.secondary)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
        }
    }
}

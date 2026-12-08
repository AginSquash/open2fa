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
        .navigationTitle("About Open2FA")
        .navigationBarTitleDisplayMode(.inline)
        .tint(CalmColor.ink)
    }

    private var heroHeader: some View {
        VStack(spacing: 12) {
            VaultMarkView(size: 68)

            VStack(spacing: 4) {
                Text("Open2FA")
                    .font(CalmTypography.pageTitle)
                    .foregroundStyle(CalmColor.ink)

                Text(String(format: String(localized: "Version %@"), versionString))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(CalmColor.secondary)

                Text("by Vlad Vrublevsky")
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
                    Text("Privacy by default")
                        .font(CalmTypography.issuer)
                        .foregroundStyle(CalmColor.ink)
                    Text("In short: we do not collect or share any information.")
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
                title: "GitHub",
                subtitle: "AginSquash/open2fa",
                urlString: "https://github.com/AginSquash/open2fa"
            )
            CalmDivider(leadingInset: 60, trailingInset: 16)
            externalLinkRow(
                icon: "lock.doc",
                title: "Privacy Policy",
                subtitle: "aginsquash.github.io/open2fa",
                urlString: "https://aginsquash.github.io/open2fa/about/privacy-policy"
            )
            CalmDivider(leadingInset: 60, trailingInset: 16)
            externalLinkRow(
                icon: "envelope",
                title: "Contact",
                subtitle: "vladislav.vrublevsky@gmail.com",
                urlString: "mailto:vladislav.vrublevsky@gmail.com"
            )
        }
    }

    private var licenseCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            CalmSectionHeader("License")
            CalmCard(contentPadding: EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16)) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Copyright (C) 2024 Vladislav Vrublevsky vladislav.vrublevsky@gmail.com")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(CalmColor.ink)
                    Text("This software is provided 'as-is', without any express or implied warranty.")
                        .font(.footnote)
                        .foregroundStyle(CalmColor.secondary)
                    Text("In no event will the authors be held liable for any damages arising from the use of this software.")
                        .font(.footnote)
                        .foregroundStyle(CalmColor.secondary)
                }
            }
        }
    }

    private var librariesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            CalmSectionHeader("Acknowledgements")
            CalmCard(contentPadding: EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0)) {
                libraryRow(
                    name: "CryptoSwift",
                    description: "Legacy vault & backup decryption helpers",
                    urlString: "https://github.com/krzyzanowskim/CryptoSwift"
                )
                CalmDivider(leadingInset: 16, trailingInset: 16)
                libraryRow(
                    name: "CodeScanner",
                    description: "SwiftUI camera QR code scanner",
                    urlString: "https://github.com/twostraws/CodeScanner"
                )
                CalmDivider(leadingInset: 16, trailingInset: 16)
                libraryRow(
                    name: "GAuthDecrypt",
                    description: "Google Authenticator migration decoder",
                    urlString: "https://github.com/AginSquash/GAuthDecrypt"
                )
                CalmDivider(leadingInset: 16, trailingInset: 16)
                libraryRow(
                    name: "KeychainAccess",
                    description: "iOS Keychain wrapper",
                    urlString: "https://github.com/kishikawakatsumi/KeychainAccess"
                )
                CalmDivider(leadingInset: 16, trailingInset: 16)
                libraryRow(
                    name: "RealmSwift",
                    description: "One-time legacy vault migration",
                    urlString: "https://github.com/realm/realm-swift"
                )
            }

            CalmCard(contentPadding: EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Notes")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(CalmColor.secondary)
                    Text("This product includes software developed by the \"Marcin Krzyzanowski\"")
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
    private func externalLinkRow(icon: String, title: LocalizedStringKey, subtitle: String, urlString: String) -> some View {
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
    private func libraryRow(name: String, description: LocalizedStringKey, urlString: String) -> some View {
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

import UIKit
import XCTest
@testable import open2fa

final class ServiceIconRegistryTests: XCTestCase {
    func testKnownServicesMatchCaseInsensitivelyAndWithWhitespace() {
        XCTAssertEqual(
            ServiceIconRegistry.resolve(issuer: "  GitHub  "),
            .symbol("chevron.left.forwardslash.chevron.right")
        )
        XCTAssertEqual(
            ServiceIconRegistry.resolve(issuer: "GOOGLE Workspace"),
            .symbol("g.circle")
        )
        XCTAssertEqual(
            ServiceIconRegistry.resolve(issuer: "Proton Mail"),
            .symbol("envelope")
        )
        XCTAssertEqual(
            ServiceIconRegistry.resolve(issuer: "Steam"),
            .symbol("gamecontroller")
        )
    }

    func testCustomIconOverridesIssuerInference() {
        XCTAssertEqual(
            ServiceIconRegistry.resolve(customIcon: "finance", issuer: "GitHub"),
            .symbol("creditcard")
        )
        XCTAssertEqual(
            ServiceIconRegistry.resolve(customIcon: "star.fill", issuer: "GitHub"),
            .symbol("star.fill")
        )
        XCTAssertEqual(
            ServiceIconRegistry.resolve(customIcon: "   ", issuer: "GitHub"),
            .symbol("chevron.left.forwardslash.chevron.right")
        )
    }

    func testUnavailableSymbolFallsBackToTheAutomaticBadge() {
        let icon = "unavailable.symbol.open2fa"
        XCTAssertEqual(ServiceIconRegistry.resolve(customIcon: icon, issuer: "Orbit"), .monogram("OR"))
        XCTAssertEqual(ServiceIconRegistry.resolve(customIcon: icon, issuer: "GitHub"),
                       ServiceIconRegistry.resolve(issuer: "GitHub"))
        XCTAssertEqual(ServiceIconRegistry.resolve(customIcon: icon, issuer: "", name: "anna"), .monogram("AN"))
        XCTAssertEqual(ServiceIconRegistry.resolve(customIcon: icon, issuer: ""), .symbol("lock.shield"))
    }

    func testEveryCatalogIconIsAvailableOnThisSystem() {
        for entry in ServiceIconRegistry.catalog {
            XCTAssertNotNil(UIImage(systemName: entry.symbolName), entry.id)
        }
    }

    func testMonogramFallbackForUnknownServicesAndNonASCII() {
        XCTAssertEqual(ServiceIconRegistry.resolve(issuer: "Acme"), .monogram("AC"))
        XCTAssertEqual(ServiceIconRegistry.resolve(issuer: "Fast Deploy"), .monogram("FD"))
        XCTAssertEqual(ServiceIconRegistry.resolve(issuer: "", name: "alice@example.com"), .monogram("AE"))
        XCTAssertEqual(ServiceIconRegistry.resolve(issuer: "Яндекс"), .monogram("ЯН"))
        XCTAssertEqual(ServiceIconRegistry.resolve(issuer: "Мой Сервис"), .monogram("МС"))
        XCTAssertEqual(ServiceIconRegistry.resolve(issuer: "", name: ""), .symbol("lock.shield"))
        XCTAssertEqual(ServiceIconRegistry.resolve(issuer: "   ", name: "   "), .symbol("lock.shield"))
    }
}

import XCTest
@testable import DeliveryHubCore

final class CarrierTests: XCTestCase {
    private let catalog = Catalog()

    // MARK: - Catalogue

    func testBuiltInCarriersCoverPortugalTheWorldAndCrossBorder() {
        for id in ["ctt", "ctt-expresso", "dpd-pt", "gls-pt", "correos-express", "mrw", "nacex", "inpost", "paack", "vasp",
                   "dhl-express", "dhl-ecommerce", "ups", "fedex", "tnt", "seur", "amazon",
                   "cainiao", "yunexpress", "4px", "yanwen", "jt", "cne", "sf", "ecoscooting"] {
            XCTAssertNotNil(catalog.carrier(id), id)
        }
        XCTAssertEqual(catalog.carrier(named: "dhl parcel portugal")?.id, "ctt-expresso")
        XCTAssertEqual(catalog.carrier(named: " VASP ")?.id, "vasp")
        XCTAssertNil(catalog.carrier(named: "Pony Express"))
    }

    func testCatalogueEntriesAreWellFormed() {
        XCTAssertEqual(Set(BuiltInCarriers.all.map(\.id)).count, BuiltInCarriers.all.count, "carrier ids are unique")
        XCTAssertEqual(Set(BuiltInOrigins.all.map(\.id)).count, BuiltInOrigins.all.count, "shop ids are unique")
        for carrier in BuiltInCarriers.all {
            XCTAssertNotNil(RGB(hex: carrier.colorHex), "\(carrier.id) color")
            XCTAssertFalse(carrier.isCustom)
            if let link = carrier.trackingURL {
                XCTAssertTrue(link.hasPrefix("https://"), carrier.id)
                XCTAssertTrue(link.contains("{code}") || link.contains("{number}"), "\(carrier.id) link takes the number")
            }
        }
        for origin in BuiltInOrigins.all {
            XCTAssertNotNil(RGB(hex: origin.colorHex), "\(origin.id) color")
        }
        XCTAssertNotNil(catalog.origin(named: "amazon"))
        XCTAssertEqual(catalog.origin("temu")?.name, "Temu")
    }

    func testCustomCarriersAndShopsJoinTheCatalogue() {
        let carrier = Carrier.custom(name: "Local Courier", trackingURL: "https://example.com/t/{code}")
        let origin = Origin.custom(name: "Corner Shop")
        let catalog = Catalog(customCarriers: [carrier], customOrigins: [origin])
        XCTAssertEqual(catalog.carrier(carrier.id)?.name, "Local Courier")
        XCTAssertEqual(catalog.origin(origin.id)?.name, "Corner Shop")
        XCTAssertTrue(carrier.isCustom)
        XCTAssertTrue(origin.isCustom)
        XCTAssertEqual(catalog.carriers.count, BuiltInCarriers.all.count + 1)
    }

    func testALinkOverrideReplacesABuiltInCarriersLink() {
        let catalog = Catalog(linkOverrides: ["mrw": "https://example.com/mrw?n={code}", "ups": "  "])
        XCTAssertEqual(catalog.carrier("mrw")?.trackingURL, "https://example.com/mrw?n={code}")
        XCTAssertEqual(catalog.carrier("ups")?.trackingURL, BuiltInCarriers.all.first { $0.id == "ups" }?.trackingURL)
    }

    func testACustomColorIsTheSameEveryTime() {
        XCTAssertEqual(Palette.hex(for: "Corner Shop"), Palette.hex(for: "  corner shop "))
        XCTAssertTrue(Palette.colors.contains(Palette.hex(for: "Corner Shop")))
        XCTAssertGreaterThan(Set(["a", "b", "c", "d", "e", "f", "g", "h"].map(Palette.hex)).count, 2)
    }

    // MARK: - Colors

    func testHexColors() {
        XCTAssertEqual(RGB(hex: "#FF0000"), RGB(red: 1, green: 0, blue: 0))
        XCTAssertEqual(RGB(hex: "0f0"), RGB(red: 0, green: 1, blue: 0))
        XCTAssertEqual(RGB(hex: "#DF0024")?.hex, "#DF0024")
        XCTAssertNil(RGB(hex: "#GGGGGG"))
        XCTAssertNil(RGB(hex: "#12345"))
    }

    func testTagTextIsMadeLegibleOnLightAndDarkWindows() throws {
        let yellow = try XCTUnwrap(RGB(hex: "#FFCC05"))
        let brown = try XCTUnwrap(RGB(hex: "#351C15"))
        XCTAssertLessThanOrEqual(yellow.legible(onDark: false).luminance, 0.2, "yellow is darkened on white")
        XCTAssertGreaterThanOrEqual(brown.legible(onDark: true).luminance, 0.3, "brown is lightened on black")
        XCTAssertEqual(brown.legible(onDark: false), brown, "already dark enough")
        XCTAssertEqual(yellow.legible(onDark: true), yellow, "already light enough")
    }

    // MARK: - Detection

    func testNormalizing() {
        XCTAssertEqual(CarrierDetector.normalize(" da 1234 56785 pt\n"), "DA123456785PT")
    }

    func testPostalNumbersGoToCTT() {
        XCTAssertTrue(CarrierDetector.hasValidS10CheckDigit("RR123456785PT"))
        XCTAssertFalse(CarrierDetector.hasValidS10CheckDigit("RR123456789PT"))
        XCTAssertEqual(CarrierDetector.best(for: "RR123456785PT"), "ctt")
        XCTAssertEqual(CarrierDetector.best(for: "da123456785pt"), "ctt-expresso")
        XCTAssertEqual(CarrierDetector.best(for: "EA123456785PT"), "ctt-expresso")
        XCTAssertEqual(CarrierDetector.best(for: "LX123456785CN"), "ctt", "mail from abroad is delivered by CTT")
        XCTAssertEqual(CarrierDetector.best(for: "UA123456785YP"), "yanwen")
        // A wrong check digit is still offered, but not chosen.
        XCTAssertNil(CarrierDetector.best(for: "RR123456789PT"))
        XCTAssertEqual(CarrierDetector.candidates(for: "RR123456789PT"), [.init(carrierID: "ctt", confidence: .weak)])
    }

    func testNumbersWithAShapeOfTheirOwn() {
        let expected = [
            "1Z999AA10123456784": "ups", "TBA123456789012": "amazon", "JJD000390007827451234": "dhl-ecommerce",
            "GM6051234567890123": "dhl-ecommerce", "LP00123456789012": "cainiao", "YT2212345678901234": "yunexpress",
            "4PX3001234567890CN": "4px", "JT0001234567890": "jt", "SF1234567890123": "sf", "2801/12345678": "nacex",
        ]
        for (number, carrier) in expected {
            XCTAssertEqual(CarrierDetector.best(for: number), carrier, number)
        }
    }

    func testSharedShapesAreSuggestedNotChosen() {
        XCTAssertNil(CarrierDetector.best(for: "123456789012"))
        XCTAssertEqual(CarrierDetector.candidates(for: "123456789012").map(\.carrierID), ["mrw", "gls-pt", "fedex"])
        XCTAssertEqual(CarrierDetector.candidates(for: "12345678901234").map(\.carrierID), ["dpd-pt"])
        XCTAssertEqual(CarrierDetector.candidates(for: "1234567890123456").map(\.carrierID), ["correos-express"])
        XCTAssertEqual(CarrierDetector.candidates(for: "12345678").map(\.carrierID), ["inpost"])
        XCTAssertTrue(CarrierDetector.candidates(for: "1234567890").contains(.init(carrierID: "dhl-express", confidence: .weak)))
        XCTAssertNil(CarrierDetector.best(for: "12345678901234"), "one weak match still isn't sure")
    }

    func testNothingForTextThatIsNotANumber() {
        XCTAssertEqual(CarrierDetector.candidates(for: ""), [])
        XCTAssertEqual(CarrierDetector.candidates(for: "hello"), [])
        XCTAssertEqual(CarrierDetector.candidates(for: "1Z999"), [])
        XCTAssertEqual(CarrierDetector.candidates(for: "TBX123456789012"), [])
    }

    func testEveryCandidateIsAKnownCarrier() {
        let samples = ["RR123456785PT", "123456789", "1234567890", "12345678901", "123456789012", "12345678901234",
                       "123456789012345", "1234567890123456", "12345678901234567890", "1234567890123456789012",
                       "123456789012345678901234", "3A5V123456789", "12345678"]
        for sample in samples {
            for candidate in CarrierDetector.candidates(for: sample) {
                XCTAssertNotNil(catalog.carrier(candidate.carrierID), "\(candidate.carrierID) for \(sample)")
            }
        }
    }

    func testTrackingLinksAreTakenApart() {
        XCTAssertEqual(CarrierDetector.parse(" da123456785pt "), .init(code: "DA123456785PT", carrierID: nil))
        XCTAssertEqual(CarrierDetector.parse("https://tracking.dpd.pt/pt?reference=12345678901234"),
                       .init(code: "12345678901234", carrierID: "dpd-pt"))
        XCTAssertEqual(CarrierDetector.parse("https://appserver.ctt.pt/CustomerArea/PublicArea_Detail?ObjectCodeInput=RR123456785PT&SearchInput=RR123456785PT"),
                       .init(code: "RR123456785PT", carrierID: "ctt"))
        XCTAssertEqual(CarrierDetector.parse("https://track.amazon.com/tracking/TBA123456789012"),
                       .init(code: "TBA123456789012", carrierID: "amazon"))
        XCTAssertEqual(CarrierDetector.parse("https://t.17track.net/en#nums=LP00123456789012"),
                       .init(code: "LP00123456789012", carrierID: nil))
        XCTAssertEqual(CarrierDetector.parse("https://www.ups.com/track?loc=pt_PT"), .init(code: "", carrierID: "ups"))
        XCTAssertEqual(CarrierDetector.parse("https://example.com/order/123"), .init(code: "", carrierID: nil))
    }

    func testWhatLooksLikeATrackingNumber() {
        XCTAssertTrue(CarrierDetector.looksLikeTrackingNumber("DA123456785PT"))
        XCTAssertTrue(CarrierDetector.looksLikeTrackingNumber("2801/12345678"))
        XCTAssertTrue(CarrierDetector.looksLikeTrackingNumber("1234 5678 9012"))
        XCTAssertFalse(CarrierDetector.looksLikeTrackingNumber("hello world"))
        XCTAssertFalse(CarrierDetector.looksLikeTrackingNumber("1234"))
        XCTAssertFalse(CarrierDetector.looksLikeTrackingNumber("https://example.com/12345678"))
        XCTAssertFalse(CarrierDetector.looksLikeTrackingNumber("name@example.com 12345"))
        XCTAssertFalse(CarrierDetector.looksLikeTrackingNumber(String(repeating: "1", count: 40)))
    }

    // MARK: - Links

    func testEveryBuiltInLinkBuilds() {
        for carrier in BuiltInCarriers.all {
            let result = TrackingURLBuilder.link(carrier: carrier, code: "AB12 3456", postcode: "1000-205")
            guard case .url(let url) = result else { return XCTFail("\(carrier.id): \(result)") }
            XCTAssertEqual(url.scheme, "https", carrier.id)
            XCTAssertFalse(url.absoluteString.contains("{"), "\(carrier.id) left a placeholder: \(url)")
            XCTAssertTrue(url.absoluteString.contains("AB123456"), "\(carrier.id) has the number, without spaces")
        }
    }

    func testLinksForKnownCarriers() {
        XCTAssertEqual(TrackingURLBuilder.link(carrier: catalog.carrier("dpd-pt"), code: "12345678901234", postcode: nil),
                       .url(URL(string: "https://tracking.dpd.pt/pt?reference=12345678901234")!))
        XCTAssertEqual(TrackingURLBuilder.link(carrier: catalog.carrier("ctt"), code: "rr123456785pt", postcode: nil),
                       .url(URL(string: "https://appserver.ctt.pt/CustomerArea/PublicArea_Detail?ObjectCodeInput=RR123456785PT&SearchInput=RR123456785PT&IsFromPublicArea=true")!))
    }

    func testPaackNeedsThePostcode() {
        let paack = catalog.carrier("paack")
        XCTAssertEqual(TrackingURLBuilder.link(carrier: paack, code: "ABC12345", postcode: nil), .needsPostcode)
        XCTAssertEqual(TrackingURLBuilder.link(carrier: paack, code: "ABC12345", postcode: " "), .needsPostcode)
        XCTAssertEqual(TrackingURLBuilder.link(carrier: paack, code: "ABC12345", postcode: "1000-205"),
                       .url(URL(string: "https://paack.co/shipments/tracking/order?tracking_number=ABC12345&postal_code=1000-205")!))
    }

    func testNacexNumbersAreSplitInTwo() throws {
        guard case .url(let url) = TrackingURLBuilder.link(carrier: catalog.carrier("nacex"), code: "2801/12345678", postcode: nil) else {
            return XCTFail("no link")
        }
        let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(items.first { $0.name == "agencia_origen" }?.value, "2801")
        XCTAssertEqual(items.first { $0.name == "numero_albaran" }?.value, "12345678")
    }

    func testUnknownCarriersOpenTheUniversalTracker() {
        let expected = TrackingURLBuilder.Result.url(URL(string: "https://t.17track.net/en#nums=LP00123456789012")!)
        XCTAssertEqual(TrackingURLBuilder.link(carrier: nil, code: "LP00123456789012", postcode: nil), expected)
        XCTAssertEqual(TrackingURLBuilder.link(carrier: catalog.carrier("jt"), code: "LP00123456789012", postcode: nil), expected)
        let broken = Carrier(id: "custom:x", name: "Broken", colorHex: "#000000", trackingURL: "not a link {code}", group: .custom)
        XCTAssertEqual(TrackingURLBuilder.link(carrier: broken, code: "LP00123456789012", postcode: nil), expected)
    }

    func testNoLinkWithoutANumber() {
        XCTAssertEqual(TrackingURLBuilder.link(carrier: catalog.carrier("ups"), code: nil, postcode: nil), .noCode)
        XCTAssertEqual(TrackingURLBuilder.link(carrier: catalog.carrier("ups"), code: "  ", postcode: nil), .noCode)
    }

    func testOddCharactersAreEscaped() {
        let custom = Carrier(id: "custom:y", name: "Custom", colorHex: "#000000", trackingURL: "https://example.com/t?n={code}", group: .custom)
        XCTAssertEqual(TrackingURLBuilder.link(carrier: custom, code: "A&B=1#2", postcode: nil),
                       .url(URL(string: "https://example.com/t?n=A%26B%3D1%232")!))
    }

    func testWhichLinksAUserMayType() {
        XCTAssertTrue(TrackingURLBuilder.isValidTemplate("https://example.com/track/{code}"))
        XCTAssertTrue(TrackingURLBuilder.isValidTemplate("http://example.com/?n={code}&p={postcode}"))
        XCTAssertFalse(TrackingURLBuilder.isValidTemplate("https://example.com/track"))
        XCTAssertFalse(TrackingURLBuilder.isValidTemplate("example.com/{code}"))
        XCTAssertFalse(TrackingURLBuilder.isValidTemplate("javascript:alert({code})"))
        XCTAssertFalse(TrackingURLBuilder.isValidTemplate("file:///etc/{code}"))
    }
}

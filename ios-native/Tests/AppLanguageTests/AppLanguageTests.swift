import XCTest
@testable import AppLanguage

final class AppLanguageTests: XCTestCase {
    private let fr = AppLanguage.french.translator!
    private let es = AppLanguage.spanish.translator!

    func testEveryLanguageLoads() {
        XCTAssertNil(AppLanguage.english.translator)
        for language in AppLanguage.allCases where language != .english {
            XCTAssertNotEqual(language.translator?.translate("Sign Out"), "Sign Out", language.rawValue)
        }
    }

    func testPhrasesKeepTheirPunctuationAndCapitals() {
        XCTAssertEqual(fr.translate("Sign Out"), "Se déconnecter")
        XCTAssertEqual(fr.translate("SIGN OUT"), "SE DÉCONNECTER")
        XCTAssertEqual(fr.translate("Loading…"), "Chargement…")
        XCTAssertEqual(fr.translate(" Councils "), " Conseils ")
    }

    func testValuesInsideAPhraseAreKept() {
        XCTAssertEqual(fr.translate("12 members"), "12 membres")
        XCTAssertEqual(fr.translate("Delete Sunday Revival?"), "Supprimer Sunday Revival ?")
        XCTAssertEqual(fr.translate("Council · 5 members"), "Conseil · 5 membres")
        XCTAssertEqual(fr.translate("Good morning, Ama"), "Bonjour, Ama")
        XCTAssertEqual(es.translate("Move 3 members?"), "¿Mover 3 miembros?")
    }

    func testNamesAreLeftAlone() {
        for name in ["Ama Owusu", "Airport Council", "NO", "Grace Church", "ama@example.com", "GHS 1,200.00", "12:30", ""] {
            XCTAssertEqual(fr.translate(name), name)
        }
    }

    func testWholeNumbersAreGrouped() {
        let separator = Locale.current.groupingSeparator ?? ","
        let count = 1_234_567
        XCTAssertEqual(ShownText("\(count) members").text, "1\(separator)234\(separator)567 members")
        XCTAssertEqual(ShownText("\(-12)%").text, "-12%")
    }

    func testGreetingsMatchTheWebsites() {
        let now = Date(timeIntervalSince1970: 1_766_658_600) // 25 Dec 2025, 10:30 in Accra
        XCTAssertEqual(Greetings.synago(firstName: "Ama", fullName: "Ama Owusu-Ansah", language: .french, now: now).text, "Bienvenue, Ama. Commence petit, termine fidèle.")
        XCTAssertEqual(Greetings.synago(firstName: "Kwabená", fullName: "Kwabená Ñkrumah Boateng", language: .french, now: now).text, "Tout don parfait descend d'en haut — y compris aujourd'hui.")
        XCTAssertEqual(Greetings.hash("Kwabená Ñkrumah Boateng"), 2_061_622_400)
        var midday = Calendar(identifier: .gregorian)
        midday.timeZone = TimeZone(secondsFromGMT: 3 * 3600)!
        let pair = Greetings.hineni(name: "Ama", isAdmin: true, language: .english, now: now, calendar: midday)
        XCTAssertEqual(pair.title, "Pressing on, Ama.")
        XCTAssertEqual(pair.detail, "Every leader counted matters.")
    }
}

import Foundation
import Testing
@testable import OpenASO

struct KeywordFileTests {
    @Test(arguments: [
        "Keyword,Country\nfocus timer,us\nnotes,de\n",
        "Keyword;Country\r\nfocus timer;us\r\nnotes;de\r\n",
        "Keyword\tCountry\nfocus timer\tus\nnotes\tde",
        "\u{FEFF}Keyword,Country\nfocus timer,us\nnotes,de\n",
        "\u{FEFF}\"Keyword\";\"Country\"\n\"focus timer\";\"us\"\n\"notes\";\"de\"\n",
        "sep=;\r\nKeyword;Country\r\nfocus timer;us\r\nnotes;de\r\n",
        "Keyword Report\n\nCountry;Rank;Keyword\nus;3;focus timer\nde;;notes\n"
    ])
    func theSeparatorAndTheNamesOfTheColumnsAreFound(text: String) throws {
        #expect(try KeywordFile(text: text) == .keywords([
            TrackedKeywordCSVRow(keyword: "focus timer", storeDomain: "us"),
            TrackedKeywordCSVRow(keyword: "notes", storeDomain: "de")
        ], skipped: []))
    }

    @Test(arguments: [String.Encoding.utf8, .utf16, .utf16LittleEndian, .utf16BigEndian, .windowsCP1252])
    func lettersAreRightInEveryEncoding(encoding: String.Encoding) throws {
        let text = "Keyword;Country\r\ngrößere Änderung;Germany\r\nprise de notes réunion;France\r\n"
        let data = try #require(text.data(using: encoding))

        let file = try KeywordFile(data)

        #expect(file.rows(in: []).map(\.keyword) == ["größere Änderung", "prise de notes réunion"])
        #expect(file.rows(in: []).map(\.storeDomain) == ["de", "fr"])
    }

    @Test(arguments: ["bebé", "forêt", "être", "menú", "ölwechsel", "på", "für uni", "resumé – “cv”"])
    func lettersAreRightInAShortFile(keyword: String) throws {
        for text in [keyword, "Keyword;Country\r\nnotes;Germany\r\n\(keyword);France\r\n"] {
            let data = try #require(text.data(using: .windowsCP1252))
            #expect(TextFile.text(from: data, language: "en") == text)
        }
    }

    @Test(arguments: [
        ("ćwiczenia\r\nzdjęcia\r\n", String.Encoding.windowsCP1250, "pl"),
        ("zdjęcia\r\nnotatki głosowe\r\nżółw\r\n", .windowsCP1250, "en"),
        ("заметки\r\nдиктофон\r\n", .windowsCP1251, "en"),
        ("議事録\r\n録音\r\n", .shiftJIS, "en")
    ])
    func lettersOfOtherAlphabetsAreRight(text: String, encoding: String.Encoding, language: String) throws {
        let data = try #require(text.data(using: encoding))
        #expect(TextFile.text(from: data, language: language) == text)
    }

    @Test(arguments: [String.Encoding.utf16LittleEndian, .utf16BigEndian])
    func plainLettersInUTF16AreReadWithoutAMark(encoding: String.Encoding) throws {
        let data = try #require("Keyword,Country\nfocus,us\n".data(using: encoding))
        #expect(try KeywordFile(data).rows(in: []).map(\.keyword) == ["focus"])
    }

    @Test
    func quotedCellsCanHaveSeparatorsLineBreaksAndQuotes() throws {
        let file = try KeywordFile(text: """
        Keyword;Country;Note
        "focus; ""deep"" work";us;"line one
        line two"
        notes;Germny;
        """)

        #expect(file.rows(in: []) == [TrackedKeywordCSVRow(
            keyword: "focus; \"deep\" work", storeDomain: "us", note: "line one\nline two"
        )])
        // The line break belongs to row 2.
        #expect(file.skippedRows.map(\.text) == ["Row 3: unknown country “Germny”"])
    }

    @Test
    func aRowThatCannotBeImportedHasItsNumberAndAReason() throws {
        let file = try KeywordFile(text: """
        Keyword,Country,App Id
        focus,Germny,

        ,us,
        timer,,
        notes,us,abc
        planner,United Kingdom,https://apps.apple.com/us/app/granola/id6739429409
        """)

        #expect(file.rows(in: []) == [
            TrackedKeywordCSVRow(appID: "6739429409", keyword: "planner", storeDomain: "gb")
        ])
        #expect(file.skippedRows.map(\.text) == [
            "Row 2: unknown country “Germny”",
            "Row 4: no keyword",
            "Row 5: no country",
            "Row 6: “abc” isn't an App Store ID"
        ])
    }

    @Test(arguments: [
        "focus timer\nmeeting notes\n\nbudget\n",
        "focus timer, meeting notes, budget",
        "focus timer; meeting notes; budget\n",
        "Keywords\nfocus timer\nmeeting notes, budget\n",
        "Keyword;Country\nfocus timer;\nmeeting notes;\nbudget;\n"
    ])
    func keywordsWithoutCountriesAreACaseOfTheirOwn(text: String) throws {
        let keywords = ["focus timer", "meeting notes", "budget"]
        let file = try KeywordFile(text: text)

        #expect(file == .keywordsWithoutCountry(keywords.map { TrackedKeywordCSVRow(keyword: $0) }, skipped: []))
        #expect(file.rows(in: ["us", "de"]).map(\.storeDomain) == ["us", "us", "us", "de", "de", "de"])
        #expect(file.rows(in: ["us", "de"]).map(\.keyword) == keywords + keywords)
        #expect(file.rows(in: []).isEmpty)
    }

    @Test
    func devicesHaveTheNamesOfOtherProgramsToo() throws {
        let file = try KeywordFile(text: """
        Keyword,Country,Device
        focus,us,iOS
        focus,us,iPadOS
        focus,us,macOS
        focus,us,
        focus,us,Android
        """)

        #expect(file.rows(in: []).map(\.platform) == ["iphone", "ipad", "mac", ""])
        #expect(file.skippedRows.map(\.text) == ["Row 6: unknown device “Android”"])
    }

    @Test
    func keywordsWithoutCountriesKeepTheirOtherColumns() throws {
        let file = try KeywordFile(text: "Keyword,Device,Notes\nfocus,iPad,main\n,Mac,\n")

        #expect(file == .keywordsWithoutCountry(
            [TrackedKeywordCSVRow(platform: "ipad", keyword: "focus", note: "main")],
            skipped: [.init(number: 3, reason: .noKeyword)]
        ))
    }

    @Test
    func theErrorNamesTheColumnsOfTheFileAndTheOneThatIsNeeded() {
        #expect(message(for: "Name;Rang\nfocus;3\n") ==
            "This file has the columns Name and Rang. OpenASO needs a column Keyword.")
        #expect(message(for: (1 ... 12).map { "C\($0)" }.joined(separator: ",") + "\nfocus,3\n") ==
            "This file has the columns C1, C2, C3, C4, C5, C6, C7, C8, and 4 more. "
                + "OpenASO needs a column Keyword.")
    }

    @Test(arguments: ["", "\n \n", "Keyword,Country\n", "Keyword,Country\n,us\n"])
    func aFileWithoutKeywordsSaysSo(text: String) {
        #expect(message(for: text) == "This file has no keywords.")
    }

    private func message(for text: String) -> String? {
        do {
            _ = try KeywordFile(text: text)
            return nil
        } catch {
            return ErrorText(error).message
        }
    }
}

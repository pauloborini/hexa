// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Copyright (C) 2026 Paulo Borini

import XCTest

@testable import Hexa

final class ReleaseDistributionTests: XCTestCase {
    func testDownloadURLTargetsLatestGitHubRelease() {
        XCTAssertEqual(AppInfo.downloadURL.absoluteString,
                       "https://github.com/pauloborini/hexa/releases/latest")
    }

    func testSidebarCanSelectReleaseNotes() {
        let state = FeatureWorkspaceState()

        state.selectSystem(.releaseNotes)

        XCTAssertEqual(state.systemDestination, .releaseNotes)
        XCTAssertEqual(state.destination, .releaseNotes)
    }

    func testReleaseNotesUseOnlyTheSelectedLanguage() {
        let changelog = fixtureChangelog()
        let portuguese = ReleaseNotes.notes(for: "0.1.0", changelog: changelog, language: .ptBR)
        let english = ReleaseNotes.notes(for: "0.1.0", changelog: changelog, language: .enUS)
        let portugueseText = portuguese.sections.flatMap { $0.bulletItems + $0.paragraphItems }.joined(separator: " ")
        let englishText = english.sections.flatMap { $0.bulletItems + $0.paragraphItems }.joined(separator: " ")

        XCTAssertTrue(portugueseText.contains("Sample note for pt-BR"))
        XCTAssertFalse(portugueseText.contains("Sample note for en-US"))
        XCTAssertTrue(englishText.contains("Sample note for en-US"))
        XCTAssertFalse(englishText.contains("Sample note for pt-BR"))
    }

    func testReleaseNotesExistInAllSupportedLanguages() {
        let changelog = fixtureChangelog()

        for language in AppLanguage.allCases {
            let notes = ReleaseNotes.notes(for: "0.1.0", changelog: changelog, language: language)
            XCTAssertFalse(notes.sections.isEmpty, "Missing release notes for \(language.rawValue)")
        }
    }

    func testMissingReleaseNotesRemainEmpty() {
        let notes = ReleaseNotes.notes(for: "9.9.9", changelog: fixtureChangelog(), language: .ptBR)

        XCTAssertTrue(notes.sections.isEmpty)

        let headerOnly = ReleaseNotes.notes(for: "0.1.0", changelog: "# Changelog\n", language: .ptBR)
        XCTAssertTrue(headerOnly.sections.isEmpty)
        XCTAssertTrue(ReleaseNotes.allVersions(changelog: "# Changelog\n").isEmpty)
    }

    func testNewReleaseLabelsExistInAllSupportedLanguages() {
        for language in AppLanguage.allCases {
            let strings = Strings.localized(language)
            XCTAssertFalse(strings.downloadLatestRelease.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                           "Missing download label for \(language.rawValue)")
            XCTAssertFalse(strings.releaseNotesUnavailable.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                           "Missing unavailable message for \(language.rawValue)")
        }
    }

    private func fixtureChangelog() -> String {
        let blocks = AppLanguage.allCases.map { language in
            "<!-- locale: \(language.rawValue) -->\n### Notes\n- Sample note for \(language.rawValue)"
        }
        return "# Changelog\n\n## [0.1.0] - 2026-01-01\n\n" + blocks.joined(separator: "\n\n") + "\n"
    }
}

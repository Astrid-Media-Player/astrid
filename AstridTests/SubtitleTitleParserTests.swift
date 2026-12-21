//
//  SubtitleTitleParserTests.swift
//  AstridTests
//
//  Title and language detection for the "Browse Subtitles…" dialog.
//

import Foundation
import Testing

@testable import Astrid

// MARK: - Title detection

struct SubtitleTitleParserTests {
    @Test
    func movieFilenameIsReducedToTheBareTitleAndYear() {
        let parsed = SubtitleTitleParser.parse(path: "/Movies/Interstellar (2014)/Interstellar.2014.1080p.BluRay.mkv")
        #expect(parsed.title == "Interstellar")
        #expect(parsed.year == 2014)
        #expect(parsed.season == nil)
        #expect(parsed.episode == nil)
    }

    @Test
    func movieTitleWithSpacesAndTechnicalTail() {
        let parsed = SubtitleTitleParser.parse(path: "/Movies/The Dark Knight (2008)/The Dark Knight 2008 1080p WEB-DL x264 DDP5.1.mkv")
        #expect(parsed.title == "The Dark Knight")
        #expect(parsed.year == 2008)
    }

    @Test
    func titleWithHyphenIsKept() {
        let parsed = SubtitleTitleParser.parse(path: "/Movies/Spider-Man.No.Way.Home.2021.2160p.UHD.BluRay.x265.HDR.mkv")
        #expect(parsed.title == "Spider-Man No Way Home")
        #expect(parsed.year == 2021)
    }

    @Test
    func episodeFilenameYieldsSeriesSeasonAndEpisode() {
        let parsed = SubtitleTitleParser.parse(path: "/TV/Breaking Bad/Season 02/Breaking Bad.S02E05.720p.mkv")
        #expect(parsed.title == "Breaking Bad")
        #expect(parsed.season == 2)
        #expect(parsed.episode == 5)
        #expect(parsed.year == nil)
    }

    @Test
    func episodeWithYearInNameAndVerticalPunctuation() {
        let parsed = SubtitleTitleParser.parse(path: "/TV/The Office (US)/The.Office.US.S03E12.1080p.WEB-DL.mkv")
        // "US" is part of the show's title here (no technical marker matches).
        #expect(parsed.title == "The Office US")
        #expect(parsed.season == 3)
        #expect(parsed.episode == 12)
    }

    @Test
    func alternateEpisodeMarkers() {
        let vertical = SubtitleTitleParser.parse(path: "/TV/Show/Show 2x05.mkv")
        #expect(vertical.title == "Show")
        #expect(vertical.season == 2)
        #expect(vertical.episode == 5)
        let words = SubtitleTitleParser.parse(path: "/TV/Show/Show Season 1 Episode 3.mkv")
        #expect(words.title == "Show")
        #expect(words.season == 1)
        #expect(words.episode == 3)
    }

    private static func watch(_ json: String) throws -> WatchState {
        try WatchState(data: Data(json.utf8))
    }

    @Test
    func serverMetadataTakesPrecedenceOverFilename() throws {
        let watch = try Self.watch("""
        {"content_id":"episode:show-s02e05","title":"Episode Five","series_title":"Breaking Bad",
         "series_id":"series-1","season_number":2,"episode_number":5,"versions":[]}
        """)
        let identity = SubtitleMediaIdentity.from(
            watch: watch, mediaFileID: "42",
            fallbackPath: "/TV/Breaking Bad/Season 02/Breaking.Bad.S02E05.720p.mkv")
        #expect(identity.title == "Breaking Bad")
        #expect(identity.seriesTitle == "Breaking Bad")
        #expect(identity.seasonNumber == 2)
        #expect(identity.episodeNumber == 5)
        #expect(identity.mediaFileID == "42")
    }

    @Test
    func movieMetadataUsesTheFilmTitleAndYear() throws {
        let watch = try Self.watch("""
        {"content_id":"movie:interstellar","title":"Interstellar","year":2014,"versions":[]}
        """)
        let identity = SubtitleMediaIdentity.from(watch: watch, mediaFileID: "7")
        #expect(identity.title == "Interstellar")
        #expect(identity.year == 2014)
        #expect(identity.seriesTitle == nil)
    }

    @Test
    func languageNamesAreHumanReadable() {
        #expect(SubtitleLanguageName.displayName(for: "en") == "English")
        #expect(SubtitleLanguageName.displayName(for: "fr") == "French")
        #expect(SubtitleLanguageName.displayName(for: "pt-BR").hasPrefix("Portuguese"))
    }

    @Test
    func englishCoversAmericanAndBritishVariants() {
        // English has one subtitle choice; regional tags fold onto it.
        #expect(SubtitleLanguageName.displayName(for: "en-US") == "English")
        #expect(SubtitleLanguageName.displayName(for: "en-GB") == "English")
        #expect(SubtitleLanguageName.displayName(for: "en-AU") == "English")
        #expect(SubtitleLanguageName.foldedTag("en-US", choices: ["en", "fr"]) == "en")
        #expect(SubtitleLanguageName.foldedTag("en-GB", choices: ["en", "fr"]) == "en")
        // Region-distinct languages keep their region.
        #expect(SubtitleLanguageName.displayName(for: "pt-BR") == "Portuguese (Brazil)")
        #expect(SubtitleLanguageName.foldedTag("pt-BR", choices: ["pt", "pt-BR", "pt-PT"]) == "pt-BR")
    }

    @Test
    func theWatchStateEffectiveSubtitleLanguageIsTheDefault() throws {
        let json = #"{"content_id":"movie:1","title":"Film","versions":[{"file_id":"42"}],"effective_subtitle_language":"en-GB"}"#
        let watch = try WatchState(data: Data(json.utf8))
        #expect(watch.effectiveSubtitleLanguage == "en-GB")
        #expect(SubtitleBrowseModel.LanguageFilter.preferredDefault(
            profilePreference: watch.effectiveSubtitleLanguage) == SubtitleBrowseModel.LanguageFilter(tag: "en"))
        // Empty (preference is None) means no preference → English.
        let emptyJSON = #"{"content_id":"movie:1","title":"Film","versions":[],"effective_subtitle_language":""}"#
        let none = try WatchState(data: Data(emptyJSON.utf8))
        #expect(none.effectiveSubtitleLanguage == nil)
    }
}

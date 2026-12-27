//
//  CollectionQueryModels.swift
//  Astrid
//
//  Smart-collection query definitions, the rule vocabulary and the display filter.
//
//  Shapes follow `contracts/api/v2/openapi.json` and `docs/collections-api.md` /
//  `docs/catalog-api.md` of https://github.com/Silo-Server/silo-server
//  (inspected 2026-12-15). Decoders tolerate unknown future members and
//  missing optional members so a newer server never fails Astrid's decode.
//

import Foundation

// MARK: - Query definition

/// A smart collection's stored `query_definition` document
/// (`catalog.QueryDefinition`): rule groups, match mode, libraries, scope and
/// optional sort/limit. The editor builds and reads it as JSON so rules the
/// builder cannot show still save unchanged.
nonisolated struct SmartQueryDefinition: Equatable, Sendable {
    /// How the groups combine: `all` or `any`.
    var match: String
    var groups: [RuleGroup]
    /// Libraries the rules draw from; empty means every library.
    var libraryIDs: [String]
    /// Media scope: empty (unscoped) or `movie`, `series`, `episode`, …
    var mediaScope: String
    /// Optional stored default sort (`field` / `order`).
    var sort: QuerySort?
    /// Optional item cap.
    var limit: Int?

    nonisolated struct RuleGroup: Equatable, Sendable {
        /// How rules inside the group combine: `all` or `any`.
        var match: String
        var rules: [Rule]
    }

    nonisolated struct Rule: Equatable, Sendable {
        var field: String
        var operation: String
        /// A JSON scalar or array, as the operator requires.
        var value: WebJSON
    }

    nonisolated struct QuerySort: Equatable, Sendable {
        var field: String
        var order: String
    }

    init(
        match: String = "all",
        groups: [RuleGroup] = [],
        libraryIDs: [String] = [],
        mediaScope: String = "",
        sort: QuerySort? = nil,
        limit: Int? = nil
    ) {
        self.match = match
        self.groups = groups
        self.libraryIDs = libraryIDs
        self.mediaScope = mediaScope
        self.sort = sort
        self.limit = limit
    }

    /// Decodes the document the server stores. Unknown members are dropped.
    init(json: WebJSON?) {
        guard case .object(let object) = json else {
            self.init()
            return
        }
        let decodedMatch = object["match"]?.stringValue == "any" ? "any" : "all"
        let decodedLibraries = Self.libraryIDs(object["library_ids"])
        let decodedScope = object["media_scope"]?.stringValue ?? ""
        let decodedLimit = object["limit"]?.intValue
        var decodedSort: QuerySort?
        if case .object(let sortObject)? = object["sort"],
           let field = sortObject["field"]?.stringValue, !field.isEmpty {
            decodedSort = QuerySort(field: field, order: sortObject["order"]?.stringValue ?? "")
        }
        var decodedGroups: [RuleGroup] = []
        if case .array(let rawGroups)? = object["groups"] {
            for rawGroup in rawGroups {
                guard case .object(let groupObject) = rawGroup else { continue }
                var rules: [Rule] = []
                if case .array(let rawRules)? = groupObject["rules"] {
                    for rawRule in rawRules {
                        guard case .object(let ruleObject) = rawRule,
                              let field = ruleObject["field"]?.stringValue,
                              let operation = ruleObject["op"]?.stringValue,
                              let value = ruleObject["value"] else { continue }
                        rules.append(Rule(field: field, operation: operation, value: value))
                    }
                }
                decodedGroups.append(RuleGroup(
                    match: groupObject["match"]?.stringValue == "any" ? "any" : "all",
                    rules: rules))
            }
        }
        self.init(
            match: decodedMatch, groups: decodedGroups, libraryIDs: decodedLibraries,
            mediaScope: decodedScope, sort: decodedSort, limit: decodedLimit)
    }

    /// The document as the server stores it: only meaningful members are sent.
    var json: WebJSON {
        var object: [String: WebJSON] = [
            "match": .string(match),
            "groups": .array(groups.compactMap(Self.encodeGroup))
        ]
        if !libraryIDs.isEmpty {
            object["library_ids"] = .array(libraryIDs.map(Self.encodeLibraryID))
        }
        if !mediaScope.isEmpty {
            object["media_scope"] = .string(mediaScope)
        }
        if let sort, !sort.field.isEmpty {
            var sortObject: [String: WebJSON] = ["field": .string(sort.field)]
            if !sort.order.isEmpty { sortObject["order"] = .string(sort.order) }
            object["sort"] = .object(sortObject)
        }
        if let limit { object["limit"] = .number(Double(limit)) }
        return .object(object)
    }

    private static func encodeGroup(_ group: RuleGroup) -> WebJSON? {
        let rules: [WebJSON] = group.rules.map { rule in
            .object(["field": .string(rule.field), "op": .string(rule.operation), "value": rule.value])
        }
        guard !rules.isEmpty else { return nil }
        return .object(["match": .string(group.match), "rules": .array(rules)])
    }

    /// A query's `library_ids` are integers, unlike the string ids in the rest
    /// of the API.
    private static func libraryIDs(_ value: WebJSON?) -> [String] {
        guard case .array(let items)? = value else { return [] }
        return items.compactMap { $0.stringValue ?? $0.intValue.map(String.init) }
    }

    /// An id that is not a number is sent as it is, so the server refuses the
    /// query. Dropping it would widen the collection to every library.
    private static func encodeLibraryID(_ id: String) -> WebJSON {
        Int(id).map { .number(Double($0)) } ?? .string(id)
    }

    /// A rule is complete when it names a field, an operator and a value that
    /// is not missing, blank, or a range with an empty end. A smart
    /// collection needs at least one complete rule (catalog-api.md).
    var hasCompleteRule: Bool {
        groups.contains { group in group.rules.contains(where: Self.isComplete) }
    }

    static func isComplete(_ rule: Rule) -> Bool {
        guard !rule.field.trimmingCharacters(in: .whitespaces).isEmpty,
              !rule.operation.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        switch rule.value {
        case .null: return false
        case .string(let text): return !text.trimmingCharacters(in: .whitespaces).isEmpty
        case .number, .bool: return true
        case .array(let items):
            // A between range with an empty end is incomplete.
            return items.count == 2 && items.allSatisfy { item in
                switch item {
                case .null: false
                case .string(let text): !text.trimmingCharacters(in: .whitespaces).isEmpty
                default: true
                }
            }
        case .object: return true
        }
    }

    /// The complete rules across all groups, in order.
    var completeRules: [Rule] {
        groups.flatMap(\.rules).filter(Self.isComplete)
    }
}

// MARK: - Rule vocabulary

/// The smart-collection rule vocabulary Astrid's editor offers, from the
/// contract's "Rule fields and operators" table (`catalog-api.md`) and the
/// server's `query_definition.go` (`queryFieldDefs`, `querySortDefs`).
/// A field or operator a server does not accept answers 422, so the editor
/// offers only the documented ones.
nonisolated enum CollectionRuleVocabulary {
    nonisolated struct Field: Equatable, Sendable, Identifiable {
        let id: String
        let label: String
        let ops: [String]
        let valueKind: ValueKind
        /// Whether the field reads the viewer's own activity; offered only for
        /// personal collections.
        let isPersonalized: Bool
        /// Whether the field belongs to the extended rule set an older server
        /// may not accept (`extended_query_rules`).
        let isExtended: Bool
    }

    nonisolated enum ValueKind: Equatable, Sendable {
        /// Free text compared with the field's text operators.
        case text
        /// A whole number or numeric range.
        case number
        /// A year (decade's first year, or year bounds).
        case year
        /// A calendar date / RFC 3339 time, or a span like `30d`.
        case date
        /// A `true` / `false` toggle.
        case boolean
        /// One of a fixed set of values.
        case choice([String])
        /// A media type list (`movie`, `series`, `episode`).
        case mediaType
    }

    /// Every smart-collection field the editor offers.
    static let fields: [Field] = {
        func field(
            _ id: String, _ label: String, _ ops: [String], _ kind: ValueKind,
            personalized: Bool = false, extended: Bool = false
        ) -> Field {
            Field(id: id, label: label, ops: ops, valueKind: kind, isPersonalized: personalized, isExtended: extended)
        }
        let textOps = ["is", "is_not"]
        let numberOps = ["gt", "gte", "lt", "lte", "between"]
        let dateOps = ["gt", "lt", "between", "in_last", "not_in_last"]
        let fuzzyOps = ["contains", "not_contains", "is", "is_not", "begins_with", "ends_with"]
        return [
            field("type", "Media type", textOps, .mediaType),
            field("genre", "Genre", ["is", "is_not", "contains"], .text),
            field("year", "Year", ["is", "is_not", "gt", "gte", "lt", "lte", "between"], .year),
            field("decade", "Decade", textOps, .year, extended: true),
            field("rating_imdb", "IMDb rating", numberOps, .number),
            field("rating_tmdb", "TMDB rating", numberOps, .number, extended: true),
            field("rating_rt_critic", "Rotten Tomatoes (critics)", numberOps, .number, extended: true),
            field("rating_rt_audience", "Rotten Tomatoes (audience)", numberOps, .number, extended: true),
            field("runtime", "Runtime (minutes)", numberOps, .number, extended: true),
            field("studio", "Studio", textOps, .text),
            field("network", "Network", textOps, .text),
            field("country", "Country", textOps, .text),
            field("original_language", "Original language", textOps, .text),
            field("content_rating", "Content rating", textOps, .text),
            field("status", "Status", textOps, .text),
            field("keyword", "Keyword", textOps, .text, extended: true),
            field("title", "Title", fuzzyOps, .text, extended: true),
            field("show_title", "Show title", fuzzyOps, .text, extended: true),
            field("actor", "Actor", textOps, .text),
            field("director", "Director", textOps, .text),
            field("writer", "Writer", textOps, .text),
            field("producer", "Producer", textOps, .text),
            field("added_at", "Date added", dateOps, .date, extended: true),
            field("release_date", "Release date", dateOps, .date, extended: true),
            field("latest_episode_added", "Latest episode added", dateOps, .date, extended: true),
            field("last_air_date", "Last air date", dateOps, .date, extended: true),
            field("resolution", "Resolution", textOps, .text),
            field("audio_language", "Audio language", textOps, .text),
            field("subtitle_language", "Subtitle language", textOps, .text),
            field("hdr", "HDR", ["is"], .boolean),
            field("dolby_vision", "Dolby Vision", ["is"], .boolean),
            field("watched", "Watched", ["is"], .boolean, personalized: true),
            field("in_progress", "In progress", ["is"], .boolean, personalized: true),
            field("favorited", "Favourite", ["is"], .boolean, personalized: true),
            field("in_watchlist", "On watchlist", ["is"], .boolean, personalized: true),
            field("last_watched", "Last watched", ["gt", "gte", "lt", "lte", "between", "in_last", "not_in_last"],
                  .date, personalized: true, extended: true)
        ]
    }()

    /// The fields offered for one collection's editor: the personalized ones
    /// only on personal collections, and the extended ones only when the
    /// server supports them.
    static func fields(includePersonalized: Bool, includeExtended: Bool) -> [Field] {
        fields.filter { field in
            (!field.isPersonalized || includePersonalized) && (!field.isExtended || includeExtended)
        }
    }

    static func field(_ id: String) -> Field? {
        fields.first { $0.id == id }
    }

    /// Operators every field kind may show, in a display order.
    static let operatorLabels: [String: String] = [
        "is": "is",
        "is_not": "is not",
        "contains": "contains",
        "not_contains": "does not contain",
        "begins_with": "begins with",
        "ends_with": "ends with",
        "gt": "is greater than",
        "gte": "is at least",
        "lt": "is less than",
        "lte": "is at most",
        "between": "is between",
        "in_last": "is in the last",
        "not_in_last": "is not in the last"
    ]

    /// One sort the editor offers (`querySortDefs`).
    nonisolated struct SortField: Equatable, Sendable {
        let field: String
        let label: String
        let defaultOrder: String
        let isPersonalized: Bool
    }

    /// The smart-collection sort fields, with their default direction. An
    /// empty `field` means the collection's own source order.
    static let sortFields: [SortField] = [
        SortField(field: "", label: "Source order", defaultOrder: "", isPersonalized: false),
        SortField(field: "title", label: "Title", defaultOrder: "asc", isPersonalized: false),
        SortField(field: "added_at", label: "Date added", defaultOrder: "desc", isPersonalized: false),
        SortField(field: "release_date", label: "Release date", defaultOrder: "desc", isPersonalized: false),
        SortField(field: "last_air_date", label: "Last air date", defaultOrder: "desc", isPersonalized: false),
        SortField(field: "latest_episode_added", label: "Latest episode added", defaultOrder: "desc", isPersonalized: false),
        SortField(field: "year", label: "Year", defaultOrder: "desc", isPersonalized: false),
        SortField(field: "content_rating", label: "Content rating", defaultOrder: "asc", isPersonalized: false),
        SortField(field: "runtime", label: "Runtime", defaultOrder: "desc", isPersonalized: false),
        SortField(field: "rating_imdb", label: "IMDb rating", defaultOrder: "desc", isPersonalized: false),
        SortField(field: "rating_tmdb", label: "TMDB rating", defaultOrder: "desc", isPersonalized: false),
        SortField(field: "rating_rt_critic", label: "Rotten Tomatoes (critics)", defaultOrder: "desc", isPersonalized: false),
        SortField(field: "rating_rt_audience", label: "Rotten Tomatoes (audience)", defaultOrder: "desc", isPersonalized: false),
        SortField(field: "resolution", label: "Resolution", defaultOrder: "desc", isPersonalized: false),
        SortField(field: "bitrate", label: "Bitrate", defaultOrder: "desc", isPersonalized: false),
        SortField(field: "progress", label: "Progress", defaultOrder: "desc", isPersonalized: true),
        SortField(field: "date_viewed", label: "Date viewed", defaultOrder: "desc", isPersonalized: true),
        SortField(field: "plays", label: "Plays", defaultOrder: "desc", isPersonalized: true)
    ]

    /// - Parameter ratingSources: the ratings the server shows. It ignores a
    ///   sort by any other, so those are not offered. Nil offers every one.
    static func sorts(includePersonalized: Bool, ratingSources: Set<String>? = nil) -> [SortField] {
        sortFields.filter { sort in
            guard includePersonalized || !sort.isPersonalized else { return false }
            guard sort.field.hasPrefix("rating_"), let ratingSources else { return true }
            return ratingSources.contains(String(sort.field.dropFirst("rating_".count)))
        }
    }
}

// MARK: - Display filter

/// A collection's `display_query_definition`: the "Show only" filter
/// (`watched` and `media` presets from `display_filter_presets`). Absent when
/// no filter applies.
nonisolated struct CollectionDisplayFilter: Equatable, Sendable {
    /// `all`, `watched`, `unwatched` — or empty for unset.
    var watched: String
    /// `all`, `movie`, `series` — or empty for unset.
    var media: String

    init(watched: String = "all", media: String = "all") {
        self.watched = watched
        self.media = media
    }

    /// Decodes the stored fragment: `{"watched": "watched", "media": "movie"}`
    /// or `{"filters": [...]}` forms are both tolerated; only the presets the
    /// editor offers are read back.
    init(json: WebJSON?) {
        guard case .object(let object) = json else {
            self.init()
            return
        }
        let decodedWatched = object["watched"]?.stringValue ?? "all"
        let decodedMedia = object["media"]?.stringValue ?? "all"
        self.init(watched: decodedWatched, media: decodedMedia)
    }

    var isActive: Bool {
        (watched.isEmpty || watched == "all") && (media.isEmpty || media == "all") ? false : true
    }

    /// The fragment the server stores, or nil when no filter applies.
    var json: WebJSON? {
        guard isActive else { return nil }
        var object: [String: WebJSON] = [:]
        if !watched.isEmpty, watched != "all" { object["watched"] = .string(watched) }
        if !media.isEmpty, media != "all" { object["media"] = .string(media) }
        return object.isEmpty ? nil : .object(object)
    }
}

// MARK: - WebJSON helpers

extension WebJSON {
    /// The value as an Int when it is an integral number.
    var intValue: Int? {
        if case .number(let value) = self { return Int(exactly: value) }
        if case .string(let string) = self { return Int(string) }
        return nil
    }
}

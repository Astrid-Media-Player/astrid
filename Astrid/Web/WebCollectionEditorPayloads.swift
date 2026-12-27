//
//  WebCollectionEditorPayloads.swift
//  Astrid
//
//  The collection editor's form payloads: the draft from React, the smart
//  query and rule shapes, and the rule vocabulary schema the form draws.
//  In lockstep with Frontend/src/bridge/types.ts.
//

import Foundation

// MARK: - Draft (editor form)

/// The editor form's draft, sent from React on save / preview and mapped to
/// the native `CollectionDraft`.
nonisolated struct WebCollectionDraft: Codable, Equatable, Sendable {
    let name: String
    let description: String
    let isShared: Bool
    let includeInServerCollections: Bool
    let smartQuery: WebSmartQuery
    let displayFilter: WebCollectionDisplayFilter
    let sortField: String
    let sortOrder: String
    let syncSchedule: String
    let maxItems: Int
    let sourceURL: String
    let collectionType: String
}

nonisolated struct WebCollectionDisplayFilter: Codable, Equatable, Sendable {
    let watched: String
    let media: String
}

/// A smart-collection query document as the rule builder edits it.
nonisolated struct WebSmartQuery: Codable, Equatable, Sendable {
    let match: String
    let groups: [WebSmartRuleGroup]
    let libraryIDs: [String]
    let mediaScope: String
    let sortField: String?
    let sortOrder: String?
    let limit: Int?

    init(
        match: String = "all", groups: [WebSmartRuleGroup] = [], libraryIDs: [String] = [],
        mediaScope: String = "", sortField: String? = nil, sortOrder: String? = nil, limit: Int? = nil
    ) {
        self.match = match
        self.groups = groups
        self.libraryIDs = libraryIDs
        self.mediaScope = mediaScope
        self.sortField = sortField
        self.sortOrder = sortOrder
        self.limit = limit
    }

    init(_ definition: SmartQueryDefinition) {
        match = definition.match
        groups = definition.groups.map { WebSmartRuleGroup(match: $0.match, rules: $0.rules.map(WebSmartRule.init)) }
        libraryIDs = definition.libraryIDs
        mediaScope = definition.mediaScope
        sortField = definition.sort?.field
        sortOrder = definition.sort?.order
        limit = definition.limit
    }

    var definition: SmartQueryDefinition {
        var sort: SmartQueryDefinition.QuerySort?
        if let sortField, !sortField.isEmpty { sort = .init(field: sortField, order: sortOrder ?? "") }
        return SmartQueryDefinition(
            match: match, groups: groups.map(\.definition), libraryIDs: libraryIDs,
            mediaScope: mediaScope, sort: sort, limit: limit)
    }
}

nonisolated struct WebSmartRuleGroup: Codable, Equatable, Sendable {
    let match: String
    let rules: [WebSmartRule]

    var definition: SmartQueryDefinition.RuleGroup {
        .init(match: match, rules: rules.map(\.definition))
    }
}

/// One rule: its field, operator and value. The value travels as a small
/// tagged payload the form edits without stringly guessing: the rule's value
/// kind tells it which input to draw.
nonisolated struct WebSmartRule: Codable, Equatable, Sendable {
    let field: String
    let operation: String
    /// A string or `[min, max]` pair, or a boolean/number as text — the form's
    /// fields are text inputs and the server coerces by field kind.
    let value: String
    let valueMax: String?
    let isBoolean: Bool?

    private enum CodingKeys: String, CodingKey {
        case field, value, valueMax, isBoolean
        case operation = "op"
    }

    init(field: String, operation: String, value: String, valueMax: String? = nil, isBoolean: Bool? = nil) {
        self.field = field
        self.operation = operation
        self.value = value
        self.valueMax = valueMax
        self.isBoolean = isBoolean
    }

    init(_ rule: SmartQueryDefinition.Rule) {
        field = rule.field
        operation = rule.operation
        switch rule.value {
        case .string(let text):
            value = text
            valueMax = nil
            isBoolean = nil
        case .number(let number):
            value = number.formattedText
            valueMax = nil
            isBoolean = nil
        case .bool(let flag):
            value = ""
            valueMax = nil
            isBoolean = flag
        case .array(let items):
            value = items.first?.jsonText ?? ""
            valueMax = items.count > 1 ? items[1].jsonText : ""
            isBoolean = nil
        case .object, .null:
            value = ""
            valueMax = nil
            isBoolean = nil
        }
    }

    /// The rule as the server stores it. The field's value kind decides the
    /// JSON type: boolean rules send a bool, numeric/year rules a number (or
    /// a two-number range for `between`), every other field a string.
    var definition: SmartQueryDefinition.Rule {
        let info = CollectionRuleVocabulary.field(field)
        let kind = info?.valueKind
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedMax = valueMax?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if kind == .boolean {
            let flag = isBoolean ?? (trimmed.lowercased() == "true")
            return .init(field: field, operation: operation, value: .bool(flag))
        }
        if operation == "between" || operation == "in_last" || operation == "not_in_last" {
            if operation == "between" {
                switch kind {
                case .number, .year:
                    if let low = Double(trimmed), let high = Double(trimmedMax) {
                        return .init(field: field, operation: operation, value: .array([.number(low), .number(high)]))
                    }
                default:
                    return .init(field: field, operation: operation,
                                 value: .array([.string(trimmed), .string(trimmedMax)]))
                }
            }
            return .init(field: field, operation: operation, value: .string(trimmed))
        }
        switch kind {
        case .number, .year:
            if let number = Double(trimmed) {
                return .init(field: field, operation: operation, value: .number(number))
            }
        default:
            break
        }
        return .init(field: field, operation: operation, value: .string(trimmed))
    }
}

extension WebJSON {
    /// A scalar rendered as text for a form field.
    var jsonText: String {
        switch self {
        case .string(let text): text
        case .number(let value): value.formattedText
        case .bool(let flag): flag ? "true" : "false"
        case .null, .array, .object: ""
        }
    }
}

extension Double {
    /// A number as compact text: integral values without a decimal point.
    var formattedText: String {
        if rounded() == self, abs(self) < 1e15 { return String(Int(self)) }
        return String(self)
    }
}

extension CollectionDraft {
    /// Builds the native draft from the form's payload.
    init(web: WebCollectionDraft) {
        name = web.name
        description = web.description
        isShared = web.isShared
        includeInServerCollections = web.includeInServerCollections
        smartQuery = web.smartQuery.definition
        displayFilter = CollectionDisplayFilter(watched: web.displayFilter.watched, media: web.displayFilter.media)
        sortField = web.sortField
        sortOrder = web.sortOrder
        syncSchedule = web.syncSchedule
        maxItems = web.maxItems
        sourceURL = web.sourceURL
        collectionType = web.collectionType
    }
}

extension WebCollectionDraft {
    init(_ draft: CollectionDraft) {
        name = draft.name
        description = draft.description
        isShared = draft.isShared
        includeInServerCollections = draft.includeInServerCollections
        smartQuery = WebSmartQuery(draft.smartQuery)
        displayFilter = WebCollectionDisplayFilter(watched: draft.displayFilter.watched, media: draft.displayFilter.media)
        sortField = draft.sortField
        sortOrder = draft.sortOrder
        syncSchedule = draft.syncSchedule
        maxItems = draft.maxItems
        sourceURL = draft.sourceURL
        collectionType = draft.collectionType
    }
}

// MARK: - Rule vocabulary payload

/// `collections.schema`: the rule fields, operators, sorts, display filter
/// presets and import sources the editor form draws. Sent once so React never
/// hardcodes the server's rule vocabulary.
nonisolated struct WebCollectionSchema: Codable, Equatable, Sendable {
    static let schemaVersion = "collections.schema.v1"

    nonisolated struct RuleField: Codable, Equatable, Sendable {
        let id: String
        let label: String
        let ops: [String]
        let valueKind: String
        let isPersonalized: Bool
        let isExtended: Bool
    }

    nonisolated struct SortOption: Codable, Equatable, Sendable {
        let field: String
        let label: String
        let defaultOrder: String
    }

    let schema: String
    let fields: [RuleField]
    let operatorLabels: [String: String]
    let sorts: [SortOption]
    let displayFilterPresets: WebCollectionDisplayFilterPresets
    let importSources: [String]
    let syncSchedules: [String]

    static func build(
        capabilities: CollectionCapabilities?, isPersonal: Bool, ratingSources: Set<String>? = nil
    ) -> WebCollectionSchema {
        let fields = CollectionRuleVocabulary.fields(includePersonalized: isPersonal, includeExtended: true)
        let sorts = CollectionRuleVocabulary.sorts(includePersonalized: isPersonal, ratingSources: ratingSources)
        let presets = capabilities?.displayFilterPresets ?? .init()
        return WebCollectionSchema(
            schema: Self.schemaVersion,
            fields: fields.map { field in
                RuleField(
                    id: field.id, label: field.label, ops: field.ops,
                    valueKind: Self.valueKindName(field.valueKind),
                    isPersonalized: field.isPersonalized, isExtended: field.isExtended)
            },
            operatorLabels: CollectionRuleVocabulary.operatorLabels,
            sorts: sorts.map { SortOption(field: $0.field, label: $0.label, defaultOrder: $0.defaultOrder) },
            displayFilterPresets: WebCollectionDisplayFilterPresets(watched: presets.watched, media: presets.media),
            importSources: capabilities?.isAvailable == true ? capabilities?.importSources ?? [] : [],
            syncSchedules: ["", "daily", "weekly", "monthly"]
        )
    }

    private static func valueKindName(_ kind: CollectionRuleVocabulary.ValueKind) -> String {
        switch kind {
        case .text: "text"
        case .number: "number"
        case .year: "year"
        case .date: "date"
        case .boolean: "boolean"
        case .choice: "choice"
        case .mediaType: "mediaType"
        }
    }
}

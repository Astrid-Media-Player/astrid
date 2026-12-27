//
//  CollectionsQueryTests.swift
//  AstridTests
//
//  Collections smart-query documents, the rule vocabulary, the display filter
//  and the editor draft's partial update body.
//

import Foundation
import Testing

@testable import Astrid

// MARK: - Smart query & vocabulary

@Suite("Smart collection query")
struct SmartCollectionQueryTests {
    @Test
    func queryRoundTripsThroughItsJSONDocument() {
        let query = SmartQueryDefinition(
            match: "any",
            groups: [
                .init(match: "all", rules: [
                    .init(field: "genre", operation: "is", value: .string("Drama")),
                    .init(field: "year", operation: "between", value: .array([.number(1990), .number(1999)]))
                ]),
                .init(match: "any", rules: [
                    .init(field: "watched", operation: "is", value: .bool(false))
                ])
            ],
            libraryIDs: ["1", "2"],
            mediaScope: "movie",
            sort: .init(field: "rating_imdb", order: "desc"),
            limit: 50
        )
        let decoded = SmartQueryDefinition(json: query.json)
        #expect(decoded == query)
        #expect(decoded.hasCompleteRule)
        #expect(decoded.completeRules.count == 3)
    }

    @Test
    func libraryIDsAreIntegersOnTheWire() throws {
        let stored = try JSONDecoder().decode(
            WebJSON.self, from: Data(#"{"match":"all","groups":[],"library_ids":[2,10]}"#.utf8))
        let query = SmartQueryDefinition(json: stored)
        #expect(query.libraryIDs == ["2", "10"])
        let sent = String(bytes: try JSONEncoder().encode(query.json), encoding: .utf8)
        #expect(try #require(sent).contains(#""library_ids":[2,10]"#))
        // Never dropped, which would widen the collection to every library.
        #expect(SmartQueryDefinition(libraryIDs: ["x"]).json.objectValue?["library_ids"] == .array([.string("x")]))
    }

    @Test
    func emptyDocumentHasNoCompleteRule() {
        #expect(SmartQueryDefinition(json: .object([:])).hasCompleteRule == false)
        #expect(SmartQueryDefinition(json: nil).hasCompleteRule == false)
        #expect(
            SmartQueryDefinition(
                groups: [.init(match: "all", rules: [.init(field: "title", operation: "contains", value: .string(" "))])]
            ).hasCompleteRule == false
        )
        // A between range with an empty end is incomplete.
        #expect(
            SmartQueryDefinition(
                groups: [.init(match: "all", rules: [
                    .init(field: "year", operation: "between", value: .array([.string("1990"), .string("")]))
                ])]
            ).hasCompleteRule == false
        )
    }

    @Test
    func storedUnknownRuleMembersAreDroppedButKnownRulesKept() {
        let document = WebJSON.object([
            "match": .string("all"),
            "future_top_level": .bool(true),
            "groups": .array([
                .object([
                    "match": .string("all"),
                    "rules": .array([
                        .object(["field": .string("genre"), "op": .string("is"), "value": .string("Drama"),
                                 "future_rule_member": .string("x")])
                    ])
                ])
            ])
        ])
        let query = SmartQueryDefinition(json: document)
        #expect(query.groups.count == 1)
        #expect(query.groups[0].rules.count == 1)
        #expect(query.groups[0].rules[0].field == "genre")
        #expect(query.groups[0].rules[0].operation == "is")
    }

    @Test
    func vocabularyOffersPersonalizedAndExtendedFieldsConditionally() {
        let plain = CollectionRuleVocabulary.fields(includePersonalized: false, includeExtended: false)
        #expect(plain.contains { $0.id == "genre" })
        #expect(plain.contains { $0.id == "watched" } == false)
        #expect(plain.contains { $0.id == "runtime" } == false)
        let personal = CollectionRuleVocabulary.fields(includePersonalized: true, includeExtended: true)
        #expect(personal.contains { $0.id == "watched" })
        #expect(personal.contains { $0.id == "runtime" })
        #expect(personal.contains { $0.id == "keyword" })
        let genre = CollectionRuleVocabulary.field("genre")
        #expect(genre?.ops == ["is", "is_not", "contains"])
        #expect(genre?.valueKind == .text)
    }

    @Test
    func displayFilterIsActiveOnlyWhenSet() {
        #expect(CollectionDisplayFilter().isActive == false)
        #expect(CollectionDisplayFilter().json == nil)
        let watched = CollectionDisplayFilter(watched: "unwatched", media: "all")
        #expect(watched.isActive)
        #expect(watched.json == .object(["watched": .string("unwatched")]))
        #expect(CollectionDisplayFilter(json: watched.json) == watched)
    }
}

// MARK: - Draft → partial update

@Suite("Collection draft")
struct CollectionDraftTests {
    private func record(
        name: String = "Rainy days", description: String = "Wet", isShared: Bool = false,
        include: Bool = false, type: String = "manual", query: WebJSON? = nil,
        display: WebJSON? = nil, sort: WebJSON? = nil, sourceURL: String = "",
        cadence: String = "", schedule: String = ""
    ) -> PersonalCollection {
        PersonalCollection(
            id: "c1", profileID: "p1", creatorProfileID: "p1", name: name, description: description,
            collectionType: type, isShared: isShared, queryDefinition: query,
            sortConfig: sort, displayQueryDefinition: display, sourceURL: sourceURL,
            syncSchedule: schedule, syncCadence: cadence, includeInServerCollections: include
        )
    }

    @Test
    func unchangedDraftBuildsAnEmptyUpdate() {
        let collection = record()
        let draft = CollectionDraft(collection: collection)
        let body = draft.update(from: collection, capabilities: nil)
        #expect(body.isEmpty)
    }

    @Test
    func onlyChangedFieldsAreSent() {
        let collection = record()
        var draft = CollectionDraft(collection: collection)
        draft.name = "Sunny days"
        draft.description = "New description"
        draft.isShared = true
        let body = draft.update(from: collection, capabilities: nil)
        #expect(body.name == "Sunny days")
        #expect(body.description == "New description")
        #expect(body.isShared == true)
        #expect(body.includeInServerCollections == nil)
        #expect(body.queryDefinition == nil)
        #expect(body.sortConfig == nil)
        #expect(!body.isEmpty)
    }

    @Test
    func descriptionIsNotSentWithoutTheCapability() {
        let collection = record()
        var draft = CollectionDraft(collection: collection)
        draft.description = "Edited"
        let capabilities = CollectionCapabilities(state: "available", allowed: true, createDescription: false)
        let body = draft.update(from: collection, capabilities: capabilities)
        #expect(body.description == nil)
        #expect(body.isEmpty)
    }

    @Test
    func smartRulesSendTheirLibrariesInsideTheQuery() throws {
        let collection = record(type: "smart", query: .object([
            "match": .string("all"),
            "groups": .array([.object(["match": .string("all"), "rules": .array([
                .object(["field": .string("genre"), "op": .string("is"), "value": .string("Drama")])
            ])])]),
            "library_ids": .array([.number(1)])
        ]))
        var draft = CollectionDraft(collection: collection)
        #expect(draft.isSmart)
        // The same rules rebuild to the same definition: nothing sent.
        #expect(draft.update(from: collection, capabilities: nil).queryDefinition == nil)
        draft.smartQuery.libraryIDs = ["1", "2"]
        let body = draft.update(from: collection, capabilities: nil)
        #expect(body.queryDefinition?.objectValue?["library_ids"] == .array([.number(1), .number(2)]))
        #expect(try WebJSON.encode(body).objectValue?["library_ids"] == nil)
    }

    @Test
    func syncScheduleIsOnlySentWhenEditable() {
        let collection = record(type: "mdblist", sourceURL: "https://mdblist.com/lists/x/y", cadence: "daily", schedule: "daily")
        var draft = CollectionDraft(collection: collection)
        draft.syncSchedule = "weekly"
        let locked = CollectionCapabilities(state: "available", allowed: true, imports: true, syncScheduleEditable: false)
        #expect(draft.update(from: collection, capabilities: locked).syncSchedule == nil)
        let editable = CollectionCapabilities(state: "available", allowed: true, imports: true, syncScheduleEditable: true)
        #expect(draft.update(from: collection, capabilities: editable).syncSchedule == "weekly")
    }

    @Test
    func clearingTheSortSendsAnEmptySortObject() {
        let collection = record(sort: .object(["field": .string("title"), "order": .string("asc")]))
        var draft = CollectionDraft(collection: collection)
        #expect(draft.sortField == "title")
        #expect(draft.sortOrder == "asc")
        draft.sortField = ""
        draft.sortOrder = ""
        let body = draft.update(from: collection, capabilities: nil)
        #expect(body.sortConfig == .object([:]))
    }
}

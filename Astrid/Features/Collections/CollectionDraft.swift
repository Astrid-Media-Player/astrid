//
//  CollectionDraft.swift
//  Astrid
//
//  The collection editor's unsaved draft and the partial `updateCollection`
//  body built from the fields that changed.
//

import Foundation

// MARK: - Draft

/// The editor's unsaved draft of a collection's fields (`CollectionDraft`).
/// Titles are not in the draft: a manual collection's titles save as they
/// change. The draft is compared against the server record to build the
/// partial `updateCollection` body.
struct CollectionDraft: Equatable, Sendable {
    var name: String
    var description: String
    var isShared: Bool
    var includeInServerCollections: Bool
    /// For a smart collection: match mode, rule groups, libraries, scope, sort.
    var smartQuery: SmartQueryDefinition
    /// `watched` / `media` display filter presets.
    var displayFilter: CollectionDisplayFilter
    /// The smart collection's stored default sort (`""` field for unset).
    var sortField: String
    var sortOrder: String
    /// Synced list's cadence: `""`, `daily`, `weekly` or `monthly`.
    var syncSchedule: String
    /// Synced list's cap on titles (0 = whole list).
    var maxItems: Int
    /// The synced list's source link, when changed.
    var sourceURL: String
    var collectionType: String

    init(collection: PersonalCollection) {
        name = collection.name
        description = collection.description
        isShared = collection.isShared
        includeInServerCollections = collection.includeInServerCollections
        smartQuery = SmartQueryDefinition(json: collection.queryDefinition)
        displayFilter = CollectionDisplayFilter(json: collection.displayQueryDefinition)
        if let sortConfig = collection.sortConfig?.objectValue,
           let field = sortConfig["field"]?.stringValue, !field.isEmpty {
            sortField = field
            sortOrder = sortConfig["order"]?.stringValue ?? ""
        } else {
            sortField = ""
            sortOrder = ""
        }
        syncSchedule = collection.syncCadence == "custom" ? collection.syncSchedule : collection.syncCadence
        maxItems = collection.itemCount
        sourceURL = collection.sourceURL
        collectionType = collection.collectionType
    }

    var isSmart: Bool { collectionType == "smart" }
    var isManual: Bool { collectionType == "manual" }
    var isSynced: Bool { !isSmart && !isManual }

    /// Whether the name is usable (non-empty after trimming).
    var hasValidName: Bool { !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// A smart collection needs at least one complete rule before Create/Save;
    /// every kind needs a non-empty name.
    var isSaveable: Bool {
        guard hasValidName else { return false }
        return isSmart ? smartQuery.hasCompleteRule : true
    }

    /// Builds the partial update: only the fields that actually changed are
    /// sent, so an untouched server value (including a sort the server stored
    /// in a shape this editor does not own) is preserved.
    func update(from collection: PersonalCollection, capabilities: CollectionCapabilities?) -> PersonalCollectionUpdate {
        var body = PersonalCollectionUpdate()
        applyIdentity(to: &body, from: collection, capabilities: capabilities)
        applySmartRules(to: &body, from: collection)
        applyDisplayFilter(to: &body, from: collection)
        applySort(to: &body, from: collection)
        applySyncedFields(to: &body, from: collection, capabilities: capabilities)
        return body
    }

    private func applyIdentity(
        to body: inout PersonalCollectionUpdate, from collection: PersonalCollection,
        capabilities: CollectionCapabilities?
    ) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedName != collection.name, !trimmedName.isEmpty { body.name = trimmedName }
        if description != collection.description, capabilities?.createDescription ?? true {
            body.description = description
        }
        if isShared != collection.isShared { body.isShared = isShared }
        if includeInServerCollections != collection.includeInServerCollections {
            body.includeInServerCollections = includeInServerCollections
        }
    }

    private func applySmartRules(to body: inout PersonalCollectionUpdate, from collection: PersonalCollection) {
        guard isSmart else { return }
        let originalQuery = SmartQueryDefinition(json: collection.queryDefinition)
        guard smartQuery != originalQuery else { return }
        body.queryDefinition = smartQuery.json
        if smartQuery.libraryIDs != originalQuery.libraryIDs || smartQuery.mediaScope != originalQuery.mediaScope {
            body.libraryIDs = smartQuery.libraryIDs
        }
    }

    private func applyDisplayFilter(to body: inout PersonalCollectionUpdate, from collection: PersonalCollection) {
        if displayFilter != CollectionDisplayFilter(json: collection.displayQueryDefinition) {
            body.displayQueryDefinition = displayFilter.json ?? .object([:])
        }
    }

    private func applySort(to body: inout PersonalCollectionUpdate, from collection: PersonalCollection) {
        let stored = collection.sortConfig?.objectValue ?? [:]
        let storedField = stored["field"]?.stringValue ?? ""
        let storedOrder = stored["order"]?.stringValue ?? ""
        let changedField = sortField != storedField
        let changedOrder = !sortField.isEmpty && sortOrder != storedOrder
        guard changedField || changedOrder else { return }
        var sort: [String: WebJSON] = [:]
        if !sortField.isEmpty {
            sort["field"] = .string(sortField)
            if !sortOrder.isEmpty { sort["order"] = .string(sortOrder) }
        }
        body.sortConfig = .object(sort)
    }

    private func applySyncedFields(
        to body: inout PersonalCollectionUpdate, from collection: PersonalCollection,
        capabilities: CollectionCapabilities?
    ) {
        guard isSynced else { return }
        let originalCadence = collection.syncCadence == "custom" ? collection.syncSchedule : collection.syncCadence
        if syncSchedule != originalCadence, capabilities?.syncScheduleEditable ?? false {
            body.syncSchedule = syncSchedule
        }
        let trimmedURL = sourceURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let editableSource = collection.collectionType == "mdblist" || collection.collectionType == "tmdb_list"
        if editableSource, trimmedURL != collection.sourceURL, !trimmedURL.isEmpty {
            body.sourceURL = trimmedURL
        }
    }
}

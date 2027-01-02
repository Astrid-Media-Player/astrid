//
//  WebCollectionMapper.swift
//  Astrid
//
//  Maps the native collections models to the payloads the frontend draws.
//

import Foundation

@MainActor
enum WebCollectionMapper {
    static func capabilities(_ capabilities: CollectionCapabilities?) -> WebCollectionCapabilities? {
        guard let capabilities else { return nil }
        return WebCollectionCapabilities(
            available: capabilities.isAvailable,
            state: capabilities.state,
            canCreate: capabilities.createDescription && capabilities.isAvailable,
            loginSharing: capabilities.loginSharing,
            imports: capabilities.imports,
            importSources: capabilities.importSources,
            artwork: capabilities.artwork,
            itemReorder: capabilities.itemReorder,
            displayFilterFields: capabilities.displayFilterFields,
            displayFilterPresets: WebCollectionDisplayFilterPresets(
                watched: capabilities.displayFilterPresets.watched,
                media: capabilities.displayFilterPresets.media),
            collectionDefaultSort: capabilities.collectionDefaultSort,
            collectionSortPreferences: capabilities.collectionSortPreferences,
            sortPreferenceKinds: capabilities.sortPreferenceKinds,
            mdblistSearch: capabilities.mdblistSearch,
            mdblistAccountLists: capabilities.mdblistAccountLists,
            mdblistAccountListsConnectable: capabilities.mdblistAccountListsConnectable,
            syncScheduleEditable: capabilities.syncScheduleEditable,
            containsItem: capabilities.containsItem,
            previewPosters: capabilities.previewPosters,
            posterCollages: capabilities.posterCollages,
            scheduleTimeZone: capabilities.scheduleTimeZone.map { "\($0.abbreviation) (UTC\($0.utcOffset))" },
            revision: capabilities.revision
        )
    }

    static func collection(
        _ collection: PersonalCollection, actingProfileID: String, creatorName: String? = nil,
        baseURL: URL? = nil
    ) -> WebCollection {
        WebCollection(
            id: collection.id,
            profileID: collection.profileID,
            creatorProfileID: collection.creatorProfileID,
            name: collection.name,
            description: collection.description,
            collectionType: collection.collectionType,
            isShared: collection.isShared,
            isOwned: collection.creatorProfileID == actingProfileID || collection.creatorProfileID.isEmpty,
            itemCount: collection.itemCount,
            includeInServerCollections: collection.includeInServerCollections,
            posterURL: ArtworkURLResolver.displayString(collection.posterURL, against: baseURL),
            posterIsCollage: collection.posterIsCollage,
            sortOrder: collection.sortOrder,
            sourceURL: collection.sourceURL,
            syncSchedule: collection.syncSchedule,
            syncCadence: collection.syncCadence,
            nextSyncAt: collection.nextSyncAt,
            lastSyncAt: collection.lastSyncAt,
            lastSyncStatus: collection.lastSyncStatus,
            lastSyncMessage: collection.lastSyncMessage,
            createdAt: collection.createdAt,
            updatedAt: collection.updatedAt,
            queryDefinition: collection.queryDefinition,
            displayQueryDefinition: collection.displayQueryDefinition,
            sortConfig: collection.sortConfig,
            creatorName: collection.creatorProfileID == actingProfileID ? nil : creatorName,
            contains: collection.contains
        )
    }

    static func serverCollection(
        _ card: SectionCollectionCard, baseURL: URL? = nil
    ) -> WebServerCollection {
        WebServerCollection(
            id: card.id,
            title: card.title,
            posterURL: ArtworkURLResolver.displayString(card.posterURL, against: baseURL),
            posterIsCollage: card.posterIsCollage,
            itemCount: card.itemCount,
            libraryID: card.libraryID,
            backdropURL: ArtworkURLResolver.displayString(card.backdropURL, against: baseURL)
        )
    }

    static func item(
        _ card: CatalogCard, canRemove: Bool, baseURL: URL? = nil
    ) -> WebCollectionItem {
        WebCollectionItem(
            itemID: card.id,
            title: card.title,
            kind: card.kind,
            seriesTitle: card.isEpisode ? card.seriesTitle : nil,
            // The card opens the series only when its headline names it.
            seriesID: card.isEpisode && card.namesSeries ? card.seriesID : nil,
            episodeLine: card.isEpisode ? card.subtitle : nil,
            compactEpisodeLine: card.compactSubtitle,
            year: card.year,
            posterURL: ArtworkURLResolver.displayString(card.posterURL, against: baseURL),
            posterIsEpisodeStill: card.posterIsEpisodeStill,
            positionSeconds: card.positionSeconds,
            isInProgress: card.isInProgress,
            overview: card.overview,
            isSeries: card.isSeries,
            isDirectlyPlayable: card.isDirectlyPlayable,
            userState: card.userState.map { WebCardUserState(
                played: $0.played, isFavorite: $0.isFavorite, inWatchlist: $0.inWatchlist) },
            canRemove: canRemove
        )
    }

    static func preview(
        _ preview: PersonalCollectionPreview?, baseURL: URL? = nil
    ) -> WebCollectionPreview? {
        guard let preview else { return nil }
        return WebCollectionPreview(
            items: preview.items.map { item in
                WebCollectionPreviewItem(
                    itemID: item.contentID, title: item.title, kind: item.type,
                    posterURL: ArtworkURLResolver.displayString(item.posterURL, against: baseURL))
            },
            total: preview.total
        )
    }

    static func searchResult(
        _ card: CatalogCard, baseURL: URL? = nil
    ) -> WebCollectionSearchResult {
        WebCollectionSearchResult(
            itemID: card.id,
            title: card.headline,
            kind: card.kind,
            subtitle: card.subtitle,
            posterURL: ArtworkURLResolver.displayString(card.posterURL, against: baseURL),
            posterIsEpisodeStill: card.posterIsEpisodeStill,
            positionSeconds: card.positionSeconds,
            isInProgress: card.isInProgress,
            userState: card.userState.map { WebCardUserState(
                played: $0.played, isFavorite: $0.isFavorite, inWatchlist: $0.inWatchlist) },
            isSeries: card.isSeries
        )
    }

    static func template(_ template: CollectionTemplate) -> WebCollectionTemplate {
        WebCollectionTemplate(
            id: template.id,
            title: template.title,
            description: template.description,
            source: template.source,
            mediaKind: template.mediaKind,
            category: template.category,
            posterPath: template.posterPath?.isEmpty == false ? template.posterPath : nil,
            defaultLimit: template.defaultLimit,
            defaultSyncSchedule: template.defaultSyncSchedule,
            mdblistURL: template.mdblistURL?.isEmpty == false ? template.mdblistURL : nil,
            tmdbListURL: template.tmdbListURL?.isEmpty == false ? template.tmdbListURL : nil,
            tmdbPreset: template.tmdbPreset?.isEmpty == false ? template.tmdbPreset : nil,
            tmdbMediaType: template.tmdbMediaType?.isEmpty == false ? template.tmdbMediaType : nil,
            tmdbTimeWindow: template.tmdbTimeWindow?.isEmpty == false ? template.tmdbTimeWindow : nil
        )
    }

    static func accountList(_ list: MDBListAccountList) -> WebMDBListAccountList {
        WebMDBListAccountList(
            name: list.name, url: list.url, mediaTypes: list.mediaTypes, itemCount: list.items,
            isPrivate: list.isPrivate, isDynamic: list.isDynamic, isOwned: list.isOwned)
    }

    static func list(_ list: MDBListList) -> WebMDBListList {
        WebMDBListList(
            id: list.id, name: list.name, userName: list.userName, description: list.description,
            mediaType: list.mediaType, itemCount: list.items, likes: list.likes, url: list.url)
    }
}

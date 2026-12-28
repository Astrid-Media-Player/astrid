import type { ProfileRestrictionsPayload } from "../src/bridge/types";

/** A profile without limits, on a server that supports every restriction. */
export function restrictions(
  overrides: Partial<ProfileRestrictionsPayload> = {},
): ProfileRestrictionsPayload {
  return {
    maxContentRating: "",
    maxAdvisoryAge: null,
    requireAdvisoryAge: false,
    requestsAllowed: true,
    libraryRestrictionsEnabled: false,
    allowedLibraryIDs: [],
    maxPlaybackQuality: "",
    excludedTags: [],
    maxAdvisoryAgeSupported: true,
    requireAdvisoryAgeSupported: true,
    requestsAllowedSupported: true,
    excludedTagsSupported: true,
    ...overrides,
  };
}

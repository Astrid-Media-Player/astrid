import { describe, expect, it } from "vitest";
import { Commands, Events } from "../src/bridge/types";
import type {
  AppStateSnapshot,
  BridgeEvent,
  BridgeRequest,
  BridgeResponseError,
  BridgeResponseOK,
  CatalogCardPayload,
  CollectionItemPayload,
  CollectionSearchResultPayload,
  ContentRatingDetailPayload,
  ContentRatingGuidancePayload,
  EpisodeSummaryPayload,
  PlaybackStateSnapshot,
  TitleDetailPayload,
} from "../src/bridge/types";

// The wire format is documented in src/bridge/types.ts and ARCHITECTURE.md §3.
// These tests lock the exact JSON shapes so the Swift side (Astrid/Web) can be
// mirrored by the Swift round-trip tests in AstridTests/Web without drifting.
// Bridge wire keys are camelCase: it is a new internal contract, independent of
// Silo's snake_case public API.

describe("command and event names", () => {
  it("uses dotted, namespaced names", () => {
    expect(Commands.getFullScreen).toBe("window.getFullScreen");
    expect(Commands.toggleFullScreen).toBe("window.toggleFullScreen");
    expect(Events.fullScreenChanged).toBe("window.fullScreenChanged");
    expect(Commands.ready).toBe("app.ready");
    expect(Commands.playbackGetTiming).toBe("playback.getTiming");
    expect(Commands.playbackSetTiming).toBe("playback.setTiming");
    expect(Commands.playbackGetVolume).toBe("playback.getVolume");
    expect(Commands.playbackSetVolume).toBe("playback.setVolume");
    expect(Commands.playbackToggle).toBe("playback.togglePlayback");
    expect(Commands.signOut).toBe("signin.signOut");
    expect(Events.snapshot).toBe("app.snapshot");
    expect(Events.playbackState).toBe("playback.state");
    expect(Events.command).toBe("app.command");
  });

  it("is unique per namespace", () => {
    const values = Object.values(Commands);
    expect(new Set(values).size).toBe(values.length);
  });

  it("names the playback-stop events that refresh Continue Watching", () => {
    expect(Events.playbackStopped).toBe("playback.stopped");
    expect(Events.playbackProgressChanged).toBe("playback.progressChanged");
    const stopped: import("../src/bridge/types").PlaybackStoppedPayload = {
      schema: "playback.stopped.v1",
      itemID: "movie:heat",
    };
    const changed: import("../src/bridge/types").PlaybackProgressChangedPayload = {
      schema: "playback.progressChanged.v1",
      itemID: "episode:1",
      seriesID: "series:1",
      playbackStopped: true,
    };
    expect(JSON.parse(JSON.stringify(stopped))).toEqual({
      schema: "playback.stopped.v1",
      itemID: "movie:heat",
    });
    expect(changed.playbackStopped).toBe(true);
  });

  it("names the connection-interruption command and events", () => {
    expect(Commands.connectionCheck).toBe("connection.check");
    expect(Commands.connectionRetry).toBe("connection.retry");
    expect(Events.connectionInterrupted).toBe("connection.interrupted");
    expect(Events.connectionRestored).toBe("connection.restored");
    expect(Events.artworkChanged).toBe("catalog.artworkChanged");
    const events = Object.values(Events);
    expect(new Set(events).size).toBe(events.length);
  });

  it("locks the item-scoped artwork-changed payload shape", () => {
    const payload: import("../src/bridge/types").ArtworkChangedPayload = {
      schema: "catalog.artworkChanged.v1",
      itemID: "movie:heat",
      posterURL: "/api/v2/artwork/poster.jpg?astridArtworkRevision=1",
      revision: 1,
      slot: "poster",
    };
    expect(JSON.parse(JSON.stringify(payload))).toEqual({
      schema: "catalog.artworkChanged.v1",
      itemID: "movie:heat",
      posterURL: "/api/v2/artwork/poster.jpg?astridArtworkRevision=1",
      revision: 1,
      slot: "poster",
    });
  });
});

describe("request envelope", () => {
  it("serializes to exactly { id, command, payload }", () => {
    const request: BridgeRequest = { id: "r1-abc", command: Commands.ready, payload: { foo: 1 } };
    expect(JSON.parse(JSON.stringify(request))).toEqual({
      id: "r1-abc",
      command: "app.ready",
      payload: { foo: 1 },
    });
  });

  it("omits payload when absent", () => {
    const request: BridgeRequest = { id: "r2", command: Commands.getState };
    expect(Object.keys(JSON.parse(JSON.stringify(request))).sort()).toEqual(["command", "id"]);
  });
});

describe("response envelope", () => {
  it("serializes ok:true with a result", () => {
    const response: BridgeResponseOK = { id: "r1", ok: true, result: { stage: "connection" } };
    expect(JSON.parse(JSON.stringify(response))).toEqual({
      id: "r1",
      ok: true,
      result: { stage: "connection" },
    });
  });

  it("serializes ok:false with a typed error", () => {
    const response: BridgeResponseError = {
      id: "r1",
      ok: false,
      error: { code: "invalid_payload", message: "bad payload" },
    };
    expect(JSON.parse(JSON.stringify(response))).toEqual({
      id: "r1",
      ok: false,
      error: { code: "invalid_payload", message: "bad payload" },
    });
  });
});

describe("event envelope", () => {
  it("serializes to exactly { event, payload }", () => {
    const event: BridgeEvent = { event: Events.snapshot, payload: { stage: "signIn" } };
    expect(JSON.parse(JSON.stringify(event))).toEqual({
      event: "app.snapshot",
      payload: { stage: "signIn" },
    });
  });
});

describe("app state snapshot", () => {
  const snapshot: AppStateSnapshot = {
    schema: "app.state.v1",
    stage: "profilePicker",
    server: { baseURL: "http://192.168.1.9:8090", serverID: "deployment-1" },
    account: { id: "a1", username: "sam", isAdministrator: false, canCurateMetadata: false },
    profile: { id: "p1", name: "Sam", hasPIN: true, isChild: false, isPrimary: true },
  };

  it("round-trips through JSON with camelCase keys intact", () => {
    const parsed = JSON.parse(JSON.stringify(snapshot)) as AppStateSnapshot;
    expect(parsed).toEqual(snapshot);
  });

  it("exposes the documented field names", () => {
    const keys = Object.keys(snapshot).sort();
    expect(keys).toEqual(["account", "profile", "schema", "server", "stage"]);
    expect(Object.keys(snapshot.server!).sort()).toEqual(["baseURL", "serverID"]);
    expect(Object.keys(snapshot.account!).sort()).toEqual([
      "canCurateMetadata",
      "id",
      "isAdministrator",
      "username",
    ]);
    expect(Object.keys(snapshot.profile!).sort()).toEqual([
      "hasPIN",
      "id",
      "isChild",
      "isPrimary",
      "name",
    ]);
  });

  it("carries the profile's profile photo URL when present", () => {
    const withPhoto: AppStateSnapshot = {
      ...snapshot,
      profile: {
        ...snapshot.profile!,
        profilePhotoURL: "http://192.168.1.9:8090/profile-avatars/sam.png",
      },
    };
    const parsed = JSON.parse(JSON.stringify(withPhoto)) as AppStateSnapshot;
    expect(parsed.profile?.profilePhotoURL).toBe("http://192.168.1.9:8090/profile-avatars/sam.png");
  });
});

describe("content preference payload fields", () => {
  it("locks the camelCase advisory, provenance and progress fields", () => {
    const card: Pick<
      CatalogCardPayload,
      "posterIsEpisodeStill" | "backdropIsEpisodeStill" | "isInProgress"
    > = { posterIsEpisodeStill: true, backdropIsEpisodeStill: false, isInProgress: true };
    const detail: Pick<
      TitleDetailPayload,
      "posterIsEpisodeStill" | "backdropIsEpisodeStill" | "advisoryAge" | "advisorySource"
    > = {
      posterIsEpisodeStill: true,
      backdropIsEpisodeStill: false,
      advisoryAge: 13,
      advisorySource: "commonsense",
    };
    const episode: Pick<EpisodeSummaryPayload, "stillIsEpisodeStill"> = {
      stillIsEpisodeStill: true,
    };
    const item: Pick<
      CollectionItemPayload,
      "posterIsEpisodeStill" | "positionSeconds" | "isInProgress"
    > = { posterIsEpisodeStill: true, positionSeconds: 0, isInProgress: true };
    const result: Pick<
      CollectionSearchResultPayload,
      "posterIsEpisodeStill" | "positionSeconds" | "isInProgress"
    > = { posterIsEpisodeStill: false, positionSeconds: 12, isInProgress: true };
    expect(Object.keys(card).sort()).toEqual([
      "backdropIsEpisodeStill",
      "isInProgress",
      "posterIsEpisodeStill",
    ]);
    expect(Object.keys(detail).sort()).toEqual([
      "advisoryAge",
      "advisorySource",
      "backdropIsEpisodeStill",
      "posterIsEpisodeStill",
    ]);
    expect(Object.keys(episode)).toEqual(["stillIsEpisodeStill"]);
    expect(Object.keys(item).sort()).toEqual([
      "isInProgress",
      "positionSeconds",
      "posterIsEpisodeStill",
    ]);
    expect(Object.keys(result).sort()).toEqual([
      "isInProgress",
      "positionSeconds",
      "posterIsEpisodeStill",
    ]);
  });
});

describe("content rating guidance payload fields", () => {
  it("locks the camelCase recognised, ambiguous and unrecognised shapes", () => {
    const detail: ContentRatingDetailPayload = {
      system: "mpa",
      authority: "Motion Picture Association (MPA)",
      country: "United States",
      medium: "film",
      classification: "PG-13",
      summary: "Parents strongly cautioned.",
      enforcement: "advisory",
    };
    const guidance: ContentRatingGuidancePayload = {
      original: "PG-13",
      status: "recognised",
      rating: detail,
      possibilities: [],
    };
    const parsed = JSON.parse(JSON.stringify(guidance)) as Record<string, unknown>;
    expect(Object.keys(parsed).sort()).toEqual(["original", "possibilities", "rating", "status"]);
    expect(Object.keys(parsed.rating as object).sort()).toEqual([
      "authority",
      "classification",
      "country",
      "enforcement",
      "medium",
      "summary",
      "system",
    ]);
    const ambiguous: ContentRatingGuidancePayload = {
      original: "PG",
      status: "ambiguous",
      possibilities: [detail],
    };
    expect(JSON.parse(JSON.stringify(ambiguous))).toEqual({
      original: "PG",
      status: "ambiguous",
      possibilities: [detail],
    });
    const unrecognised: ContentRatingGuidancePayload = {
      original: "Unrated",
      status: "unrecognised",
      possibilities: [],
    };
    expect(JSON.parse(JSON.stringify(unrecognised))).toEqual({
      original: "Unrated",
      status: "unrecognised",
      possibilities: [],
    });
  });
});

describe("playback state snapshot", () => {
  const snapshot: PlaybackStateSnapshot = {
    schema: "playback.state.v1",
    mode: "full",
    stage: "playing",
    title: "The Movie",
    subtitle: "S1 E1",
    seriesTitle: "The Series",
    itemID: "item-1",
    seriesID: "series-1",
    positionSeconds: 42.5,
    durationSeconds: 5400,
    isPlaying: true,
    wantsToPlay: true,
    bufferedAheadSeconds: 12,
    volume: 1,
    isMuted: false,
    canRetry: false,
    hasVideo: true,
    isPictureInPicturePossible: true,
    isPictureInPictureActive: false,
    notice: { kind: "information", message: "The audio is being converted." },
    audioOptions: [
      { index: 0, id: "audio-0", name: "English 5.1", language: "en", isSelected: true },
    ],
    selectedAudio: { id: "audio-0", index: 0 },
    subtitleChoices: [],
    qualityChoices: [
      {
        label: "1080p",
        displayName: "1080p",
        height: 1080,
        bitrateKbps: 8000,
        preservesSource: false,
      },
    ],
    activeQuality: "1080p",
    finishTime: "2026-01-01T00:00:00Z",
  };

  it("round-trips through JSON", () => {
    expect(JSON.parse(JSON.stringify(snapshot))).toEqual(snapshot);
  });

  it("exposes the documented field names when fully populated", () => {
    expect(Object.keys(snapshot).sort()).toEqual([
      "activeQuality",
      "audioOptions",
      "bufferedAheadSeconds",
      "canRetry",
      "durationSeconds",
      "finishTime",
      "hasVideo",
      "isMuted",
      "isPictureInPictureActive",
      "isPictureInPicturePossible",
      "isPlaying",
      "itemID",
      "mode",
      "notice",
      "positionSeconds",
      "qualityChoices",
      "schema",
      "selectedAudio",
      "seriesID",
      "seriesTitle",
      "stage",
      "subtitle",
      "subtitleChoices",
      "title",
      "volume",
      "wantsToPlay",
    ]);
  });

  it("omits absent optional fields from the JSON", () => {
    const minimal: PlaybackStateSnapshot = {
      schema: "playback.state.v1",
      mode: "hidden",
      stage: "paused",
      title: "",
      itemID: "",
      positionSeconds: 0,
      isPlaying: false,
      wantsToPlay: false,
      volume: 1,
      isMuted: false,
      canRetry: false,
      hasVideo: false,
      isPictureInPicturePossible: false,
      isPictureInPictureActive: false,
      audioOptions: [],
      subtitleChoices: [],
      qualityChoices: [],
    };
    expect("durationSeconds" in minimal).toBe(false);
    expect("notice" in minimal).toBe(false);
    expect("finishTime" in minimal).toBe(false);
  });
});

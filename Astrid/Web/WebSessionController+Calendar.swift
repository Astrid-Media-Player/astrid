import Foundation

extension WebSessionController {
    func handleCalendarMonth(_ payload: [String: WebJSON]?) async throws -> ReleaseCalendar {
        let fields = try Self.requireObject(payload, allowed: ["month", "filter", "libraryID"])
        let libraryID = fields["libraryID"]?.stringValue
        guard let month = fields["month"]?.stringValue,
              let filter = ReleaseCalendar.Filter(rawValue: fields["filter"]?.stringValue ?? ""),
              fields["libraryID"] == nil || libraryID?.isEmpty == false else {
            throw WebBridgeError.invalidPayload("invalid calendar query")
        }
        guard let scope = await homeModel?.scope() else {
            throw WebBridgeError(.internalError, "no active profile")
        }
        guard let url = try? ReleaseCalendar.requestURL(
            baseURL: scope.baseURL, month: month, filter: filter, libraryID: libraryID, timezone: .current
        ) else { throw WebBridgeError.invalidPayload("invalid calendar month") }
        let calendar = try await HomeClient().get(
            url, scope: scope, decoding: ReleaseCalendar.self, operationName: "getCalendar")
        return calendar.resolvingArtwork(against: scope.baseURL)
    }
}

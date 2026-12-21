//
//  PersonRequestURL.swift
//  Astrid
//

import Foundation

/// A person page's path, built from the documented pattern.
nonisolated enum PersonRequestURL {
    /// `getPerson`: `/api/v2/catalog/people/{id}`.
    static func person(personID: String, baseURL: URL) -> URL {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~!$&'()*+,;=:@")
        let escaped = personID.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        return SiloRequestURL.make(path: "/api/v2/catalog/people/\(escaped)", baseURL: baseURL)
    }

    /// Their credited titles: the catalog browse with `source=person`.
    static func credits(personID: String, baseURL: URL) -> URL {
        var components = URLComponents(
            url: SiloRequestURL.make(entryPoint: .catalogBrowse, baseURL: baseURL),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [
            URLQueryItem(name: "source", value: "person"),
            URLQueryItem(name: "person_id", value: personID)
        ]
        return components?.url ?? baseURL
    }
}

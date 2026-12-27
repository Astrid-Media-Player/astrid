//
//  ArtworkImagePipeline+Network.swift
//  Astrid
//
//  The network side of image delivery: same-server credentials, redirect
//  policy, manual fallback for unfollowed 3xx answers, and response
//  validation/decoding.
//

import Foundation

extension ArtworkImagePipeline {
    func fetchNetwork(
        state initialState: ArtworkFetchState,
        cached: ArtworkImageData?
    ) async throws -> ArtworkImageData {
        var state = initialState
        for _ in 0..<ArtworkRedirectPolicy.maximumRedirects {
            let (data, response) = try await performAttempt(&state, etag: cached?.etag)
            guard let http = response as? HTTPURLResponse else {
                try recordAndThrowTransportError(URLError(.badServerResponse), state: state, cache: "miss")
            }
            let mimeType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased()
            if let target = ArtworkRedirectPolicy.target(for: http, currentURL: state.currentURL) {
                // The signed route names a specific revision. Refuse any
                // redirect that could send the URL elsewhere or cache a
                // different image under that revision.
                guard !state.isSignedPreset, !ArtworkURLResolver.isSignedPreset(target),
                      ArtworkRedirectPolicy.allows(target, from: state.currentURL) else {
                    recordHTTPStatusFailure(
                        status: http.statusCode, data: data, mimeType: mimeType, state: state)
                    throw ArtworkImageError.httpStatus(http.statusCode)
                }
                Self.appendUnique([target.absoluteString], to: &state.redirects)
                if state.redirects.count >= ArtworkRedirectPolicy.maximumRedirects {
                    try recordAndThrowTooManyRedirects(state: state)
                }
                state.currentURL = target
                continue
            }
            if state.isSignedPreset, http.statusCode == 304, let cached, cached.etag != nil {
                recordSuccess(image: cached, http: http, state: state)
                return cached
            }
            return try finishResponse(data: data, http: http, responseMIME: mimeType, state: state)
        }
        try recordAndThrowTooManyRedirects(state: state)
    }

    private func performAttempt(
        _ state: inout ArtworkFetchState, etag: String?
    ) async throws -> (Data, URLResponse) {
        var urlRequest = makeRequest(state)
        if state.isSignedPreset {
            urlRequest.httpShouldHandleCookies = false
            urlRequest.cachePolicy = .reloadIgnoringLocalCacheData
            urlRequest.setValue(etag, forHTTPHeaderField: "If-None-Match")
        } else {
            if let server = state.request.server,
               !ArtworkURLResolver.isSameServer(state.currentURL, as: server.baseURL) {
                state.leftServer = true
            }
            state.credentials = applyCredentials(to: &urlRequest, state: state)
        }
        do {
            // A 3xx comes back as it is, for `ArtworkRedirectPolicy` to judge.
            return try await session.boundedData(for: urlRequest, maximumBytes: Self.maximumBytes)
        } catch let error as URLError where error.code == .dataLengthExceedsMaximum {
            recordTransportFailure(error, state: state, status: nil, cache: "miss")
            throw ArtworkImageError.tooLarge(Self.maximumBytes)
        } catch {
            try recordAndThrowTransportError(error, state: state, cache: "miss")
        }
    }

    private func makeRequest(_ state: ArtworkFetchState) -> URLRequest {
        var request = URLRequest(url: state.currentURL)
        request.httpMethod = "GET"
        request.setValue(
            "image/avif,image/webp,image/png,image/jpeg,image/gif,image/*,*/*;q=0.8",
            forHTTPHeaderField: "Accept")
        return request
    }

    private func applyCredentials(
        to request: inout URLRequest, state: ArtworkFetchState
    ) -> ArtworkCredentialState {
        guard !state.leftServer, let server = state.request.server,
              ArtworkURLResolver.isSameServer(state.currentURL, as: server.baseURL) else {
            return .none
        }
        var hasToken = false
        var hasProfileToken = false
        if let token = server.accessToken, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            hasToken = true
        }
        if let profileID = server.profileID, !profileID.isEmpty {
            request.setValue(profileID, forHTTPHeaderField: "X-Profile-Id")
        }
        if let profileToken = server.profileToken, !profileToken.isEmpty {
            request.setValue(profileToken, forHTTPHeaderField: "X-Profile-Token")
            hasProfileToken = true
        }
        SiloClientIdentity.apply(to: &request)
        return ArtworkCredentialState(hasAccessToken: hasToken, hasProfileToken: hasProfileToken)
    }

    private func finishResponse(
        data: Data,
        http: HTTPURLResponse,
        responseMIME: String?,
        state: ArtworkFetchState
    ) throws -> ArtworkImageData {
        guard (200..<300).contains(http.statusCode) else {
            recordHTTPStatusFailure(
                status: http.statusCode, data: data, mimeType: responseMIME, state: state)
            throw ArtworkImageError.httpStatus(http.statusCode)
        }
        guard let decoded = ArtworkImageDecoder.validate(data, responseMimeType: responseMIME),
              !state.isSignedPreset || decoded.mimeType == "image/png" else {
            let error = data.isEmpty ? ArtworkImageError.emptyResponse : ArtworkImageError.decodingFailed
            recordDecodingFailure(
                status: http.statusCode, mimeType: responseMIME, bytes: data.count,
                error: error, state: state)
            throw error
        }
        let image = ArtworkImageData(
            data: data, mimeType: decoded.mimeType,
            pixelWidth: decoded.pixelWidth, pixelHeight: decoded.pixelHeight,
            isVector: decoded.isVector, resolvedURL: state.resolved.url, cache: .miss,
            etag: state.isSignedPreset ? http.value(forHTTPHeaderField: "ETag") : nil)
        let noStore = http.value(forHTTPHeaderField: "Cache-Control")?
            .split(separator: ",")
            .contains(where: { $0.trimmingCharacters(in: .whitespaces).lowercased() == "no-store" }) == true
        if !state.isSignedPreset || !noStore {
            storeDisk(image, state: state)
            storeMemory(cacheKey: state.cacheKey, image: image)
        }
        recordSuccess(image: image, http: http, state: state)
        return image
    }

    private func recordAndThrowTransportError(
        _ error: Error, state: ArtworkFetchState, cache: String?
    ) throws -> Never {
        if error is CancellationError || (error as? URLError)?.code == .cancelled {
            recordTransportFailure(
                URLError(.cancelled), state: state, status: nil, cache: cache)
            throw ArtworkImageError.cancelled
        }
        let urlError = error as? URLError ?? URLError(.unknown)
        recordTransportFailure(urlError, state: state, status: nil, cache: cache)
        throw ArtworkImageError.network(ArtworkDiagnostics.transportErrorCode(urlError))
    }

    private func recordAndThrowTooManyRedirects(state: ArtworkFetchState) throws -> Never {
        let urlError = URLError(.httpTooManyRedirects)
        recordTransportFailure(urlError, state: state, status: nil, cache: "miss")
        throw ArtworkImageError.network(ArtworkDiagnostics.transportErrorCode(urlError))
    }

    static func appendUnique(_ values: [String], to list: inout [String]) {
        for value in values where !list.contains(value) {
            list.append(value)
        }
    }
}

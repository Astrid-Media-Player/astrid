//
//  DownloadCapabilityModel.swift
//  Astrid
//
//  The acting profile's download capability for one session: a server, an
//  account and a profile. A change to any of them retires the model with the
//  session's other page caches and makes a new one, so an answer never outlives
//  the identity it was given to.
//

import Foundation

@MainActor
final class DownloadCapabilityModel {
    enum State: Equatable {
        /// Not read yet, or the session is over.
        case unknown
        case known(DownloadPolicy)
        /// The server does not serve the capability document.
        case unsupported
        case failed(LoadFailure)
    }

    private(set) var state: State = .unknown
    /// Called when a read or `retire()` changed the state.
    var onChange: ((State) -> Void)?

    private let reader: any DownloadCapabilityReading
    private let scope: @MainActor () async -> ProfileScope?
    private var readTask: Task<Void, Never>?
    private var needsAnotherRead = false
    private var isRetired = false

    init(reader: any DownloadCapabilityReading, scope: @escaping @MainActor () async -> ProfileScope?) {
        self.reader = reader
        self.scope = scope
    }

    /// Reads the capability again. A call during a read makes that read run
    /// once more, because the change that prompted it may be newer than the
    /// answer on its way; every caller waits for the last one.
    ///
    /// A failed read replaces an earlier "available": a permission that can no
    /// longer be confirmed is not offered.
    @discardableResult
    func refresh() async -> State {
        guard !isRetired else { return state }
        if let readTask {
            needsAnotherRead = true
            await readTask.value
            return state
        }
        let task = Task { await self.readUntilCurrent() }
        readTask = task
        await task.value
        return state
    }

    /// The settled answer: waits for a read in flight, and reads when there is
    /// no answer or the last read failed.
    func current() async -> State {
        if let readTask {
            await readTask.value
            return state
        }
        switch state {
        case .known, .unsupported: return state
        case .unknown, .failed: return await refresh()
        }
    }

    func eligibility(for subject: DownloadSubject) async -> DownloadEligibility {
        switch await current() {
        case .known(let policy): policy.eligibility(for: subject)
        case .unknown: .refused(.unknown, target: subject.target)
        case .unsupported: .refused(.unsupported, target: subject.target)
        case .failed: .refused(.error, target: subject.target)
        }
    }

    /// Ends the session: the answer is forgotten and a late one is dropped.
    func retire() {
        isRetired = true
        readTask?.cancel()
        readTask = nil
        apply(.unknown)
        onChange = nil
    }

    private func readUntilCurrent() async {
        repeat {
            needsAnotherRead = false
            let answer = await read()
            guard !isRetired else { return }
            if !needsAnotherRead { apply(answer) }
        } while needsAnotherRead
        readTask = nil
    }

    private func read() async -> State {
        guard let scope = await scope() else { return .failed(LoadFailure(kind: .signedOut)) }
        do {
            return .known(DownloadPolicy(capability: try await reader.downloadCapability(scope)))
        } catch SiloAPIError.problem(let problem) where problem.status == 404 || problem.status == 501 {
            return .unsupported
        } catch {
            return .failed(LoadFailure.describe(error))
        }
    }

    private func apply(_ next: State) {
        guard next != state else { return }
        state = next
        onChange?(next)
    }
}

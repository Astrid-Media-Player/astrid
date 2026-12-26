/// Pauses one simulated read until the test explicitly completes it, even
/// when the caller cancels the task while the read is outstanding.
actor SuspendedRead {
    private var reader: CheckedContinuation<Void, Never>?
    private var observer: CheckedContinuation<Void, Never>?

    func pause() async {
        await withCheckedContinuation { continuation in
            reader = continuation
            observer?.resume()
            observer = nil
        }
    }

    func waitForRead() async {
        if reader == nil {
            await withCheckedContinuation { observer = $0 }
        }
    }

    func release() {
        reader?.resume()
        reader = nil
    }
}

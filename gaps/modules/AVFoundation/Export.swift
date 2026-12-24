import AVFoundation

extension AVAssetExportSession {
    /// Writes a film to a file, as iOS 16 does it when it is asked in its own way.
    public func export(to url: URL, as fileType: AVFileType, isolation: isolated (any Actor)? = #isolation) async throws {
        outputURL = url
        outputFileType = fileType
        nonisolated(unsafe) let session = self
        await withTaskCancellationHandler { await session.export() } onCancel: { session.cancelExport() }
        if status != .completed { throw error ?? CancellationError() }
    }
}

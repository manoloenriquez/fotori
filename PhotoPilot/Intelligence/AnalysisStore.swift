import os
import Foundation

/// Owns `analysis.json` and `featureprints.bin` inside each session directory. Derived data:
/// a corrupt or stale file is dropped and rebuilt, never repaired by hand. Writes are atomic.
/// The session directory is `SessionStore`'s; if it is gone (session deleted) a write simply
/// fails and the failure is ignored by callers.
actor AnalysisStore {
    static let analysisFileName = "analysis.json"
    static let featurePrintsFileName = "featureprints.bin"

    nonisolated let sessionStore: SessionStore
    private var cache: [UUID: SessionAnalysis] = [:]
    private var featurePrints: [UUID: [UUID: [Float]]] = [:]

    init(sessionStore: SessionStore) {
        self.sessionStore = sessionStore
    }

    nonisolated func analysisURL(for sessionID: UUID) -> URL {
        sessionStore.directory(for: sessionID).appending(path: Self.analysisFileName)
    }

    nonisolated func featurePrintsURL(for sessionID: UUID) -> URL {
        sessionStore.directory(for: sessionID).appending(path: Self.featurePrintsFileName)
    }

    // MARK: Reads

    /// The sidecar for a session, reconciled against `photoIDs` (entries for photos that no
    /// longer exist are dropped, moments referencing them are invalidated). Missing file →
    /// a fresh, empty analysis.
    func analysis(for sessionID: UUID, photoIDs: Set<UUID>) -> SessionAnalysis {
        var analysis = cache[sessionID] ?? read(sessionID) ?? SessionAnalysis(sessionID: sessionID)
        let before = analysis.photos.count
        analysis.photos = analysis.photos.filter { photoIDs.contains($0.key) }
        if analysis.photos.count != before || analysis.moments.contains(where: { $0.photoIDs.contains { !photoIDs.contains($0) } }) {
            analysis.momentsVersion = nil
            analysis.picks = nil
            analysis.moments.removeAll()
        }
        analysis.userChosenPhotoIDs = analysis.userChosenPhotoIDs.intersection(photoIDs)
        cache[sessionID] = analysis
        return analysis
    }

    func cachedAnalysis(for sessionID: UUID) -> SessionAnalysis? {
        cache[sessionID]
    }

    private func read(_ sessionID: UUID) -> SessionAnalysis? {
        let url = analysisURL(for: sessionID)
        guard let data = try? Data(contentsOf: url) else { return nil }
        do {
            let analysis = try JSONDecoder().decode(SessionAnalysis.self, from: data)
            guard analysis.schemaVersion == AnalysisPipeline.schemaVersion, analysis.sessionID == sessionID else {
                Log.intelligence.notice("dropping analysis with schema \(analysis.schemaVersion) for \(sessionID.uuidString, privacy: .public)")
                try? FileManager.default.removeItem(at: url)
                try? FileManager.default.removeItem(at: featurePrintsURL(for: sessionID))
                return nil
            }
            return analysis
        } catch {
            Log.intelligence.error("analysis for \(sessionID.uuidString, privacy: .public) corrupt: \(error.localizedDescription, privacy: .public)")
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: featurePrintsURL(for: sessionID))
            return nil
        }
    }

    // MARK: Writes

    func save(_ analysis: SessionAnalysis) throws {
        var analysis = analysis
        analysis.updatedAt = .now
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(analysis)
        try data.write(to: analysisURL(for: analysis.sessionID), options: .atomic)
        cache[analysis.sessionID] = analysis
    }

    @discardableResult
    func update(_ sessionID: UUID, photoIDs: Set<UUID>, _ change: @Sendable (inout SessionAnalysis) throws -> Void) throws -> SessionAnalysis {
        var analysis = self.analysis(for: sessionID, photoIDs: photoIDs)
        try change(&analysis)
        try save(analysis)
        return analysis
    }

    /// Deletes the derived files so the session is analysed from scratch. The user's own
    /// choices are not derived data: they are carried into the fresh analysis.
    func reset(_ sessionID: UUID) {
        let chosen = (cache[sessionID] ?? read(sessionID))?.userChosenPhotoIDs ?? []
        cache[sessionID] = nil
        featurePrints[sessionID] = nil
        try? FileManager.default.removeItem(at: analysisURL(for: sessionID))
        try? FileManager.default.removeItem(at: featurePrintsURL(for: sessionID))
        if !chosen.isEmpty {
            var fresh = SessionAnalysis(sessionID: sessionID)
            fresh.userChosenPhotoIDs = chosen
            try? save(fresh)
        }
    }

    func forget(_ sessionID: UUID) {
        cache[sessionID] = nil
        featurePrints[sessionID] = nil
    }

    // MARK: Feature prints

    /// Feature prints live in a flat binary file: `[count][uuid16 + floatCount32 + floats…]…`.
    func featurePrints(for sessionID: UUID) -> [UUID: [Float]] {
        if let prints = featurePrints[sessionID] { return prints }
        let prints = Self.readFeaturePrints(at: featurePrintsURL(for: sessionID))
        featurePrints[sessionID] = prints
        return prints
    }

    func setFeaturePrint(_ print: [Float], for photoID: UUID, in sessionID: UUID) throws {
        var prints = featurePrints(for: sessionID)
        prints[photoID] = print
        featurePrints[sessionID] = prints
        try Self.writeFeaturePrints(prints, to: featurePrintsURL(for: sessionID))
    }

    /// Drops prints for photos that are gone; returns the surviving set.
    func pruneFeaturePrints(in sessionID: UUID, keeping photoIDs: Set<UUID>) throws -> [UUID: [Float]] {
        var prints = featurePrints(for: sessionID)
        let before = prints.count
        prints = prints.filter { photoIDs.contains($0.key) }
        if prints.count != before {
            featurePrints[sessionID] = prints
            try Self.writeFeaturePrints(prints, to: featurePrintsURL(for: sessionID))
        }
        return prints
    }

    nonisolated static func readFeaturePrints(at url: URL) -> [UUID: [Float]] {
        guard let data = try? Data(contentsOf: url), data.count >= 4 else { return [:] }
        var result: [UUID: [Float]] = [:]
        var offset = 0
        func readUInt32() -> UInt32? {
            guard offset + 4 <= data.count else { return nil }
            let value = data.subdata(in: offset..<(offset + 4)).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
            offset += 4
            return UInt32(littleEndian: value)
        }
        guard let count = readUInt32() else { return [:] }
        for _ in 0..<count {
            guard offset + 16 <= data.count else { break }
            let uuidBytes = data.subdata(in: offset..<(offset + 16))
            offset += 16
            let uuid = uuidBytes.withUnsafeBytes { UUID(uuid: $0.load(as: uuid_t.self)) }
            guard let floatCount = readUInt32(), offset + Int(floatCount) * 4 <= data.count else { break }
            let floats: [Float] = data.subdata(in: offset..<(offset + Int(floatCount) * 4)).withUnsafeBytes { buffer in
                (0..<Int(floatCount)).map { Float(bitPattern: UInt32(littleEndian: buffer.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self))) }
            }
            offset += Int(floatCount) * 4
            result[uuid] = floats
        }
        return result
    }

    nonisolated static func writeFeaturePrints(_ prints: [UUID: [Float]], to url: URL) throws {
        var data = Data()
        func append(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        append(UInt32(prints.count))
        for (uuid, floats) in prints {
            withUnsafeBytes(of: uuid.uuid) { data.append(contentsOf: $0) }
            append(UInt32(floats.count))
            for value in floats { append(value.bitPattern) }
        }
        try data.write(to: url, options: .atomic)
    }
}

nonisolated extension Log {
    static let intelligence = Logger(subsystem: subsystem, category: "intelligence")
}

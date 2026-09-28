#if DEBUG
import Foundation
import CoreGraphics

/// Manual evaluation harness (debug builds): runs the model stages against a folder of
/// labelled Moments and reports agreement, invalid-output rate and latency. Model output is
/// not deterministic, so this is a report, not a unit test. Layout of the eval folder:
///
/// ```
/// <root>/moments/<name>/{a.jpg, b.jpg, c.jpg, preferred.txt}   preferred.txt = "b"
/// <root>/queries.json   [{"query": "walking photos", "expected": ["<photo uuid>", …]}]
/// ```
nonisolated struct IntelligenceEval: Sendable {
    let client: any LanguageModelClient

    struct PicksReport: Sendable, CustomStringConvertible {
        var moments = 0, top1 = 0, top3 = 0, invalid = 0, failed = 0
        var totalSeconds = 0.0
        var description: String {
            guard moments > 0 else { return "No Moments evaluated." }
            return String(format: "Moments %d · top-1 %.0f%% · top-3 %.0f%% · invalid %d · failed %d · %.2f s/call",
                          moments, Double(top1) / Double(moments) * 100, Double(top3) / Double(moments) * 100, invalid, failed, totalSeconds / Double(max(1, moments)))
        }
    }

    func evaluatePicks(root: URL) async -> PicksReport {
        var report = PicksReport()
        let momentsDir = root.appending(path: "moments")
        let folders = ((try? FileManager.default.contentsOfDirectory(at: momentsDir, includingPropertiesForKeys: nil)) ?? []).sorted { $0.lastPathComponent < $1.lastPathComponent }
        for folder in folders {
            let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
                .filter { ["jpg", "jpeg", "heic", "png"].contains($0.pathExtension.lowercased()) }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
                .prefix(FoundationPrompts.candidateLabels.count)
            guard files.count >= 2,
                  let preferred = try? String(contentsOf: folder.appending(path: "preferred.txt"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else { continue }
            let labels = Array(FoundationPrompts.candidateLabels.prefix(files.count))
            let ids = files.map { _ in UUID() }
            var candidates: [LabeledImage] = []
            for (label, url) in zip(labels, files) {
                guard let image = VisionPhotoAnalyzer.decode(url: url, maxPixelSize: ModelEnhancer.attachmentPixelSize) else { break }
                candidates.append(LabeledImage(label: label, image: image))
            }
            guard candidates.count == files.count else { continue }
            report.moments += 1
            let start = ContinuousClock.now
            do {
                let raw = try await client.assessPicks(candidates)
                report.totalSeconds += Double((ContinuousClock.now - start).components.seconds) + Double((ContinuousClock.now - start).components.attoseconds) / 1e18
                guard let record = PickAssessmentValidator.validate(raw, labels: labels, photoIDs: ids, deterministic: ids, profile: "eval") else {
                    report.invalid += 1
                    continue
                }
                let preferredIndex = files.firstIndex { $0.deletingPathExtension().lastPathComponent.lowercased() == preferred } ?? -1
                guard preferredIndex >= 0 else { continue }
                let preferredID = ids[preferredIndex]
                if record.rankedPhotoIDs.first == preferredID { report.top1 += 1 }
                if record.rankedPhotoIDs.prefix(3).contains(preferredID) { report.top3 += 1 }
            } catch {
                report.failed += 1
            }
        }
        return report
    }

    struct SearchReport: Sendable, CustomStringConvertible {
        var queries = 0
        var precision = 0.0, recall = 0.0
        var unsupported: [String] = []
        var description: String {
            guard queries > 0 else { return "No queries evaluated." }
            return String(format: "Queries %d · precision %.0f%% · recall %.0f%%", queries, precision / Double(queries) * 100, recall / Double(queries) * 100)
                + (unsupported.isEmpty ? "" : " · unsupported: " + unsupported.joined(separator: ", "))
        }
    }

    /// `documents` is the live index; expected ids come from the eval file.
    func evaluateSearch(root: URL, documents: [SearchDocument], useModel: Bool) async -> SearchReport {
        struct Entry: Decodable { let query: String; let expected: [String] }
        var report = SearchReport()
        guard let data = try? Data(contentsOf: root.appending(path: "queries.json")),
              let entries = try? JSONDecoder().decode([Entry].self, from: data) else { return report }
        for entry in entries {
            let expected = Set(entry.expected.compactMap(UUID.init(uuidString:)))
            var intent = KeywordIntentParser.parse(entry.query)
            if useModel, let modelIntent = try? await client.interpretSearch(entry.query, today: .now) { intent = modelIntent }
            let got = Set(SearchExecutor.run(intent, over: documents).map(\.document.photoID))
            report.queries += 1
            if got.isEmpty { report.unsupported.append(entry.query); continue }
            let hits = Double(got.intersection(expected).count)
            report.precision += hits / Double(got.count)
            report.recall += expected.isEmpty ? 1 : hits / Double(expected.count)
        }
        return report
    }
}
#endif

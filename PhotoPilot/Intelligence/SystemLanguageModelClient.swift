import Foundation
import CoreGraphics
#if canImport(FoundationModels)
import FoundationModels

/// Foundation Models on device. Text tasks need iOS 26; image prompts need iOS 27 and a model
/// that reports the vision capability. One short session per request: the transcript never
/// grows, and a failure is contained to that request.
@available(iOS 26, *)
nonisolated final class SystemLanguageModelClient: LanguageModelClient {
    private let model = SystemLanguageModel.default

    var supportsImages: Bool {
        get async {
            if #available(iOS 27, *) { return model.isAvailable && model.capabilities.contains(.vision) }
            return false
        }
    }

    var profile: String {
        get async {
            if #available(iOS 27, *) { return model.variant.displayName }
            return "system-language-model"
        }
    }

    private var options: GenerationOptions {
        GenerationOptions(samplingMode: .greedy, temperature: 0, maximumResponseTokens: 300)
    }

    func assessPicks(_ candidates: [LabeledImage]) async throws -> RawPickAssessment {
        guard #available(iOS 27, *) else { throw LanguageModelClientError.imagesUnsupported }
        guard model.isAvailable else { throw LanguageModelClientError.unavailable }
        guard model.capabilities.contains(.vision) else { throw LanguageModelClientError.imagesUnsupported }
        let session = LanguageModelSession(model: model, instructions: FoundationPrompts.picksInstructions)
        let labels = candidates.map(\.label)
        let prompt = Prompt {
            FoundationPrompts.picksPrompt(labels: labels)
            candidates.map { Attachment($0.image).label($0.label) }
        }
        do {
            let response = try await session.respond(to: prompt, generating: PickVerdict.self, options: options)
            return RawPickAssessment(best: response.content.best, ranking: response.content.ranking,
                                     reasons: response.content.reasons.map { ($0.label, $0.reason) })
        } catch {
            throw LanguageModelClientError.generationFailed(String(describing: error))
        }
    }

    func describePhoto(_ image: CGImage) async throws -> RawSemanticDescription {
        guard #available(iOS 27, *) else { throw LanguageModelClientError.imagesUnsupported }
        guard model.isAvailable else { throw LanguageModelClientError.unavailable }
        guard model.capabilities.contains(.vision) else { throw LanguageModelClientError.imagesUnsupported }
        let session = LanguageModelSession(model: model, instructions: FoundationPrompts.photoMetadataInstructions)
        let prompt = Prompt {
            FoundationPrompts.photoMetadataPrompt
            Attachment(image)
        }
        do {
            let response = try await session.respond(to: prompt, generating: PhotoDescription.self, options: options)
            return RawSemanticDescription(tags: response.content.tags, description: response.content.description)
        } catch {
            throw LanguageModelClientError.generationFailed(String(describing: error))
        }
    }

    func interpretSearch(_ query: String, today: Date) async throws -> SearchIntent {
        guard model.isAvailable else { throw LanguageModelClientError.unavailable }
        let session = LanguageModelSession(model: model, instructions: FoundationPrompts.searchInstructions)
        let dateLine = "Today is \(today.formatted(date: .complete, time: .omitted))."
        do {
            let response = try await session.respond(to: "\(dateLine) Request: \(query)", generating: GeneratedSearchIntent.self, options: options)
            return response.content.intent(today: today)
        } catch {
            throw LanguageModelClientError.generationFailed(String(describing: error))
        }
    }
}

// MARK: Structured outputs

@available(iOS 26, *)
@Generable(description: "Which of the labelled photos are the strongest photographs")
nonisolated struct PickVerdict {
    @Guide(description: "The label of the strongest photo, one of the given letters")
    var best: String
    @Guide(description: "All given labels ordered from strongest to weakest, each exactly once")
    var ranking: [String]
    @Guide(description: "One reason per label", .count(1...4))
    var reasons: [LabeledReason]
}

@available(iOS 26, *)
@Generable
nonisolated struct LabeledReason {
    @Guide(description: "A photo label")
    var label: String
    @Guide(description: "Why this photo ranks where it does", .anyOf(["sharper", "eyesOpen", "cleanerFraming", "fullPoseVisible", "lessMotionBlur", "betterExposure", "mostDistinctPose", "subjectUnobstructed", "moreNaturalMoment"]))
    var reason: String
}

@available(iOS 26, *)
@Generable(description: "A short factual description of a photo for search")
nonisolated struct PhotoDescription {
    @Guide(description: "Under 120 characters, factual, no judgement of appearance")
    var description: String
    @Guide(description: "Tags from the fixed list that clearly apply", .element(.anyOf(["walking", "standing", "seated", "jumping", "lyingDown", "lookingAtCamera", "backToCamera", "profile", "smiling", "armsRaised", "holdingObject", "mirrorSelfie", "indoors", "outdoors", "beach", "city", "nature", "restaurant", "home", "daylight", "night", "goldenHour"])))
    var tags: [String]
}

@available(iOS 26, *)
@Generable(description: "A structured filter over the user's photo library")
nonisolated struct GeneratedSearchIntent {
    @Guide(description: "Words from a session or shoot title the user named, or empty")
    var sessionTitle: String
    @Guide(description: "true when the user asks for favorites")
    var favoritesOnly: Bool
    @Guide(description: "true when the user asks for rejected or deleted photos")
    var rejectedOnly: Bool
    @Guide(description: "Lens like 0.5x, 1x, 2x, 3x, 5x, or empty")
    var lens: String
    @Guide(description: "front, back, or empty")
    var cameraSide: String
    @Guide(description: "one, two, several, or empty")
    var personCount: String
    @Guide(description: "closeUp, halfBody, fullBody, wide, or empty")
    var framing: String
    @Guide(description: "Pose or scene tags from the fixed list that the request asks for", .element(.anyOf(["walking", "standing", "seated", "jumping", "lyingDown", "lookingAtCamera", "backToCamera", "profile", "smiling", "armsRaised", "holdingObject", "mirrorSelfie", "indoors", "outdoors", "beach", "city", "nature", "restaurant", "home", "daylight", "night", "goldenHour"])))
    var tags: [String]
    @Guide(description: "Other scene words to match, e.g. park, dog, car; empty when none")
    var sceneWords: [String]
    @Guide(description: "Start of the requested date range as YYYY-MM-DD, or empty")
    var fromDate: String
    @Guide(description: "End of the requested date range as YYYY-MM-DD, or empty")
    var toDate: String
    @Guide(description: "true when the user asks for the sharpest or best photos")
    var sharpestFirst: Bool

    func intent(today: Date) -> SearchIntent {
        var intent = SearchIntent()
        intent.sessionTitle = sessionTitle.isEmpty ? nil : sessionTitle
        intent.favoritesOnly = favoritesOnly
        intent.rejectedOnly = rejectedOnly
        intent.lens = SearchIntent.normalizeLens(lens)
        intent.cameraSide = CameraPosition(rawValue: cameraSide.lowercased())
        intent.personCount = SearchIntent.PersonCount(rawValue: personCount.lowercased())
        intent.framing = FramingCategory(rawValue: framing)
        intent.tags = tags.compactMap(SemanticTag.init(rawValue:))
        intent.sceneWords = sceneWords.map { $0.lowercased() }.filter { !$0.isEmpty }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = .current
        if let from = formatter.date(from: fromDate) {
            let to = formatter.date(from: toDate) ?? from
            intent.dateRange = SearchIntent.DateRange(from: Calendar.current.startOfDay(for: from), to: Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: to))!)
        }
        intent.sharpestFirst = sharpestFirst
        return intent
    }
}
#endif

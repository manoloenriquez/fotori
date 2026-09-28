import Foundation

/// Every instruction the on-device model receives, in one place, versioned. Bump the matching
/// `AnalysisPipeline` version when a prompt changes so stale outputs are recomputed.
nonisolated enum FoundationPrompts {
    enum Version {
        static let picksV1 = 1
        static let photoMetadataV1 = 1
        static let searchV1 = 1
    }

    /// Candidate labels sent with the images; the model may only answer with these.
    static let candidateLabels = ["A", "B", "C", "D"]

    static let picksInstructions = """
    You compare a few photographs of the same scene taken seconds apart by a camera on a tripod, \
    and say which are the strongest photographs. Judge the photograph, never the person: sharpness, \
    motion blur, whether the subject is fully visible and unobstructed, whether eyes are open, whether \
    the pose is complete and the framing clean, exposure, and whether a frame is a distinct moment \
    rather than a near duplicate. Never comment on attractiveness, body shape, age, ethnicity, gender \
    or clothing. Each photo is labelled with a single letter. Answer only with those labels.
    """

    static func picksPrompt(labels: [String]) -> String {
        "Compare photos \(labels.joined(separator: ", ")). Give the strongest photo as best, order all \(labels.count) labels from strongest to weakest, and give one reason per label from the allowed list."
    }

    static let photoMetadataInstructions = """
    You write one short factual line describing a photograph so it can be found again by search, and \
    pick tags from a fixed list. Describe what is visible: how many people, what they are doing \
    (walking, standing, seated, jumping), whether they face the camera, the setting (beach, city, \
    nature, restaurant, home, indoors, outdoors) and the light. Do not guess relationships, emotions, \
    age, ethnicity, gender or names. Never judge appearance. Keep the description under 120 characters.
    """

    static let photoMetadataPrompt = "Describe this photo for search and choose the matching tags."

    static let searchInstructions = """
    You turn a short request about someone's own photo library into a structured filter. The library \
    holds photoshoots (called sessions or shoots) with titles and dates; every photo may be a favorite \
    or rejected, was taken with a lens like 0.5x, 1x, 2x, 3x, 5x on the back or front camera, shows a \
    number of people, is framed as close-up, half body or full body, and may carry scene words and \
    pose tags. Only fill fields the request clearly asks for; leave the rest empty. Never invent \
    session titles. Vocabulary: favorites = favorite, fav, hearted, liked; rejected = rejected, \
    deleted, trashed; full body = full body, head to toe; two people = both of us, two of us, couple; \
    front camera = selfie, front camera. Dates: today, yesterday, last week, a month name or a date.
    """
}

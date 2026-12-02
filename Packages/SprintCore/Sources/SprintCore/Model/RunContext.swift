import Foundation

// What was true around a run that the camera cannot see.
//
// Charlie Francis's training diaries give the start position on every line
// of times, and he would not read a time without knowing how the athlete
// looked producing it. So each run can carry how it was started, what it was
// run on and in, the wind, the one cue the athlete was given, how it felt,
// and a note. All of it is optional: nothing here is needed to time a run.

public enum StartType: String, Sendable, Codable, Hashable, CaseIterable {
    case standing
    case threePoint
    case fourPoint
    case blocks

    public var title: String {
        switch self {
        case .standing: return "Standing"
        case .threePoint: return "Three-point"
        case .fourPoint: return "Crouch, no blocks"
        case .blocks: return "Blocks"
        }
    }
}

public enum RunSurface: String, Sendable, Codable, Hashable, CaseIterable {
    case track
    case grass
    case turf
    case indoor

    public var title: String {
        switch self {
        case .track: return "Track"
        case .grass: return "Grass"
        case .turf: return "Artificial turf"
        case .indoor: return "Indoor floor"
        }
    }
}

public enum Footwear: String, Sendable, Codable, Hashable, CaseIterable {
    case spikes
    case flats
    case boots

    public var title: String {
        switch self {
        case .spikes: return "Spikes"
        case .flats: return "Flats"
        case .boots: return "Boots"
        }
    }
}

public enum Wind: String, Sendable, Codable, Hashable, CaseIterable {
    case still
    case tail
    case head
    case cross

    public var title: String {
        switch self {
        case .still: return "Still or indoors"
        case .tail: return "Tailwind"
        case .head: return "Headwind"
        case .cross: return "Crosswind"
        }
    }
}

/// How the run felt to the athlete, asked straight after it. Three answers,
/// so it takes one tap at the trackside.
public enum RunFeel: String, Sendable, Codable, Hashable, CaseIterable {
    case smooth
    case normal
    case forced

    public var title: String {
        switch self {
        case .smooth: return "Smooth"
        case .normal: return "Normal"
        case .forced: return "Forced"
        }
    }
}

/// The conditions that decide whether two times can be compared.
public struct RunConditions: Sendable, Hashable, Codable {
    public var start: StartType?
    public var surface: RunSurface?
    public var footwear: Footwear?
    public var wind: Wind?

    public init(
        start: StartType? = nil,
        surface: RunSurface? = nil,
        footwear: Footwear? = nil,
        wind: Wind? = nil
    ) {
        self.start = start
        self.surface = surface
        self.footwear = footwear
        self.wind = wind
    }

    /// True when nothing has been recorded.
    public var isEmpty: Bool {
        start == nil && surface == nil && footwear == nil && wind == nil
    }

    /// A tailwind time is faster than the athlete ran. As with wind-assisted
    /// marks in competition, it cannot stand as the best for other runs.
    public var isWindAided: Bool {
        wind == .tail
    }

    /// Like with like: the same start, surface and footwear. A condition
    /// that was not recorded on either run is not held against the pair, so
    /// runs saved before this was recorded stay comparable.
    public func isComparable(with other: RunConditions) -> Bool {
        Self.agree(start, other.start)
            && Self.agree(surface, other.surface)
            && Self.agree(footwear, other.footwear)
    }

    /// Whether a run in `candidate` conditions can be the best that a run in
    /// these conditions is measured against.
    public func acceptsAsBest(_ candidate: RunConditions) -> Bool {
        guard isComparable(with: candidate) else {
            return false
        }
        // A tailwind run only counts for another tailwind run.
        return !candidate.isWindAided || isWindAided
    }

    /// One line for a list row or a report, recorded items only.
    public var summary: String {
        [start?.title, surface?.title, footwear?.title, wind?.title]
            .compactMap { $0 }
            .joined(separator: ", ")
    }

    private static func agree<T: Equatable>(_ a: T?, _ b: T?) -> Bool {
        guard let a, let b else {
            return true
        }
        return a == b
    }
}

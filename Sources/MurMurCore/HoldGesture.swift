import Foundation

/// Decides what the dictation key means.
///
/// Hold it to talk and let go to finish. Tap it twice to talk hands-free, then tap once to finish.
/// Recording starts on the first press either way, so the first word is never lost.
public struct HoldGesture: Sendable {
    public enum Action: Equatable, Sendable { case start, finish, cancel, lock }

    public enum Phase: Equatable, Sendable {
        case idle
        case holding(since: TimeInterval)
        /// Let go quickly. Still recording, in case a second tap follows.
        case tapped(at: TimeInterval)
        case locked
    }

    public static let tapLimit: TimeInterval = 0.25
    public static let secondTapLimit: TimeInterval = 0.35
    /// Another key this soon after means the dictation key was part of a shortcut or an accent.
    public static let chordLimit: TimeInterval = 0.6

    public private(set) var phase: Phase = .idle

    public init() {}

    public mutating func keyDown(at time: TimeInterval) -> Action? {
        switch phase {
        case .idle:
            phase = .holding(since: time)
            return .start
        case .tapped:
            phase = .locked
            return .lock
        case .locked:
            phase = .idle
            return .finish
        case .holding:
            return nil
        }
    }

    public mutating func keyUp(at time: TimeInterval) -> Action? {
        guard case .holding(let since) = phase else { return nil }
        if time - since < Self.tapLimit {
            phase = .tapped(at: time)
            return nil
        }
        phase = .idle
        return .finish
    }

    public mutating func otherKey(at time: TimeInterval) -> Action? {
        switch phase {
        case .holding(let since) where time - since < Self.chordLimit: return cancel()
        case .tapped: return cancel()
        default: return nil
        }
    }

    /// Call when `secondTapLimit` has passed since a tap.
    public mutating func expire(at time: TimeInterval) -> Action? {
        guard case .tapped(let at) = phase, time - at >= Self.secondTapLimit else { return nil }
        return cancel()
    }

    public mutating func cancel() -> Action? {
        guard phase != .idle else { return nil }
        phase = .idle
        return .cancel
    }

    /// Starts or finishes hands-free dictation from a menu or a click.
    public mutating func toggle() -> Action {
        if phase == .idle {
            phase = .locked
            return .start
        }
        phase = .idle
        return .finish
    }
}

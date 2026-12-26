import Foundation

/// What the person chose for one maker's agent.
public struct MakerSettings: Codable, Equatable, Sendable {
    /// Off: Lanes doesn't show it, or start its program.
    public var on: Bool
    /// What new conversations start with; nil: what the program starts with by itself.
    public var model: String?
    public var effort: String?
    public var mode: String?
    /// A program the person picked. Nil means "find it".
    public var path: String?

    public init(on: Bool = true, model: String? = nil, effort: String? = nil, mode: String? = nil, path: String? = nil) {
        (self.on, self.model, self.effort, self.mode, self.path) = (on, model, effort, mode, path)
    }
}

extension Preferences {
    public subscript(maker: Maker) -> MakerSettings {
        get { makers[maker.rawValue] ?? MakerSettings() }
        set { makers[maker.rawValue] = newValue == MakerSettings() ? nil : newValue }
    }
}

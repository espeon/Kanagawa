import SwiftUI

public enum KanagawaSprings {
    /// Critically damped spring for state changes (art scale, scrubber expansion, lyrics focus).
    public static let state: Animation = .spring(duration: 0.35, bounce: 0.0)

    /// Slightly under-damped spring for momentum-driven releases (flick dismiss, boundary snap).
    public static let momentum: Animation = .spring(duration: 0.35, bounce: 0.2)
}

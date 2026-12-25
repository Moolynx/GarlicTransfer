import Foundation

/// Tick box rules for grouped saves. A parent only covers the saves below it
/// that can be chosen, so a queued or oversized save never blocks "all".
public enum SaveTicks {
    public enum State:Equatable,Sendable {case unavailable,off,partial,on}

    public static func state(_ ids:Set<UUID>,ticked:Set<UUID>,available:Set<UUID>)->State {
        let choices=ids.intersection(available)
        guard !choices.isEmpty else{return .unavailable}
        let count=choices.intersection(ticked).count
        if count==0 {return .off}
        return count==choices.count ? .on : .partial
    }
    /// A partly ticked parent fills up first; a full one clears.
    public static func toggled(_ ids:Set<UUID>,ticked:Set<UUID>,available:Set<UUID>)->Set<UUID> {
        let choices=ids.intersection(available)
        guard !choices.isEmpty else{return ticked}
        return choices.isSubset(of:ticked) ? ticked.subtracting(choices) : ticked.union(choices)
    }
}

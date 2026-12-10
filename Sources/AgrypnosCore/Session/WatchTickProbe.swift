import Foundation

/// When the 5s tick may walk pmset / battery / ps / session trees.
/// No watt numbers — only skip work the watch cannot use.
public enum WatchTickProbe: Equatable, Sendable {
    /// Watch off. Auto-off and Agents settle cannot fire. Kernel leftover is separate.
    case none
    /// Armed, or Auto-on watching. Safety, kernel hold, and local busy signals. Every armed mode
    /// walks them so busy seen this arm still counts after a switch to Agents.
    case safetyAndAgents

    /// Off-watch leftover `SleepDisabled` check. 5s tick × this many idle polls.
    public static let leftoverKernelIdleTicks = 12
    public static var leftoverKernelInterval: TimeInterval {
        TimeInterval(leftoverKernelIdleTicks) * 5
    }

    /// Leftover clear must not run while idle-after-wait still holds SleepDisabled.
    public static func leftoverReconcileDue(idleTicks: Int, holdingForIdlePost: Bool) -> Bool {
        !holdingForIdlePost && idleTicks >= leftoverKernelIdleTicks
    }

    public var probesSafety: Bool { self != .none }
    public var probesKernelHold: Bool { self != .none }
    public var probesAgents: Bool { self == .safetyAndAgents }

    /// `autoArmWatching`: Auto-on needs safety + busy signals while Keep awake is off.
    public static func needed(engaged: Bool, autoArmWatching: Bool = false) -> WatchTickProbe {
        engaged || autoArmWatching ? .safetyAndAgents : .none
    }
}

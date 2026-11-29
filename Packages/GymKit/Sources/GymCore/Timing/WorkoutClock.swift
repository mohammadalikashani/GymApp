import Foundation
import GymDomain
#if canImport(Darwin)
import Darwin
#endif

/// Source of "now". Injected everywhere so timer logic is testable with a fake clock.
public protocol WorkoutClock: Sendable {
    func now() -> EventTimestamp
}

/// Real clock: wall time + boot identifier + monotonic time that keeps counting while the device sleeps.
public struct SystemWorkoutClock: WorkoutClock {
    public init() {}

    public func now() -> EventTimestamp {
        EventTimestamp(wall: Date(), bootID: Self.bootID, uptime: Self.continuousUptime())
    }

    /// Changes on every reboot. Derived from kern.boottime.
    public static let bootID: String? = {
        #if canImport(Darwin)
        var tv = timeval()
        var size = MemoryLayout<timeval>.stride
        var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        guard sysctl(&mib, 2, &tv, &size, nil, 0) == 0 else { return nil }
        return "\(tv.tv_sec).\(tv.tv_usec)"
        #else
        return nil
        #endif
    }()

    /// Seconds since boot, including time asleep (mach_continuous_time).
    public static func continuousUptime() -> TimeInterval {
        #if canImport(Darwin)
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        let ticks = mach_continuous_time()
        let nanos = Double(ticks) * Double(info.numer) / Double(info.denom)
        return nanos / 1_000_000_000
        #else
        return ProcessInfo.processInfo.systemUptime
        #endif
    }
}

/// Deterministic clock for tests and previews.
public final class ManualClock: WorkoutClock, @unchecked Sendable {
    private let lock = NSLock()
    private var current: EventTimestamp

    public init(start: Date = Date(timeIntervalSince1970: 1_800_000_000), bootID: String = "boot-1") {
        current = EventTimestamp(wall: start, bootID: bootID, uptime: 1_000)
    }

    public func now() -> EventTimestamp {
        lock.lock(); defer { lock.unlock() }
        return current
    }

    /// Moves both wall and monotonic time forward.
    public func advance(_ seconds: TimeInterval) {
        lock.lock(); defer { lock.unlock() }
        current.wall += seconds
        current.uptime = (current.uptime ?? 0) + seconds
    }

    /// Simulates the user changing the wall clock without time actually passing.
    public func shiftWallClock(_ seconds: TimeInterval) {
        lock.lock(); defer { lock.unlock() }
        current.wall += seconds
    }

    /// Simulates a reboot after `downtime` seconds: new boot ID, uptime restarts.
    public func reboot(downtime: TimeInterval, newBootID: String) {
        lock.lock(); defer { lock.unlock() }
        current.wall += downtime
        current.bootID = newBootID
        current.uptime = 5
    }
}

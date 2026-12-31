import Darwin
import Foundation
import IOKit
import SpannerCore

/// GPU time by app, from the `AppUsage` counters each graphics connection
/// publishes in the IO registry on Apple silicon. Unprivileged and about
/// 2 ms per read, but undocumented: when the keys are missing the ranking
/// is empty and the page leaves the list out. Used from one task at a time.
nonisolated final class GraphicsReader: @unchecked Sendable {
    private let identifier = ProcessIdentifier()
    private nonisolated(unsafe) var tracker = GraphicsTracker()
    private let accelerator: io_object_t

    nonisolated init() {
        accelerator = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"))
    }

    deinit {
        if accelerator != 0 { IOObjectRelease(accelerator) }
    }

    nonisolated func resetBaseline() {
        tracker.reset()
    }

    /// The apps that used the GPU since the last read; nil on the first read
    /// and when nothing can be read.
    nonisolated func read(limit: Int) -> [GraphicsUsage]? {
        var iterator: io_iterator_t = 0
        guard accelerator != 0,
              IORegistryEntryGetChildIterator(accelerator, kIOServicePlane, &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }

        var samples: [GraphicsSample] = []
        while case let connection = IOIteratorNext(iterator), connection != 0 {
            defer { IOObjectRelease(connection) }
            guard let usage = Self.property("AppUsage", of: connection) as? [[String: Any]], !usage.isEmpty,
                  let creator = Self.property("IOUserClientCreator", of: connection) as? String,
                  let owner = Self.owner(creator) else { continue }
            var id: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(connection, &id) == KERN_SUCCESS else { continue }
            let time = usage.reduce(UInt64(0)) { $0 &+ (($1["accumulatedGPUTime"] as? NSNumber)?.uint64Value ?? 0) }
            let identity = identity(of: owner)
            samples.append(GraphicsSample(id: id, gpuTime: time, groupKey: identity.key, name: identity.name))
        }
        identifier.endPass()
        return tracker.update(samples, at: ProcessInfo.processInfo.systemUptime, limit: limit)
    }

    /// WindowServer draws every window on screen, so it is named for what it
    /// does rather than by a process name few people know.
    private nonisolated func identity(of owner: (pid: pid_t, name: String)) -> ProcessIdentifier.Identity {
        if owner.name == "WindowServer" { return .init(key: "WindowServer", name: "Windows and desktop") }
        return identifier.identity(of: owner.pid, startTime: 0)
    }

    /// "pid 603, WindowServer" → (603, "WindowServer").
    private nonisolated static func owner(_ creator: String) -> (pid: pid_t, name: String)? {
        let parts = creator.split(separator: ",", maxSplits: 1)
        guard parts.count == 2, parts[0].hasPrefix("pid "), let pid = pid_t(parts[0].dropFirst(4)) else { return nil }
        return (pid, parts[1].trimmingCharacters(in: .whitespaces))
    }

    private nonisolated static func property(_ key: String, of entry: io_registry_entry_t) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
}

import Foundation

/// What the System page says before it shows any numbers: how the Mac is
/// doing, in the words a person would use.
public enum SystemVerdict: Equatable, Sendable {
    case idle, smooth, busy, graphicsBusy
    case storageLow, memoryTight, memoryCritical
    case hot, veryHot

    /// The readings a verdict is based on. Loads are averages over several
    /// seconds, so one spike doesn't change the headline.
    public struct Conditions: Equatable, Sendable {
        public enum Heat: Equatable, Sendable { case normal, serious, critical }

        public var processor: Double
        public var graphics: Double
        public var memoryPressure: MemoryPressure
        public var heat: Heat
        public var startupVolume: VolumeUsage?

        public init(processor: Double, graphics: Double, memoryPressure: MemoryPressure, heat: Heat,
                    startupVolume: VolumeUsage?) {
            self.processor = processor
            self.graphics = graphics
            self.memoryPressure = memoryPressure
            self.heat = heat
            self.startupVolume = startupVolume
        }
    }

    public enum Severity: Equatable, Sendable { case good, working, warning, critical }

    /// Trouble a person can feel or act on comes first (heat, memory,
    /// storage), then work in progress. A busy processor isn't trouble.
    ///
    /// `previous` adds hysteresis: a load has to fall well below the level
    /// that raised a verdict before the headline moves on.
    public init(_ now: Conditions, previous: SystemVerdict? = nil) {
        func isAbove(_ value: Double, _ level: Double, holding verdict: SystemVerdict) -> Bool {
            value >= (previous == verdict ? level - 0.15 : level)
        }
        if now.heat == .critical {
            self = .veryHot
        } else if now.memoryPressure == .critical {
            self = .memoryCritical
        } else if now.heat == .serious {
            self = .hot
        } else if now.memoryPressure == .warning {
            self = .memoryTight
        } else if let volume = now.startupVolume, Self.isAlmostFull(volume) {
            self = .storageLow
        } else if isAbove(now.processor, 0.65, holding: .busy) {
            self = .busy
        } else if isAbove(now.graphics, 0.7, holding: .graphicsBusy) {
            self = .graphicsBusy
        } else if now.processor < (previous == .idle ? 0.07 : 0.04) {
            self = .idle
        } else {
            self = .smooth
        }
    }

    /// Under 5% free, or 20 GB on a large drive: macOS needs room for swap
    /// and updates long before a drive is truly full.
    public static func isAlmostFull(_ volume: VolumeUsage) -> Bool {
        volume.total > 0 && Double(volume.available) < min(Double(volume.total) * 0.05, 20_000_000_000)
    }

    public var severity: Severity {
        switch self {
        case .idle, .smooth: .good
        case .busy, .graphicsBusy: .working
        case .storageLow, .memoryTight, .hot: .warning
        case .memoryCritical, .veryHot: .critical
        }
    }

    public var title: String {
        switch self {
        case .idle: "Mostly idle"
        case .smooth: "Running smoothly"
        case .busy: "Working hard"
        case .graphicsBusy: "Graphics are working hard"
        case .storageLow: "Storage is almost full"
        case .memoryTight: "Memory is running low"
        case .memoryCritical: "Almost out of memory"
        case .hot: "Running hot"
        case .veryHot: "Running very hot"
        }
    }

    /// One sentence under the title that names what is behind it. `cores`
    /// turns an app's CPU (a fraction of one core) into a share of the whole
    /// processor, the unit the rest of the page uses.
    public func detail(processes: ProcessRanking?, graphics: [GraphicsUsage]?, startupVolume: VolumeUsage?,
                       cores: Int) -> String {
        switch self {
        case .idle:
            return "Nothing is using much of the processor."
        case .smooth, .busy:
            guard let top = processes?.byCPU?.first else { return "Finding the busiest app…" }
            let share = top.cpu / Double(max(1, cores))
            // Below this no single app explains the load, so none is named.
            guard share >= (self == .busy ? 0.15 : 0.01) else {
                return self == .busy ? "Many small tasks are sharing the processor."
                    : "No single app is using much of the processor."
            }
            // Background tasks are often macOS's own and named for engineers,
            // so say what kind of thing the name is.
            guard top.isApp else {
                return "Background task “\(top.name)” is using \(SpannerFormat.percent(share)) of the processor."
            }
            return self == .busy ? "\(top.name) is using \(SpannerFormat.percent(share)) of the processor."
                : "\(top.name) is the busiest app, at \(SpannerFormat.percent(share)) of the processor."
        case .graphicsBusy:
            guard let top = graphics?.first else { return "Games, video and 3D apps use graphics the most." }
            return "\(top.name) is using \(SpannerFormat.percent(top.share)) of the graphics processor."
        case .memoryTight, .memoryCritical:
            guard let top = processes?.byMemory.first else { return "Quit apps you aren't using to free some up." }
            return "\(top.name) is using the most, \(SpannerFormat.memory(top.memory)). Quit apps you aren't using to free some up."
        case .storageLow:
            guard let volume = startupVolume else { return "macOS needs free space to work well." }
            return "\(SpannerFormat.bytes(volume.available)) left on \(volume.name). macOS needs free space to work well."
        case .hot, .veryHot:
            return "macOS has slowed the processor to help this Mac cool down."
        }
    }
}

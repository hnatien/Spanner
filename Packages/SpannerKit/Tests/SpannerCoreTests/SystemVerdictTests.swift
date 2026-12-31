import Foundation
import Testing
@testable import SpannerCore

@Suite("System verdict")
struct SystemVerdictTests {
    private func volume(total: UInt64, available: UInt64) -> VolumeUsage {
        VolumeUsage(id: "1", name: "Macintosh HD", isStartup: true, isInternal: true, total: total, available: available)
    }

    private func conditions(processor: Double = 0.1, graphics: Double = 0, pressure: MemoryPressure = .normal,
                            heat: SystemVerdict.Conditions.Heat = .normal,
                            volume: VolumeUsage? = nil) -> SystemVerdict.Conditions {
        .init(processor: processor, graphics: graphics, memoryPressure: pressure, heat: heat, startupVolume: volume)
    }

    @Test func loadPicksTheHeadline() {
        #expect(SystemVerdict(conditions(processor: 0.01)) == .idle)
        #expect(SystemVerdict(conditions(processor: 0.3)) == .smooth)
        #expect(SystemVerdict(conditions(processor: 0.9)) == .busy)
        #expect(SystemVerdict(conditions(processor: 0.2, graphics: 0.9)) == .graphicsBusy)
    }

    @Test func troubleOutranksWork() {
        #expect(SystemVerdict(conditions(processor: 1, pressure: .warning)) == .memoryTight)
        #expect(SystemVerdict(conditions(pressure: .warning, heat: .serious)) == .hot)
        #expect(SystemVerdict(conditions(pressure: .critical, heat: .serious)) == .memoryCritical)
        #expect(SystemVerdict(conditions(pressure: .critical, heat: .critical)) == .veryHot)
        #expect(SystemVerdict(conditions(processor: 1, volume: volume(total: 245_000_000_000, available: 5_000_000_000)))
            == .storageLow)
    }

    @Test func busyHoldsUntilTheLoadFallsWellBelowTheLevel() {
        #expect(SystemVerdict(conditions(processor: 0.55)) == .smooth)
        #expect(SystemVerdict(conditions(processor: 0.55), previous: .busy) == .busy)
        #expect(SystemVerdict(conditions(processor: 0.45), previous: .busy) == .smooth)
        #expect(SystemVerdict(conditions(processor: 0.05), previous: .idle) == .idle)
        #expect(SystemVerdict(conditions(processor: 0.05), previous: .smooth) == .smooth)
    }

    @Test func largeDrivesArentFullAtFivePercent() {
        #expect(!SystemVerdict.isAlmostFull(volume(total: 8_000_000_000_000, available: 300_000_000_000)))
        #expect(SystemVerdict.isAlmostFull(volume(total: 8_000_000_000_000, available: 15_000_000_000)))
        #expect(!SystemVerdict.isAlmostFull(volume(total: 245_000_000_000, available: 57_000_000_000)))
        #expect(!SystemVerdict.isAlmostFull(volume(total: 0, available: 0)))
    }

    @Test func detailNamesTheAppAsAShareOfTheWholeProcessor() {
        let ranking = ProcessRanking(byCPU: [ProcessUsage(groupKey: "/Xcode.app", name: "Xcode", cpu: 6.1, memory: 0)],
                                     byMemory: [ProcessUsage(groupKey: "/Xcode.app", name: "Xcode", cpu: 0,
                                                             memory: 4 * 1_073_741_824)])
        func detail(_ verdict: SystemVerdict, _ ranking: ProcessRanking?) -> String {
            verdict.detail(processes: ranking, graphics: nil, startupVolume: nil, cores: 10)
        }
        #expect(detail(.busy, ranking) == "Xcode is using 61% of the processor.")
        #expect(detail(.memoryTight, ranking).hasPrefix("Xcode is using the most, 4.0 GB."))
        #expect(detail(.busy, nil) == "Finding the busiest app…")
        let quiet = ProcessRanking(byCPU: [ProcessUsage(groupKey: "a", name: "a", cpu: 0.05, memory: 0)], byMemory: [])
        #expect(detail(.busy, quiet) == "Many small tasks are sharing the processor.")
        let daemon = ProcessRanking(byCPU: [ProcessUsage(groupKey: "/usr/libexec/duetexpertd", name: "duetexpertd",
                                                         cpu: 0.9, memory: 0)], byMemory: [])
        #expect(detail(.smooth, daemon) == "Background task “duetexpertd” is using 9% of the processor.")
        #expect(detail(.smooth, quiet) == "No single app is using much of the processor.")
    }

    @Test func detailFallsBackWhenNothingIsKnown() {
        for verdict in [SystemVerdict.idle, .smooth, .busy, .graphicsBusy, .storageLow, .memoryTight,
                        .memoryCritical, .hot, .veryHot] {
            #expect(!verdict.detail(processes: nil, graphics: nil, startupVolume: nil, cores: 0).isEmpty)
        }
    }
}

@Suite("System page data")
struct SystemPageDataTests {
    @Test func gapsKeepTimeMovingWithoutValues() {
        var history = MetricHistory(capacity: 5)
        history.append(0.2)
        history.appendGap(2)
        history.append(0.4)
        #expect(history.samples.map(\.id) == [0, 1, 2, 3])
        #expect(history.samples.map(\.isGap) == [false, true, true, false])
        #expect(history.last == 0.4)
        let copy = history
        #expect(copy == history)
        history.appendGap(500)
        #expect(history.count == 5)
        #expect(history.appendedCount == 9)
        history.appendGap(-1)
        #expect(history.appendedCount == 9)
    }

    @Test func recentAverageNeedsEveryValue() {
        var history = MetricHistory(capacity: 4)
        history.append(0.2)
        #expect(history.recentAverage(2) == nil)
        history.append(0.4)
        #expect(abs((history.recentAverage(2) ?? 0) - 0.3) < 1e-9)
        history.appendGap(1)
        #expect(history.recentAverage(2) == nil)
        #expect(history.recentAverage(0) == nil)
    }

    @Test func rateScaleIsARoundNumberAboveThePeak() {
        #expect(SpannerFormat.rateScale(peak: 0) == 100_000)
        #expect(SpannerFormat.rateScale(peak: 130_000) == 200_000)
        #expect(SpannerFormat.rateScale(peak: 2_300_000) == 5_000_000)
        #expect(SpannerFormat.rateScale(peak: 7_000_000) == 10_000_000)
        #expect(SpannerFormat.rateScale(peak: 1_000_000) == 1_000_000)
        #expect(SpannerFormat.rateScale(peak: .nan) == 100_000)
    }

    @Test func sharesKeepADecimalWhileTheyAreSmall() {
        #expect(SpannerFormat.share(0.004) == "0.4%")
        #expect(SpannerFormat.share(0.0994) == "9.9%")
        #expect(SpannerFormat.share(0.0996) == "10%")
        #expect(SpannerFormat.share(1.4) == "100%")
        #expect(SpannerFormat.share(.nan) == "0.0%")
        #expect(SpannerFormat.wholeMemory(17_179_869_184) == "16 GB")
        #expect(SpannerFormat.memory(12_562_779_341, of: 17_179_869_184) == "11.7 of 16 GB")
        #expect(SpannerFormat.memory(943_718_400, of: 17_179_869_184) == "900 MB of 16 GB")
    }

    @Test func modelNamesSplitLikeAboutThisMac() {
        let air = MacModelName("MacBook Air (13-inch, M4, 2025)")
        #expect(air.name == "MacBook Air")
        #expect(air.details == "13-inch, M4, 2025")
        #expect(MacModelName("Mac16,12").name == "Mac16,12")
        #expect(MacModelName("Mac16,12").details == nil)
        #expect(MacModelName(nil).name == "This Mac")
        #expect(MacModelName("Mac ()").details == nil)
    }

    @Test func clusterLoadAveragesItsCores() {
        let cluster = CoreCluster(kind: .performance, range: 1..<3)
        #expect(cluster.load(in: [1, 0.2, 0.4]).map { abs($0 - 0.3) < 1e-9 } == true)
        #expect(cluster.load(in: [1, 0.2]) == nil)
    }

    @Test func diskRankingListsOnlyAppsThatTouchedTheDisk() throws {
        func sample(_ pid: Int32, _ key: String, _ bytes: UInt64) -> ProcessSample {
            ProcessSample(pid: pid, startTime: 1, cpuTime: 0, footprint: 0, diskBytes: bytes, groupKey: key, name: key)
        }
        var tracker = ProcessTracker(timebaseNumer: 1, timebaseDenom: 1)
        #expect(tracker.update([sample(1, "a", 100), sample(2, "a", 0), sample(3, "b", 50)], at: 0, limit: 5).byDisk == nil)
        let ranking = tracker.update([sample(1, "a", 2_100), sample(2, "a", 2_000), sample(3, "b", 50)], at: 2, limit: 5)
        let disk = try #require(ranking.byDisk)
        #expect(disk.map(\.name) == ["a"])
        #expect(disk.first?.disk == 2_000)
    }

    @Test func graphicsTimeBecomesAShareOfTheInterval() {
        func sample(_ id: UInt64, _ key: String, _ seconds: Double) -> GraphicsSample {
            GraphicsSample(id: id, gpuTime: UInt64(seconds * 1e9), groupKey: key, name: key)
        }
        var tracker = GraphicsTracker()
        #expect(tracker.update([sample(1, "a", 1), sample(2, "b", 5)], at: 10, limit: 5) == nil)
        // A second connection of "a" counts from its next reading; "b" went backwards.
        let usage = tracker.update([sample(1, "a", 1.5), sample(2, "b", 4), sample(3, "a", 9)], at: 12, limit: 5)
        #expect(usage == [GraphicsUsage(groupKey: "a", name: "a", share: 0.25)])
        tracker.reset()
        #expect(tracker.update([sample(1, "a", 2)], at: 14, limit: 5) == nil)
    }
}

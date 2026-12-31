import Foundation
import Testing
@testable import SpannerCore

@Suite struct BatteryHeadlineTests {
    /// 2001-01-01 00:02:00 UTC, two minutes past a round time.
    private let now = Date(timeIntervalSinceReferenceDate: 120)

    private func headline(_ snapshot: BatterySnapshot) -> BatteryHeadline {
        BatteryHeadline(snapshot: snapshot, now: now) { "T+\(Int($0.timeIntervalSinceReferenceDate / 60))" }
    }

    @Test func chargingSaysWhenItIsFull() {
        var snapshot = BatterySnapshot(percent: 86, isCharging: true, isPluggedIn: true)
        #expect(headline(snapshot).detail == "Working out when it will be full.")
        snapshot.minutesToFull = 44
        #expect(headline(snapshot).title == "86%, charging")
        #expect(headline(snapshot).detail == "Full in about 45 min, around T+45.")
        #expect(headline(snapshot).severity == .normal)
        snapshot.optimizedChargingEngaged = true
        #expect(headline(snapshot).detail.hasSuffix("Optimized Charging is on."))
    }

    @Test func batteryLevelsRaiseTheTone() {
        func on(_ percent: Int) -> BatteryHeadline {
            var snapshot = BatterySnapshot(percent: percent, isCharging: false, isPluggedIn: false)
            snapshot.minutesToEmpty = 61
            return headline(snapshot)
        }
        #expect(on(72).title == "72%, on battery")
        #expect(on(72).detail == "About 1 h left, until around T+65.")
        #expect(on(72).severity == .normal)
        #expect(on(19).title == "19%, running low")
        #expect(on(19).severity == .warning)
        #expect(on(9).title == "9%, plug in soon")
        #expect(on(9).severity == .critical)
    }

    @Test func pluggedInStates() {
        let full = BatterySnapshot(percent: 100, isCharging: false, isPluggedIn: true, isFullyCharged: true)
        #expect(headline(full).title == "100%, fully charged")
        var paused = BatterySnapshot(percent: 80, isCharging: false, isPluggedIn: true)
        #expect(headline(paused).title == "80%, charging paused")
        #expect(headline(paused).detail == paused.notChargingExplanation)
        // A low charge on the charger isn't a warning.
        paused.percent = 8
        #expect(headline(paused).severity == .normal)
    }

    @Test func aWeakChargerIsExplained() {
        var snapshot = BatterySnapshot(percent: 60, isCharging: false, isPluggedIn: true)
        snapshot.telemetry = PowerTelemetry(systemPowerIn: 18_000, systemLoad: 30_000, batteryPower: -12_000)
        #expect(headline(snapshot).title == "60%, not charging")
        #expect(headline(snapshot).detail.contains("the battery is helping"))
    }
}

@Suite struct PowerStreamTests {
    private func streams(_ flow: PowerFlow, pluggedIn: Bool = true) -> [PowerFlow.Stream] {
        flow.streams(isPluggedIn: pluggedIn)
    }

    @Test func chargerFeedsMacAndBattery() {
        let flow = PowerFlow(adapterWatts: 35.5, systemWatts: 9.2, batteryWatts: 26.3, batteryDirection: .charging)
        #expect(streams(flow) == [.init(from: .charger, to: .mac, watts: 9.2), .init(from: .charger, to: .battery, watts: 26.3)])
        #expect(!flow.isBatteryHelpingCharger)
    }

    @Test func batteryHelpsAWeakCharger() {
        let flow = PowerFlow(adapterWatts: 18, systemWatts: 30, batteryWatts: 12, batteryDirection: .discharging)
        #expect(streams(flow) == [.init(from: .charger, to: .mac, watts: 18), .init(from: .battery, to: .mac, watts: 12)])
        #expect(flow.isBatteryHelpingCharger)
    }

    @Test func oneSourceIsOneStream() {
        let idle = PowerFlow(adapterWatts: 8, systemWatts: 8, batteryWatts: 0.1, batteryDirection: .idle)
        #expect(streams(idle) == [.init(from: .charger, to: .mac, watts: 8)])
        let unplugged = PowerFlow(adapterWatts: nil, systemWatts: 6.5, batteryWatts: 6.4, batteryDirection: .discharging)
        #expect(streams(unplugged, pluggedIn: false) == [.init(from: .battery, to: .mac, watts: 6.5)])
    }

    @Test func unknownOrEmptyStreamsAreLeftOut() {
        let unknown = PowerFlow(adapterWatts: nil, systemWatts: nil, batteryWatts: nil, batteryDirection: .idle)
        #expect(streams(unknown).isEmpty)
        #expect(streams(unknown, pluggedIn: false).isEmpty)
        // The battery supplies everything while still plugged in.
        let forced = PowerFlow(adapterWatts: 0, systemWatts: 7, batteryWatts: 7, batteryDirection: .discharging)
        #expect(streams(forced) == [.init(from: .battery, to: .mac, watts: 7)])
        #expect(!forced.isBatteryHelpingCharger)
    }
}

@Suite struct PowerUseTests {
    private let start = Date(timeIntervalSinceReferenceDate: 6000)

    private func history(_ watts: [Double?]) -> ChargeHistory {
        ChargeHistory(samples: watts.enumerated().map {
            ChargeSample(date: start.addingTimeInterval(Double($0.offset) * 60), percent: 50, isCharging: false, systemWatts: $0.element)
        })
    }

    @Test func bucketsAverageAndSkipWhatWasNotMeasured() {
        let history = history([4, 6, 0, nil, nil, nil, nil, nil, nil, nil, 10])
        let now = start.addingTimeInterval(600)
        let use = history.powerUse(within: 3600, now: now, bucket: 300)
        #expect(use == [PowerUse(start: start, watts: 5), PowerUse(start: start.addingTimeInterval(600), watts: 10)])
        #expect(history.averagePower(within: 3600, now: now) == 20.0 / 3)
        #expect(ChargeHistory().averagePower(within: 3600, now: now) == nil)
    }

    @Test func nearestSampleWithinReach() {
        let history = history([1, 2])
        #expect(history.sample(near: start.addingTimeInterval(40))?.systemWatts == 2)
        #expect(history.sample(near: start.addingTimeInterval(-60))?.systemWatts == 1)
        #expect(history.sample(near: start.addingTimeInterval(1000)) == nil)
        #expect(ChargeHistory().sample(near: start) == nil)
    }

    @Test func scalesAreRound() {
        #expect(PowerUse.scale(peak: 0) == 5)
        #expect(PowerUse.scale(peak: 10) == 10)
        #expect(PowerUse.scale(peak: 33.8) == 50)
        #expect(PowerUse.scale(peak: 230) == 300)
    }

    @Test func appFiguresSwitchUnits() {
        #expect(BatteryFormat.appPower(0.198) == "198 mW")
        #expect(BatteryFormat.appPower(0.9999) == "1.0 W")
        #expect(BatteryFormat.appPower(0.0002) == "<1 mW")
        #expect(BatteryFormat.appPower(0) == "0 mW")
        #expect(BatteryFormat.energy(joules: 3600 * 1.44) == "1.4 Wh")
        #expect(BatteryFormat.energy(joules: 36) == "10 mWh")
        #expect(BatteryFormat.energy(joules: 1) == "<1 mWh")
    }
}

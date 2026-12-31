import Foundation

/// Where power is going right now, in watts: charger → Mac → battery.
public struct PowerFlow: Equatable, Sendable {
    public enum BatteryDirection: Equatable, Sendable {
        case charging     // Mac → battery
        case discharging  // battery → Mac
        case idle
    }

    /// Watts drawn from the charger; nil when unplugged or unknown.
    public var adapterWatts: Double?
    /// Watts the Mac is using.
    public var systemWatts: Double?
    /// Magnitude of battery power in watts.
    public var batteryWatts: Double?
    public var batteryDirection: BatteryDirection
    /// Watts lost as heat converting the charger's voltage.
    public var adapterLossWatts: Double?

    /// Below this, battery flow is treated as idle (sensor noise).
    static let idleThreshold = 0.25

    public init(adapterWatts: Double?, systemWatts: Double?, batteryWatts: Double?,
                batteryDirection: BatteryDirection, adapterLossWatts: Double? = nil) {
        self.adapterWatts = adapterWatts
        self.systemWatts = systemWatts
        self.batteryWatts = batteryWatts
        self.batteryDirection = batteryDirection
        self.adapterLossWatts = adapterLossWatts
    }

    /// Derives the flow from a snapshot. Uses PowerTelemetryData when
    /// present; otherwise estimates from battery volts × amps, which is enough
    /// for the on-battery case (system load ≈ battery output).
    public init(snapshot: BatterySnapshot) {
        let telemetry = snapshot.telemetry
        var battery = snapshot.batteryWatts

        // The amperage sign is the most reliable charging indicator; if the
        // telemetry disagrees, follow the amperage.
        if let watts = battery, let amperage = snapshot.amperage, amperage != 0,
           (watts > 0) != (amperage > 0) {
            battery = -watts
        }

        let signedBattery = battery ?? 0
        if abs(signedBattery) < Self.idleThreshold {
            batteryDirection = .idle
        } else {
            batteryDirection = signedBattery > 0 ? .charging : .discharging
        }
        batteryWatts = battery.map(abs)

        if snapshot.isPluggedIn {
            adapterWatts = telemetry?.systemPowerIn.map { Double($0) / 1000 }
        } else {
            adapterWatts = nil
        }

        if let load = telemetry?.systemLoad, load > 0 {
            systemWatts = Double(load) / 1000
        } else if let adapter = adapterWatts {
            systemWatts = max(0, adapter - signedBattery)
        } else if !snapshot.isPluggedIn, battery != nil {
            systemWatts = max(0, -signedBattery)
        } else {
            systemWatts = nil
        }

        adapterLossWatts = snapshot.isPluggedIn
            ? telemetry?.adapterEfficiencyLoss.flatMap { $0 > 0 ? Double($0) / 1000 : nil }
            : nil
    }
}

// MARK: - Streams

extension PowerFlow {
    public enum End: Equatable, Hashable, Sendable { case charger, mac, battery }

    /// Power going from one place to another.
    public struct Stream: Equatable, Sendable {
        public let from: End
        public let to: End
        public let watts: Double

        public init(from: End, to: End, watts: Double) {
            self.from = from
            self.to = to
            self.watts = watts
        }
    }

    /// The flow as the streams that make it up: one charger feeding the Mac
    /// and the battery, or the charger and the battery both feeding the Mac.
    /// Streams whose size isn't known, or that carry nothing, are left out.
    public func streams(isPluggedIn: Bool) -> [Stream] {
        let battery = batteryWatts ?? 0
        var streams: [Stream] = []
        switch (isPluggedIn, batteryDirection) {
        case (true, .charging):
            let mac = systemWatts ?? adapterWatts.map { $0 - battery } ?? 0
            streams = [Stream(from: .charger, to: .mac, watts: mac), Stream(from: .charger, to: .battery, watts: battery)]
        case (true, .discharging):
            let charger = systemWatts.map { $0 - battery } ?? adapterWatts ?? 0
            streams = [Stream(from: .charger, to: .mac, watts: charger), Stream(from: .battery, to: .mac, watts: battery)]
        case (true, .idle):
            streams = [Stream(from: .charger, to: .mac, watts: systemWatts ?? adapterWatts ?? 0)]
        case (false, _):
            streams = [Stream(from: .battery, to: .mac, watts: systemWatts ?? battery)]
        }
        return streams.filter { $0.watts >= Self.smallestStream }
    }

    /// Under this a stream rounds to "0.0 W".
    static let smallestStream = 0.05

    /// Plugged in, but the Mac needs more than the charger delivers.
    public var isBatteryHelpingCharger: Bool {
        (adapterWatts ?? 0) >= 1 && batteryDirection == .discharging && (batteryWatts ?? 0) >= 1
    }
}

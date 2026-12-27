import SwiftUI
import IOKit.ps

struct BatteryReading: Equatable {
    let level: Int
    let pluggedIn: Bool

    // Returns nil on Macs without a battery.
    static func current() -> BatteryReading? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let capacity = d[kIOPSCurrentCapacityKey] as? Int,
                  let maximum = d[kIOPSMaxCapacityKey] as? Int, maximum > 0 else { continue }
            let level = Int(Double(capacity) / Double(maximum) * 100)
            return BatteryReading(level: min(100, max(0, level)), pluggedIn: d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue)
        }
        return nil
    }
}

// Reads the battery only while it is on screen.
struct BatteryStatusView: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            if let reading = BatteryReading.current() { BatteryBadge(reading: reading) }
        }
    }
}

struct BatteryBadge: View {
    let reading: BatteryReading

    private var gradient: LinearGradient {
        let hue = Double(reading.level) / 100 * 0.34
        return LinearGradient(colors: [
            Color(hue: hue, saturation: 0.8, brightness: 0.95),
            Color(hue: min(0.38, hue + 0.025), saturation: 0.4, brightness: 1)
        ], startPoint: .leading, endPoint: .trailing)
    }
    private var description: String { reading.pluggedIn ? "Connected to power" : "On battery" }

    var body: some View {
        HStack(spacing: 5) {
            HStack(spacing: 1.5) {
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2.5).strokeBorder(IslandPalette.secondary.opacity(0.65), lineWidth: 0.8)
                    RoundedRectangle(cornerRadius: 1.3).fill(gradient)
                        .frame(width: 20 * CGFloat(reading.level) / 100, height: 8).padding(.leading, 2)
                    if reading.pluggedIn {
                        Image(systemName: "bolt.fill").font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.white).shadow(color: .black.opacity(0.8), radius: 1).frame(maxWidth: .infinity)
                    }
                }.frame(width: 24, height: 12)
                Capsule().fill(IslandPalette.secondary.opacity(0.5)).frame(width: 1.5, height: 4)
            }
            Text("\(reading.level)%").font(IslandType.action).monospacedDigit().foregroundStyle(gradient)
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery \(reading.level) percent, \(description.lowercased())")
        .help("\(reading.level)% · \(description)")
    }
}

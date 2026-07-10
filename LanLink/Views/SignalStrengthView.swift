import SwiftUI

/// The chat toolbar's live link-quality indicator.
///
/// The heartbeat measures round-trip latency to this specific peer every
/// 5 seconds; the smoothed value maps onto the Wi-Fi symbol's variable
/// rendering: full bars under 40 ms, two bars under 120 ms, one bar above.
/// While online but not yet measured, the symbol pulses.
struct SignalStrengthView: View {
    let presence: PeerPresence?

    private var isOnline: Bool { presence?.isOnline == true }
    private var latency: TimeInterval? { presence?.latency }

    var body: some View {
        Group {
            if isOnline {
                Image(systemName: "wifi", variableValue: presence?.signalLevel ?? 0.33)
                    .foregroundStyle(color)
                    .symbolEffect(.pulse, options: .repeating, isActive: latency == nil)
                    .contentTransition(.symbolEffect(.replace))
            } else {
                Image(systemName: "wifi.slash")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.body)
        .animation(.easeInOut(duration: 0.4), value: presence?.signalLevel)
        .help(helpText)
        .accessibilityLabel(helpText)
    }

    private var color: Color {
        guard let latency else { return .secondary }
        if latency < 0.040 { return .green }
        if latency < 0.120 { return .yellow }
        return .orange
    }

    private var helpText: String {
        guard isOnline else { return "Offline" }
        guard let latency else { return "Measuring latency…" }
        return "Latency: \(Int(latency * 1000)) ms"
    }
}

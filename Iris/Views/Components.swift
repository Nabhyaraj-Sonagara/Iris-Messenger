import SwiftUI
import AppKit

// MARK: - Avatar

/// A round monogram with a soft per-device colour, like Contacts.
struct AvatarView: View {
    enum Kind: Equatable {
        case person(name: String)
        case group
        case room
    }

    let kind: Kind
    /// Stable colour key: the device ID, or the conversation ID for groups.
    let key: String
    var size: CGFloat = 32
    /// Green dot at the bottom right when `true`; nothing when `nil`.
    var isOnline: Bool?

    private var hue: Double { PeerAppearance.hue(for: key) }

    var body: some View {
        Circle()
            .fill(LinearGradient(colors: [Color(hue: hue, saturation: 0.42, brightness: 0.96),
                                          Color(hue: hue, saturation: 0.62, brightness: 0.80)],
                                 startPoint: .top, endPoint: .bottom))
            .overlay { glyph.foregroundStyle(.white) }
            .frame(width: size, height: size)
            .overlay(alignment: .bottomTrailing) {
                if isOnline == true {
                    Circle()
                        .fill(.green)
                        .frame(width: size * 0.3, height: size * 0.3)
                        .overlay { Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: max(1.5, size * 0.05)) }
                        .offset(x: size * 0.02, y: size * 0.02)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(.spring(duration: 0.3), value: isOnline)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var glyph: some View {
        switch kind {
        case .person(let name):
            Text(PeerAppearance.initials(name))
                .font(.system(size: size * 0.38, weight: .semibold, design: .rounded))
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .padding(size * 0.08)
        case .group:
            Image(systemName: "person.2.fill").font(.system(size: size * 0.36, weight: .semibold))
        case .room:
            Image(systemName: "timer").font(.system(size: size * 0.4, weight: .semibold))
        }
    }
}

// MARK: - Sheets

/// The one sheet layout: title, optional subtitle, content, then buttons.
struct SheetScaffold<Content: View, Actions: View>: View {
    let title: String
    var subtitle: String?
    var width: CGFloat = 420
    @ViewBuilder var content: Content
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 4) {
                Text(title).font(.title3.weight(.semibold))
                if let subtitle {
                    Text(subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 22)
            .padding(.bottom, 6)
            content
            HStack(spacing: 10) {
                Spacer()
                actions
            }
            .controlSize(.large)
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
        .frame(width: width)
    }
}

/// A checklist of contacts with avatars and a selection limit.
struct ContactPicker: View {
    let contacts: [Contact]
    @Binding var selected: Set<String>
    let limit: Int

    var body: some View {
        ForEach(contacts) { contact in
            let isOn = selected.contains(contact.deviceID)
            Button {
                if isOn {
                    selected.remove(contact.deviceID)
                } else if selected.count < limit {
                    selected.insert(contact.deviceID)
                }
            } label: {
                HStack(spacing: 10) {
                    AvatarView(kind: .person(name: contact.displayName), key: contact.deviceID, size: 26)
                    Text(contact.displayName)
                    if contact.trust == .verified {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.caption)
                            .foregroundStyle(.tint)
                            .help("Verified")
                    }
                    Spacer()
                    Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                        .contentTransition(.symbolEffect(.replace))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!isOn && selected.count >= limit)
            .accessibilityAddTraits(isOn ? .isSelected : [])
        }
    }
}

// MARK: - Toast

/// A small glass capsule that drops in from the top of the window.
struct Toast: View {
    let text: String
    var systemImage: String?
    var isError = false

    var body: some View {
        HStack(spacing: 8) {
            if let systemImage {
                Image(systemName: systemImage)
                    .foregroundStyle(isError ? AnyShapeStyle(.red) : AnyShapeStyle(.tint))
            }
            Text(text)
        }
        .font(.callout.weight(.medium))
        .padding(.horizontal, 16)
        .frame(height: Metrics.controlHeight)
        .glassSurface(in: Capsule())
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

// MARK: - Date labels

enum DateLabel {
    /// "Today", "Yesterday", "Monday", or "12 March".
    static func day(_ date: Date, now: Date = Date()) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        if let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                              to: calendar.startOfDay(for: now)).day, days < 7 {
            return date.formatted(.dateTime.weekday(.wide))
        }
        return date.formatted(.dateTime.day().month(.wide))
    }

    /// Sidebar: a time today, otherwise a short day.
    static func short(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }
}

/// A centred day label between messages.
struct DayHeader: View {
    let date: Date

    var body: some View {
        Text(DateLabel.day(date))
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.top, 14)
            .padding(.bottom, 4)
    }
}

// MARK: - App icon

/// The app icon as an image, for empty states and headers.
struct AppIconView: View {
    var size: CGFloat = 96

    var body: some View {
        Image(nsImage: NSApp.applicationIconImage)
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

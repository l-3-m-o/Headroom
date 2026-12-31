// SPDX-License-Identifier: GPL-3.0-or-later
import HeadroomCore
import SwiftUI

extension Int64 {
    var bytes: String { formatted(.byteCount(style: .file)) }
}

extension AppKind {
    var color: Color {
        switch self {
        case .appStore: .blue
        case .developer: .orange
        case .apple: .teal
        }
    }
}

struct ContentView: View {
    @Bindable var store: Store
    @State private var confirming: [InstalledApp] = []

    var body: some View {
        VStack(spacing: 0) {
            StorageHeader(store: store).padding(.horizontal, 24).padding(.top, 16).padding(.bottom, 20)
            if let notice = store.notice { NoticeBar(notice: notice) { store.notice = nil } }
            if !store.apps.isEmpty { controls }
            Divider()
            content
            if !store.selection.isEmpty { selectionBar }
        }
        .background(.background)
        .searchable(text: $store.search, prompt: "Search apps")
        .navigationTitle(store.headset?.name ?? "Headroom")
        .navigationSubtitle(status)
        .toolbar {
            if store.headsets.count > 1 {
                Picker("Headset", selection: Binding(get: { store.headset?.id ?? "" },
                                                     set: { id in Task { await store.choose(id) } })) {
                    ForEach(store.headsets) { Text($0.name).tag($0.id) }
                }.disabled(store.isBusy)
            }
            Button { Task { await store.refresh() } } label: {
                if store.isBusy { ProgressView().controlSize(.small) } else { Label("Refresh", systemImage: "arrow.clockwise") }
            }
            .disabled(store.isBusy).help("Refresh")
        }
        .sheet(isPresented: Binding(get: { !confirming.isEmpty }, set: { if !$0 { confirming = [] } })) {
            ConfirmSheet(store: store, apps: confirming) { confirmed in
                confirming = []
                if confirmed.isEmpty { return }
                Task { await store.remove(confirmed) }
            }
        }
    }

    private var status: String {
        switch store.phase {
        case .idle: store.headset?.osVersion.map { "visionOS \($0)" } ?? ""
        case .connecting: "Connecting…"
        case .measuring: "Reading sizes…"
        case .settingUp: "Setting up size readings…"
        case .removing(let name, let index, let count): count == 1 ? "Removing \(name)…" : "Removing \(name) (\(index) of \(count))…"
        }
    }

    private var controls: some View {
        HStack {
            Picker("Show", selection: $store.filter) {
                Text("All").tag(AppKind?.none)
                ForEach(store.kinds) { Text($0.rawValue).tag(AppKind?.some($0)) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            Spacer()
            Picker("Sort by", selection: $store.sort) {
                ForEach(Store.Sort.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.menu).fixedSize()
        }
        .padding(.horizontal, 24).padding(.bottom, 12)
    }

    @ViewBuilder private var content: some View {
        if store.apps.isEmpty {
            if store.isBusy {
                ProgressView("Looking for your Vision Pro…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView("No apps to show", systemImage: "visionpro",
                                       description: Text("Wake your Vision Pro, then refresh."))
            }
        } else if store.visibleApps.isEmpty {
            ContentUnavailableView.search(text: store.search)
        } else {
            let duplicates = store.duplicateIDs
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(store.visibleApps) { app in
                        AppRow(app: app, size: store.sizes[app.id], icon: store.icons[app.id],
                               duplicate: duplicates.contains(app.id), selected: store.selection.contains(app.id)) {
                            if store.selection.remove(app.id) == nil { store.selection.insert(app.id) }
                        }
                        Divider().padding(.leading, 98)
                    }
                }
            }
        }
    }

    private var selectionBar: some View {
        let chosen = store.selectedApps
        return VStack(spacing: 0) {
            Divider()
            HStack(spacing: 12) {
                Text("^[\(chosen.count) app](inflect: true) selected").fontWeight(.medium)
                Text(store.size(of: chosen).bytes).foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                Button("Clear") { store.selection = [] }
                Button("Remove…", role: .destructive) { confirming = chosen }
                    .buttonStyle(.borderedProminent).tint(.red).disabled(store.isBusy)
            }
            .padding(.horizontal, 24).padding(.vertical, 12)
        }
        .background(.bar)
    }
}

struct StorageHeader: View {
    let store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !store.sizeReaderInstalled {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(store.storage == nil ? "See what's using your space" : "Update size readings").font(.title2.weight(.semibold))
                        Text("Downloads a free open-source tool, pymobiledevice3, for Headroom to use."
                             + (store.storage == nil ? " One-time setup." : " Sizes below may be out of date."))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Set Up") { Task { await store.setUpSizes() } }
                        .buttonStyle(.borderedProminent).disabled(store.isBusy)
                }
            }
            if let storage = store.storage {
                HStack(alignment: .lastTextBaseline, spacing: 8) {
                    Text(storage.free.bytes).font(.system(size: 34, weight: .semibold, design: .rounded))
                    Text("free of \(storage.total.bytes)").font(.title3).foregroundStyle(.secondary)
                    Spacer()
                    if let battery = store.battery {
                        TimelineView(.periodic(from: .now, by: 60)) { context in
                            BatteryLabel(battery: battery, checked: store.batteryChecked,
                                         left: store.minutesToFull(at: context.date).map(Self.duration))
                        }
                    }
                }
                GeometryReader { geo in
                    HStack(spacing: 2) {
                        ForEach(segments, id: \.name) { s in
                            s.color.frame(width: max(2, geo.size.width * CGFloat(s.bytes) / CGFloat(max(storage.total, 1)) - 2))
                        }
                        Spacer(minLength: 0)
                    }
                    .background(.quaternary).clipShape(.rect(cornerRadius: 5))
                }
                .frame(height: 14).accessibilityHidden(true)
                HStack(spacing: 18) {
                    ForEach(segments, id: \.name) { s in
                        HStack(spacing: 6) {
                            Circle().fill(s.color).frame(width: 8, height: 8)
                            Text(s.name)
                            Text(s.bytes.bytes).foregroundStyle(.secondary).monospacedDigit()
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .font(.callout).lineLimit(1)
            } else if store.sizeReaderInstalled {
                Text(store.isBusy ? "Checking storage…" : "Storage not available")
                    .font(.title2.weight(.semibold)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func duration(_ minutes: Int) -> String {
        Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }

    private var segments: [(name: String, bytes: Int64, color: Color)] {
        store.kinds.map { ($0.rawValue, store.size(of: $0), $0.color) }.filter { $0.1 > 0 }
            + [("Other", store.otherUsed, Color.gray)]
    }
}

struct BatteryLabel: View {
    let battery: Battery
    let checked: Date?
    let left: String?

    var body: some View {
        HStack(spacing: 6) {
            if !details.isEmpty {
                VStack(alignment: .trailing, spacing: 1) {
                    ForEach(details, id: \.self) { Text($0) }
                }
                .font(.callout).foregroundStyle(.secondary).monospacedDigit().padding(.trailing, 4)
            }
            Image(systemName: symbol).foregroundStyle(color)
            Text("\(battery.level)%").monospacedDigit()
        }
        .font(.title3).fixedSize()
        .help("Vision Pro battery" + (battery.charging ? ", charging" : "")
              + (checked.map { ". Checked at \($0.formatted(date: .omitted, time: .shortened))." } ?? ".")
              + (battery.watts == nil ? "" : " The first figure is the power going into the battery.")
              + (battery.chargerWatts == nil ? "" : " The charger figure is what it's supplying at most, which a cable or port can limit.")
              + (left == nil ? "" : " The time left is an estimate from the charging speed at that moment."))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Vision Pro battery \(battery.level) percent" + (battery.charging ? ", charging" : "")
                            + (battery.watts.map { " at \(Int($0.rounded())) watts" } ?? "")
                            + (battery.chargerWatts.map { " from a charger supplying up to \($0) watts" } ?? "")
                            + (left.map { ", about \($0) until full" } ?? ""))
    }

    private var details: [String] {
        let speed = [battery.watts.map { "\($0.formatted(.number.precision(.fractionLength(0...1)))) W" },
                     battery.chargerWatts.map { "\($0) W charger" }].compactMap { $0 }.joined(separator: " · ")
        return [speed.isEmpty ? nil : speed, left.map { "\($0) until full" }].compactMap { $0 }
    }

    private var symbol: String {
        if battery.charging { return "battery.100percent.bolt" }
        return switch battery.level {
        case ..<13: "battery.0percent"
        case ..<38: "battery.25percent"
        case ..<63: "battery.50percent"
        case ..<88: "battery.75percent"
        default: "battery.100percent"
        }
    }
    private var color: Color { battery.charging ? .green : battery.level <= 20 ? .red : .secondary }
}

struct NoticeBar: View {
    let notice: Store.Notice
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: notice.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(notice.isError ? .orange : .green)
            Text(notice.text).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Dismiss", systemImage: "xmark", action: dismiss).labelStyle(.iconOnly).buttonStyle(.plain)
                .foregroundStyle(.secondary)
        }
        .padding(12).background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 10))
        .padding(.horizontal, 24).padding(.bottom, 14)
    }
}

struct AppIcon: View {
    let name: String
    let url: URL?
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            if let image { Image(nsImage: image).resizable().interpolation(.high) } else {
                Circle().fill(.quaternary)
                Text(name.prefix(1).uppercased()).font(.headline).foregroundStyle(.secondary)
            }
        }
        .frame(width: 38, height: 38).clipShape(.circle).accessibilityHidden(true)
        .task(id: url) { image = url.flatMap { IconLoader.load($0) } }
    }
}

enum IconLoader {
    /// Icons arrive at 1024px, so decode a small version to keep scrolling light.
    static func load(_ url: URL) -> NSImage? {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 96] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: 48, height: 48))
    }
}

struct AppRow: View {
    let app: InstalledApp
    let size: AppSize?
    let icon: URL?
    let duplicate: Bool
    let selected: Bool
    let toggle: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 14) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary)).frame(width: 22)
                AppIcon(name: app.name, url: icon)
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.name).fontWeight(.medium).lineLimit(1)
                    HStack(spacing: 6) {
                        Text(app.kind.rawValue)
                        if duplicate { Text("· Installed twice").foregroundStyle(.orange) }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(size?.total.bytes ?? "–").monospacedDigit()
                    if let size, size.data > 100_000_000 {
                        Text("\(size.data.bytes) data").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
            }
            .padding(.horizontal, 24).padding(.vertical, 9)
            .background(selected ? AnyShapeStyle(.tint.opacity(0.1)) : AnyShapeStyle(.primary.opacity(hovering ? 0.04 : 0)))
            .contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .help([app.id, app.version.map { "Version \($0)" }].compactMap { $0 }.joined(separator: "\n"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct ConfirmSheet: View {
    let store: Store
    let apps: [InstalledApp]
    let finish: ([InstalledApp]) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(apps.count == 1 ? "Remove \(apps[0].name)?" : "Remove \(apps.count) apps?").font(.title2.weight(.semibold))
            Text("This also deletes everything stored in \(apps.count == 1 ? "it" : "them") on your Vision Pro, including saved games. It can't be undone.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(apps) { app in
                        HStack(spacing: 12) {
                            AppIcon(name: app.name, url: store.icons[app.id])
                            VStack(alignment: .leading) {
                                Text(app.name).lineLimit(1)
                                Text(app.kind.rawValue).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(store.sizes[app.id]?.total.bytes ?? "–").foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                }
            }
            .frame(height: min(CGFloat(apps.count) * 48, 260))
            if apps.contains(where: { $0.kind == .developer }) {
                Label(apps.count == 1 ? "This didn't come from the App Store. Check you can reinstall it first."
                      : "Not all of these came from the App Store. Check you can reinstall them first.", systemImage: "exclamationmark.triangle")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Text("Frees about \(store.size(of: apps).bytes)").foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", role: .cancel) { finish([]) }.keyboardShortcut(.cancelAction)
                Button("Remove", role: .destructive) { finish(apps) }.buttonStyle(.borderedProminent).tint(.red)
            }
        }
        .padding(24).frame(width: 440)
    }
}

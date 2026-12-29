// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import HeadroomCore
import SwiftUI

@main
struct HeadroomApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate
    @State private var store: Store

    init() {
        let env = ProcessInfo.processInfo.environment
        if env["HEADROOM_DEMO"] != nil {
            let folder = FileManager.default.temporaryDirectory.appending(path: "headroom-demo")
            _store = State(initialValue: Store(backend: DemoBackend(), folder: folder))
        } else {
            let folder = URL.applicationSupportDirectory.appending(path: "Headroom")
            let live = LiveBackend(support: folder, resources: Bundle.main.resourceURL ?? Bundle.main.bundleURL)
            _store = State(initialValue: Store(backend: live, folder: folder))
        }
    }

    var body: some Scene {
        Window("Headroom", id: "main") {
            ContentView(store: store)
                .frame(minWidth: 600, minHeight: 480)
                .task { await store.refresh() }
        }
        .defaultSize(width: 720, height: 720)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About Headroom") {
                    let text = """
                    Headroom permanently deletes apps and their data. It comes with ABSOLUTELY NO WARRANTY. \
                    Use it at your own risk.

                    Free software under the GNU GPL v3 or later. Not affiliated with or endorsed by Apple.
                    """
                    NSApp.orderFrontStandardAboutPanel(options: [.credits: NSAttributedString(
                        string: text, attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.labelColor])])
                    NSApp.activate()
                }
            }
            CommandGroup(after: .toolbar) {
                Button("Refresh") { Task { await store.refresh() } }
                    .keyboardShortcut("r").disabled(store.isBusy)
            }
        }
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

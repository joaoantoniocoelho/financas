import SwiftUI
#if os(macOS)
import AppKit
#endif

#if os(macOS)
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = AppStore()
    private let mainWindow = MainWindowController()

    func applicationWillFinishLaunching(_ notification: Notification) {
        AppFont.register()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        showMainWindow()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            showMainWindow()
        }
        return true
    }

    func showMainWindow() {
        mainWindow.show(store: store)
    }
}

@MainActor
final class MainWindowController: NSObject, ObservableObject, NSWindowDelegate {
    private var controller: NSWindowController?

    func show(store: AppStore) {
        if controller == nil {
            let content = LaunchScreenView {
                ContentView()
            }
                .environmentObject(store)
                .tint(AppBrand.accentInk)
                .frame(minWidth: 960, minHeight: 620)
            let hostingController = NSHostingController(rootView: content)
            let window = NSWindow(contentViewController: hostingController)
            window.title = "Finanças"
            window.setContentSize(NSSize(width: 1120, height: 720))
            window.minSize = NSSize(width: 960, height: 620)
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.toolbarStyle = .unified
            window.isReleasedWhenClosed = false
            window.setFrameAutosaveName("FinancasMainWindow")
            window.center()
            window.delegate = self
            controller = NSWindowController(window: window)
        }

        controller?.showWindow(nil)
        controller?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }
}
#endif

private struct LaunchScreenView<Content: View>: View {
    /// Set when the app is opened for a specific task (a widget shortcut): go straight in.
    var skip = false
    @ViewBuilder let content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isShowingSplash = true

    var body: some View {
        ZStack {
            // Mounted as the splash leaves, so the screen's entrance animations play in view.
            if !isShowingSplash {
                content()
                    .transition(.opacity)
            }

            if isShowingSplash {
                SplashView()
                    .transition(.asymmetric(insertion: .identity, removal: .opacity.combined(with: .scale(scale: 1.05))))
                    .zIndex(1)
            }
        }
        #if os(iOS)
        .statusBarHidden(isShowingSplash)
        #endif
        .onChange(of: skip) { _, skip in
            guard skip, isShowingSplash else { return }
            withAnimation(.easeOut(duration: 0.25)) { isShowingSplash = false }
        }
        .task {
            try? await Task.sleep(for: .seconds(skip ? 0 : (reduceMotion ? 1.0 : SplashView.duration + 0.3)))
            guard !Task.isCancelled, SplashView.frozenTime == nil else { return }
            withAnimation(.easeInOut(duration: reduceMotion ? 0.3 : 0.45)) {
                isShowingSplash = false
            }
        }
    }
}

#if os(macOS)
@main
struct FinancasApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuBarView {
                appDelegate.showMainWindow()
            }
            .environmentObject(appDelegate.store)
            .tint(AppBrand.accentInk)
        } label: {
            Image(nsImage: AppBrand.menuBarIcon)
                .accessibilityLabel("Finanças")
        }
        .menuBarExtraStyle(.window)
    }
}
#else
@main
struct FinancasApp: App {
    @StateObject private var store = AppStore()
    @StateObject private var router = QuickActionRouter()

    var body: some Scene {
        WindowGroup {
            LaunchScreenView(skip: router.pending != nil) {
                ContentView()
            }
            .environmentObject(store)
            .environmentObject(router)
            .tint(AppBrand.accentInk)
            .onOpenURL { router.open($0) }
        }
    }
}
#endif

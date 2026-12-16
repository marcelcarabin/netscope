import SwiftUI
import AppKit

@MainActor
final class AppModel: ObservableObject {
    let wifi = WiFiMonitor()
    let net = NetMonitor()
    let lan = LANScanner()
    let bt = BluetoothScanner()
    let speed = SpeedTest()
    let tracer = Tracer()
    let dns = DNSCheck()
    let traffic = AppTraffic()
    let router = RouterInfo()
    let audit = Audit()
    let coverage = Coverage()
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        // Parse the vendor table off the main thread before the first scan needs it.
        DispatchQueue.global(qos: .utility).async { _ = OUI.shared }
        wifi.start()
        net.start(ifName: wifi.ifName)
        lan.start(net: net, wifi: wifi)
        Notifier.requestPermission()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.activate(ignoringOtherApps: true)
    }
}

@main
struct MNetApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup("MNet") {
            RootView()
                .environmentObject(model.wifi)
                .environmentObject(model.net)
                .environmentObject(model.lan)
                .environmentObject(model.bt)
                .environmentObject(model.speed)
                .environmentObject(model.tracer)
                .environmentObject(model.dns)
                .environmentObject(model.traffic)
                .environmentObject(model.router)
                .environmentObject(model.audit)
                .environmentObject(model.coverage)
                .frame(minWidth: 1180, minHeight: 760)
                .preferredColorScheme(.dark)
                .onAppear { model.start() }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1400, height: 880)
        .commands { CommandGroup(replacing: .newItem) {} }
    }
}

enum AppTab: String, CaseIterable {
    case home = "My Network"
    case around = "Surroundings"

    var icon: String { self == .home ? "house.fill" : "dot.radiowaves.left.and.right" }
}

struct RootView: View {
    @ViewState private var tab: AppTab = .home
    @EnvironmentObject var wifi: WiFiMonitor

    var body: some View {
        ZStack {
            Backdrop()
            VStack(spacing: 14) {
                HeaderBar(tab: $tab)
                if !wifi.locationGranted {
                    LocationBanner()
                }
                Group {
                    switch tab {
                    case .home: HomeView()
                    case .around: SurroundingsView()
                    }
                }
                .transition(.opacity)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 18)
            .padding(.top, 10)
        }
        .ignoresSafeArea()
        .background(
            // Hidden buttons give the tabs keyboard shortcuts.
            HStack {
                Button("") { withAnimation(.snappy) { tab = .home } }.keyboardShortcut("1", modifiers: .command)
                Button("") { withAnimation(.snappy) { tab = .around } }.keyboardShortcut("2", modifiers: .command)
            }
            .opacity(0)
        )
    }
}

struct Backdrop: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.bg1, Theme.bg0], startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [Theme.mint.opacity(0.10), .clear], center: .init(x: 0.12, y: 0.0),
                           startRadius: 0, endRadius: 620)
            RadialGradient(colors: [Theme.violet.opacity(0.09), .clear], center: .init(x: 0.95, y: 0.95),
                           startRadius: 0, endRadius: 700)
        }
    }
}

struct HeaderBar: View {
    @Binding var tab: AppTab
    @EnvironmentObject var wifi: WiFiMonitor
    @EnvironmentObject var lan: LANScanner
    @Namespace private var ns

    var body: some View {
        ZStack {
            HStack(spacing: 9) {
                Spacer().frame(width: 62)          // room for the traffic lights
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Theme.mint)
                Text("MNet")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.text)
                Spacer()
                HStack(spacing: 6) {
                    Circle()
                        .fill(wifi.link.connected ? Theme.mint : Theme.red)
                        .frame(width: 7, height: 7)
                        .shadow(color: (wifi.link.connected ? Theme.mint : Theme.red).opacity(0.8), radius: 4)
                    Text(wifi.link.connected ? (wifi.link.ssid ?? "Connected") : (wifi.link.powerOn ? "Not connected" : "Wi-Fi off"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.dim)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(Capsule().fill(Color.white.opacity(0.05)))
            }

            HStack(spacing: 2) {
                ForEach(AppTab.allCases, id: \.self) { t in
                    Button {
                        withAnimation(.snappy(duration: 0.28)) { tab = t }
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: t.icon).font(.system(size: 11, weight: .semibold))
                            Text(t.rawValue).font(.system(size: 12.5, weight: .semibold))
                        }
                        .foregroundStyle(tab == t ? Color.black.opacity(0.85) : Theme.dim)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 7)
                        .background {
                            if tab == t {
                                Capsule()
                                    .fill(LinearGradient(colors: [Theme.mint, Theme.cyan],
                                                         startPoint: .leading, endPoint: .trailing))
                                    .matchedGeometryEffect(id: "tab", in: ns)
                            }
                        }
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(Capsule().fill(Color.white.opacity(0.06)))
            .overlay(Capsule().strokeBorder(Theme.line))
        }
        .frame(height: 34)
    }
}

struct LocationBanner: View {
    @EnvironmentObject var wifi: WiFiMonitor

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "location.slash.fill").foregroundStyle(Theme.amber)
            Text("macOS hides Wi-Fi names and BSSIDs until MNet has Location access. Nothing is sent anywhere.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.text)
            Spacer()
            Button(wifi.locationStatus == .notDetermined ? "Allow" : "Open Settings") { wifi.requestLocation() }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.black.opacity(0.85))
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Capsule().fill(Theme.amber))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.amber.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.amber.opacity(0.3)))
    }
}

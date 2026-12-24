import SwiftUI
import AVFoundation

final class Model: ObservableObject {
    @Published var devices: [Dev] = []
    @Published var selected: Dev?
    @Published var on = true { didSet { if on != oldValue { restart() } } }
    @Published var error: String?
    @Published var prefs = Prefs() { didSet { pipe.apply(prefs); save() } }

    private let pipe = Pipeline()
    private var all: [String: Prefs] = (try? JSONDecoder().decode([String: Prefs].self,
        from: UserDefaults.standard.data(forKey: "prefs") ?? Data())) ?? [:]

    init() {
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in DispatchQueue.main.async { self?.restart() } }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { [pipe] _ in pipe.stop() }
        onDevicesChanged { [weak self] in self?.refresh() }
        refresh()
    }

    func refresh() {
        devices = allDevices().filter { !$0.name.contains("BlackHole") }
        let last = UserDefaults.standard.string(forKey: "last")
        if let s = selected, devices.contains(s) { return } // still connected
        select(devices.first { $0.uid == last } ?? devices.first)
    }

    func select(_ d: Dev?) {
        selected = d
        if let d { UserDefaults.standard.set(d.uid, forKey: "last"); prefs = all[d.uid] ?? Prefs() }
        restart()
    }

    func restart() {
        pipe.stop()
        error = nil
        guard on, let out = selected else { return }
        guard AVCaptureDevice.authorizationStatus(for: .audio) != .denied else {
            error = "Allow Microphone for MacEQ in System Settings > Privacy & Security."; return
        }
        guard let bh = Pipeline.blackHole() else {
            error = "BlackHole 2ch isn't installed. Run: brew install blackhole-2ch, then restart your Mac."; return
        }
        do { try pipe.start(output: out, bh: bh, prefs: prefs) }
        catch { self.error = "Couldn't start audio: \(error.localizedDescription)" }
    }

    private func save() {
        guard let s = selected else { return }
        all[s.uid] = prefs // settings are remembered per output device
        UserDefaults.standard.set(try? JSONEncoder().encode(all), forKey: "prefs")
    }
}

struct VSlider: View {
    let name: String; @Binding var v: Float
    var body: some View {
        VStack(spacing: 6) {
            Text(String(format: "%+.0f", v)).font(.caption.monospacedDigit())
            Slider(value: $v, in: -12...12).frame(width: 150)
                .rotationEffect(.degrees(-90)).frame(width: 28, height: 150)
            Text(name).font(.caption2)
        }.frame(width: 62)
    }
}

struct ContentView: View {
    @StateObject var m = Model()
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Picker("Output", selection: Binding(get: { m.selected }, set: { m.select($0) })) {
                    ForEach(m.devices) { Text($0.name).tag(Optional($0)) }
                }
                Toggle("On", isOn: $m.on).toggleStyle(.switch)
            }
            if let e = m.error { Text(e).foregroundStyle(.red).font(.callout).fixedSize(horizontal: false, vertical: true) }
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(0..<8, id: \.self) { VSlider(name: bandNames[$0], v: $m.prefs.bands[$0]) }
            }.frame(maxWidth: .infinity)
            Divider()
            row("Preamp", "\(Int(m.prefs.preamp)) dB") { Slider(value: $m.prefs.preamp, in: -12...12) }
            row("Balance", balanceText) {
                HStack { Text("L").font(.caption); Slider(value: $m.prefs.balance, in: -1...1); Text("R").font(.caption) }
            }
            row("Volume", "\(Int(m.prefs.volume * 100))%") { Slider(value: $m.prefs.volume, in: 0...1) }
            HStack {
                Toggle("Bypass EQ", isOn: $m.prefs.bypass)
                Spacer()
                Button("Center balance") { m.prefs.balance = 0 }
                Button("Reset") { m.prefs = Prefs() }
            }
        }.padding(20).frame(width: 540)
    }
    var balanceText: String {
        let b = Int((m.prefs.balance * 100).rounded())
        return abs(b) < 3 ? "Center" : (b < 0 ? "L \(-b)" : "R \(b)")
    }
    func row<C: View>(_ t: String, _ val: String, @ViewBuilder _ c: () -> C) -> some View {
        HStack { Text(t).frame(width: 60, alignment: .leading); c(); Text(val).font(.caption.monospacedDigit()).frame(width: 56, alignment: .trailing) }
    }
}

@main struct MacEQApp: App {
    var body: some Scene { WindowGroup("MacEQ") { ContentView() }.windowResizability(.contentSize) }
}

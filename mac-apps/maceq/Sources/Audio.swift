import AVFoundation
import CoreAudio

struct Dev: Identifiable, Hashable { let id: AudioDeviceID; let uid: String; let name: String }

let bandNames = ["Sub-bass", "Bass", "Low-mid", "Mid", "Upper-mid", "Presence", "Treble", "Air"]
let bandFreqs: [Float] = [60, 150, 400, 1000, 2500, 5000, 10000, 16000]

struct Prefs: Codable {
    var bands = [Float](repeating: 0, count: 8) // dB, -12...12
    var preamp: Float = 0 // dB
    var balance: Float = 0 // -1 left ... +1 right
    var volume: Float = 1
    var bypass = false
}

private let sys = AudioObjectID(kAudioObjectSystemObject)
private func addr(_ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: s, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}
private func get<T>(_ obj: AudioObjectID, _ a: AudioObjectPropertyAddress, _ zero: T) -> T? {
    var a = a, v = zero, n = UInt32(MemoryLayout<T>.size)
    return AudioObjectGetPropertyData(obj, &a, 0, nil, &n, &v) == noErr ? v : nil
}

func allDevices() -> [Dev] {
    var a = addr(kAudioHardwarePropertyDevices), n: UInt32 = 0
    AudioObjectGetPropertyDataSize(sys, &a, 0, nil, &n)
    var ids = [AudioDeviceID](repeating: 0, count: Int(n) / MemoryLayout<AudioDeviceID>.size)
    AudioObjectGetPropertyData(sys, &a, 0, nil, &n, &ids)
    return ids.compactMap { id in
        var s = addr(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput), sz: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &s, 0, nil, &sz) == noErr, sz > 0,
              let uid: CFString = get(id, addr(kAudioDevicePropertyDeviceUID), "" as CFString),
              let name: CFString = get(id, addr(kAudioObjectPropertyName), "" as CFString) else { return nil }
        return Dev(id: id, uid: uid as String, name: name as String)
    }
}

func defaultOutput() -> AudioDeviceID { get(sys, addr(kAudioHardwarePropertyDefaultOutputDevice), AudioDeviceID(0)) ?? 0 }
func setDefaultOutput(_ id: AudioDeviceID) {
    var a = addr(kAudioHardwarePropertyDefaultOutputDevice), v = id
    AudioObjectSetPropertyData(sys, &a, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &v)
}
func onDevicesChanged(_ f: @escaping () -> Void) {
    var a = addr(kAudioHardwarePropertyDevices)
    AudioObjectAddPropertyListenerBlock(sys, &a, .main) { _, _ in f() }
}

private func check(_ st: OSStatus) throws {
    if st != noErr { throw NSError(domain: NSOSStatusErrorDomain, code: Int(st)) }
}

/// BlackHole (system output) -> CoreAudio IO proc -> player -> EQ -> chosen real output.
/// Capture reads BlackHole directly: AVAudioEngine's input node follows the default microphone.
final class Pipeline {
    private var play = AVAudioEngine()
    private var player = AVAudioPlayerNode()
    private(set) var eq = AVAudioUnitEQ(numberOfBands: 8)
    private var capDevice: AudioDeviceID = 0
    private var capProc: AudioDeviceIOProcID?
    private let capQueue = DispatchQueue(label: "maceq.capture", qos: .userInteractive)
    private let lock = NSLock()
    private var queued = 0, primed = false
    private var gains: (Float, Float) = (1, 1) // read on the capture queue
    private var restore: AudioDeviceID = 0

    static func blackHole() -> Dev? { allDevices().first { $0.name.contains("BlackHole") } }

    func start(output: Dev, bh: Dev, prefs: Prefs) throws {
        stop()
        play = AVAudioEngine(); player = AVAudioPlayerNode()
        eq = AVAudioUnitEQ(numberOfBands: 8)
        queued = 0; primed = false

        var d = output.id
        try check(AudioUnitSetProperty(play.outputNode.audioUnit!, kAudioOutputUnitProperty_CurrentDevice,
                                       kAudioUnitScope_Global, 0, &d, UInt32(MemoryLayout<AudioDeviceID>.size)))
        let rate: Float64 = get(bh.id, addr(kAudioDevicePropertyNominalSampleRate), 0) ?? 48000
        let fmt = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
        play.attach(player); play.attach(eq)
        play.connect(player, to: eq, format: fmt)
        play.connect(eq, to: play.mainMixerNode, format: fmt)
        apply(prefs)
        try play.start()

        try check(AudioDeviceCreateIOProcIDWithBlock(&capProc, bh.id, capQueue) { [weak self] _, input, _, _, _ in
            self?.forward(input, fmt)
        })
        capDevice = bh.id
        try check(AudioDeviceStart(bh.id, capProc))

        let cur = defaultOutput()
        restore = cur == bh.id ? output.id : cur // cur == bh.id means a previous run crashed
        setDefaultOutput(bh.id)
    }

    func stop() {
        if restore != 0 { setDefaultOutput(restore); restore = 0 }
        if let p = capProc {
            AudioDeviceStop(capDevice, p)
            AudioDeviceDestroyIOProcID(capDevice, p)
            capProc = nil
            capQueue.sync {} // let an in-flight buffer finish before the player goes away
        }
        player.stop(); play.stop()
    }

    func apply(_ p: Prefs) {
        let types: [AVAudioUnitEQFilterType] = [.lowShelf] + [AVAudioUnitEQFilterType](repeating: .parametric, count: 6) + [.highShelf]
        for (i, b) in eq.bands.enumerated() {
            b.filterType = types[i]; b.frequency = bandFreqs[i]; b.bandwidth = 1
            b.gain = p.bands[i]; b.bypass = false
        }
        eq.globalGain = p.preamp
        eq.bypass = p.bypass
        play.mainMixerNode.outputVolume = p.volume
        let b = abs(p.balance) < 0.03 ? 0 : p.balance // dead zone so center is easy to hit
        gains = (min(1, 1 - b), min(1, 1 + b))
    }

    // shortcut: no clock-drift correction; the queue is re-primed on underrun (a brief gap
    // every ~20 min worst case). upgrade to an aggregate device if that bothers you.
    private func forward(_ input: UnsafePointer<AudioBufferList>, _ fmt: AVAudioFormat) {
        let b = input.pointee.mBuffers // BlackHole 2ch: one interleaved Float32 stereo stream
        guard let data = b.mData, b.mNumberChannels == 2 else { return }
        let src = data.assumingMemoryBound(to: Float.self)
        let n = Int(b.mDataByteSize) / (2 * MemoryLayout<Float>.size)
        guard n > 0, let c = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(n)),
              let dst = c.floatChannelData else { return }
        c.frameLength = AVAudioFrameCount(n)
        let (l, r) = gains
        for i in 0..<n { dst[0][i] = src[2 * i] * l; dst[1][i] = src[2 * i + 1] * r }

        lock.lock()
        if queued > 12 { lock.unlock(); return } // output clock slower than input: drop
        let underrun = primed && queued == 0
        if underrun { primed = false }
        lock.unlock()
        if underrun { player.stop() } // outside the lock: stop() runs completion handlers that take it

        lock.lock()
        queued += 1
        let start = !primed && queued >= 4
        if start { primed = true }
        lock.unlock()
        player.scheduleBuffer(c, completionCallbackType: .dataConsumed) { [weak self] _ in
            guard let s = self else { return }
            s.lock.lock(); s.queued -= 1; s.lock.unlock()
        }
        if start { player.play() }
    }
}

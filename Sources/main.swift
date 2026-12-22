// airpods-fixer — a tiny background agent that fixes known, never-fixed
// AirPods annoyances on macOS. No UI, no dependencies, event-driven only
// (CoreAudio property listeners: nothing runs between device changes).
//
// Fix 1 — mic guard: macOS makes the AirPods the default *input* every time
// they connect. The first app that opens the default mic (a messaging or call
// app, or even the System Settings "Sound" pane's own level meter) forces the
// Bluetooth link from A2DP (stereo AAC) to the hands-free profile (HFP, mono
// 24 kHz), so all playback sounds muffled. We keep the built-in mic as the
// default input whenever a Bluetooth mic takes over.
//
// Fix 2 — connect volume: when the AirPods become the output, set the output
// to the configured volume (default 95 %) with the balance centered, and the
// default input to full input volume (default 100 %).
//
// Fix 3 — music guard: the AirPods send "Play" on their own (put back in the
// ears, back from the iPhone) and macOS opens Apple Music when no other player
// is there to receive it. We quit Music when nobody asked for it.

import AppKit
import AudioToolbox
import CoreAudio
import Foundation

// MARK: - Configuration

struct Config {
  var volume: Float32 = 0.95  // a comfortable listening level; --volume overrides it
  var inputVolume: Float32 = 1.0  // full mic gain; --input-volume overrides it
  var setVolume = true
  var guardMic = true
  var guardMusic = true
  var dryRun = false
}

func parseConfig() -> Config {
  var config = Config()
  var args = CommandLine.arguments.dropFirst().makeIterator()
  while let arg = args.next() {
    switch arg {
    case "--volume":
      guard let raw = args.next(), let percent = Float32(raw), (0...100).contains(percent) else {
        fail("--volume expects a percentage between 0 and 100")
      }
      config.volume = percent / 100
    case "--input-volume":
      guard let raw = args.next(), let percent = Float32(raw), (0...100).contains(percent) else {
        fail("--input-volume expects a percentage between 0 and 100")
      }
      config.inputVolume = percent / 100
    case "--no-volume": config.setVolume = false
    case "--no-mic-guard": config.guardMic = false
    case "--no-music-guard": config.guardMusic = false
    case "--dry-run": config.dryRun = true
    case "--status":
      printStatus()
      exit(0)
    case "-h", "--help":
      print("""
        Usage: airpods-fixer [--volume <0-100>] [--input-volume <0-100>] [--no-volume] [--no-mic-guard] [--no-music-guard] [--dry-run] [--status]
          --volume <n>     Output volume applied when AirPods become the output (default 95)
          --input-volume <n>  Input volume of the default mic on connect (default 100)
          --no-volume      Do not touch output volume, balance or input volume
          --no-mic-guard   Let a Bluetooth mic stay the default input
          --no-music-guard  Let the AirPods open Apple Music
          --dry-run        Log what would change without changing anything
          --status         Print the current audio devices and exit
        """)
      exit(0)
    default: fail("unknown argument: \(arg) (see --help)")
    }
  }
  return config
}

func fail(_ message: String) -> Never {
  FileHandle.standardError.write(Data("airpods-fixer: \(message)\n".utf8))
  exit(2)
}

func log(_ message: String) {
  var now = time(nil)
  var utc = tm()
  gmtime_r(&now, &utc)
  var buffer = [CChar](repeating: 0, count: 32)
  strftime(&buffer, buffer.count, "%Y-%m-%dT%H:%M:%SZ", &utc)
  print("[\(String(cString: buffer))] \(message)")
  fflush(stdout)
}

// MARK: - CoreAudio helpers

let system = AudioObjectID(kAudioObjectSystemObject)

func address(
  _ selector: AudioObjectPropertySelector,
  _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
) -> AudioObjectPropertyAddress {
  AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}

/// Reads a fixed-size numeric property, or nil if the object does not have it.
func read<T: Numeric & BitwiseCopyable>(
  _ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
  _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
) -> T? {
  var addr = address(selector, scope)
  var value: T = 0
  var size = UInt32(MemoryLayout<T>.size)
  return AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr ? value : nil
}

func objectList(
  _ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
  _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
) -> [AudioObjectID] {
  var addr = address(selector, scope)
  var size: UInt32 = 0
  guard AudioObjectGetPropertyDataSize(object, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
  var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
  guard AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &ids) == noErr else { return [] }
  // The list can shrink between the two calls.
  return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
}

func allDevices() -> [AudioDeviceID] {
  objectList(system, kAudioHardwarePropertyDevices)
}

func name(_ id: AudioDeviceID) -> String {
  var addr = address(kAudioObjectPropertyName)
  var value: Unmanaged<CFString>?
  var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
  guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr, let value else {
    return "device \(id)"
  }
  return value.takeRetainedValue() as String
}

func transport(_ id: AudioDeviceID) -> UInt32 {
  read(id, kAudioDevicePropertyTransportType) ?? 0
}

func hasStreams(_ id: AudioDeviceID, _ scope: AudioObjectPropertyScope) -> Bool {
  var addr = address(kAudioDevicePropertyStreams, scope)
  var size: UInt32 = 0
  return AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr && size > 0
}

func isBluetooth(_ id: AudioDeviceID) -> Bool {
  let t = transport(id)
  return t == kAudioDeviceTransportTypeBluetooth || t == kAudioDeviceTransportTypeBluetoothLE
}

func isBuiltInInput(_ id: AudioDeviceID) -> Bool {
  transport(id) == kAudioDeviceTransportTypeBuiltIn && hasStreams(id, kAudioObjectPropertyScopeInput)
}

func defaultDevice(_ selector: AudioObjectPropertySelector) -> AudioDeviceID {
  read(system, selector) ?? 0
}

@discardableResult
func setDefaultDevice(_ selector: AudioObjectPropertySelector, _ id: AudioDeviceID) -> Bool {
  var addr = address(selector)
  var value = id
  return AudioObjectSetPropertyData(system, &addr, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &value) == noErr
}

func describe(_ id: AudioDeviceID) -> String {
  id == 0 ? "none" : "\"\(name(id))\"\(isBluetooth(id) ? " (Bluetooth)" : "")"
}

func sampleRate(_ id: AudioDeviceID) -> Float64 {
  read(id, kAudioDevicePropertyNominalSampleRate) ?? 0
}

/// Below 44.1 kHz a Bluetooth headset output is on the hands-free profile
/// (HFP): AirPods drop to 24 kHz (AAC-ELD) or 16 kHz (mSBC) in call mode.
func isCallMode(_ id: AudioDeviceID) -> Bool {
  let rate = sampleRate(id)
  return rate > 0 && rate < 44_100
}

func isRunningSomewhere(_ id: AudioDeviceID) -> Bool {
  let running: UInt32? = read(id, kAudioDevicePropertyDeviceIsRunningSomewhere)
  return running ?? 0 != 0
}

/// Names of the processes currently recording from `device` (CoreAudio
/// process objects, macOS 14+). This is how we name the app that forced the
/// AirPods into call mode, instead of digging through the unified log.
func processesRecording(from device: AudioDeviceID) -> [String] {
  objectList(system, kAudioHardwarePropertyProcessObjectList).compactMap { process in
    guard let running: UInt32 = read(process, kAudioProcessPropertyIsRunningInput), running != 0,
      objectList(process, kAudioProcessPropertyDevices, kAudioObjectPropertyScopeInput).contains(device),
      let pid: pid_t = read(process, kAudioProcessPropertyPID)
    else { return nil }
    return "\(processName(pid)) (PID \(pid))"
  }
}

/// App name for GUI apps, executable name for command-line tools.
func processName(_ pid: pid_t) -> String {
  if let app = NSRunningApplication(processIdentifier: pid), let name = app.localizedName ?? app.bundleIdentifier {
    return name
  }
  var buffer = [CChar](repeating: 0, count: 4096)
  guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return "process" }
  return URL(fileURLWithPath: String(cString: buffer)).lastPathComponent
}

/// The message holds app names, which any app chooses freely, so it is passed as
/// an argument and never becomes part of the AppleScript source. Stripping quotes
/// is not enough: a quote followed by a combining accent is another Swift character.
/// NUL is dropped because Process raises an exception on it.
func airpodsFixerNotify(_ message: String) {
  let text = String(String.UnicodeScalarView(message.unicodeScalars.filter { $0 != "\0" }))
  let task = Process()
  task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
  task.arguments = [
    "-e", "on run argv", "-e", "display notification (item 1 of argv) with title \"AirPods\"", "-e", "end run",
    "--", text,
  ]
  do { try task.run() } catch { log("could not show a notification: \(error.localizedDescription)") }
}

func printStatus() {
  let input = defaultDevice(kAudioHardwarePropertyDefaultInputDevice)
  let output = defaultDevice(kAudioHardwarePropertyDefaultOutputDevice)
  let volume = kAudioHardwareServiceDeviceProperty_VirtualMainVolume
  let inputVolume: Float32? = read(input, volume, kAudioObjectPropertyScopeInput)
  let outputVolume: Float32? = read(output, volume, kAudioObjectPropertyScopeOutput)
  let balance: Float32? = read(output, kAudioHardwareServiceDeviceProperty_VirtualMainBalance, kAudioObjectPropertyScopeOutput)
  print("Default input:  \(describe(input))\(inputVolume.map { String(format: ", input volume %.0f %%", $0 * 100) } ?? "")")
  print("Default output: \(describe(output))\(outputVolume.map { String(format: " at %.0f %%", $0 * 100) } ?? "")\(balance.map { String(format: ", balance %.2f (0.50 = centered)", $0) } ?? "")")
  for id in allDevices() {
    let dirs = [
      hasStreams(id, kAudioObjectPropertyScopeInput) ? "in" : nil,
      hasStreams(id, kAudioObjectPropertyScopeOutput) ? "out" : nil,
    ].compactMap { $0 }.joined(separator: "+")
    var line = "  - \(describe(id)) [\(dirs)] \(Int(sampleRate(id))) Hz"
    if isBluetooth(id) && hasStreams(id, kAudioObjectPropertyScopeOutput) {
      line += isCallMode(id) ? " — CALL MODE (low quality)" : " — high quality"
    }
    let recorders = processesRecording(from: id)
    if !recorders.isEmpty { line += " — recorded by \(recorders.joined(separator: ", "))" }
    print(line)
  }
}

// MARK: - Fixer

final class Fixer {
  let config: Config
  var lastOutput: AudioDeviceID
  var knownDevices: Set<AudioDeviceID>
  var burst: [DispatchWorkItem] = []

  init(config: Config) {
    self.config = config
    lastOutput = defaultDevice(kAudioHardwarePropertyDefaultOutputDevice)
    knownDevices = Set(allDevices())
  }

  func start() {
    log("started (volume \(config.setVolume ? "\(Int((config.volume * 100).rounded())) %, balance centered, input \(Int((config.inputVolume * 100).rounded())) %" : "untouched"), mic guard \(config.guardMic ? "on" : "off"), music guard \(config.guardMusic ? "on" : "off")\(config.dryRun ? ", dry run" : ""))")
    listen(kAudioHardwarePropertyDevices) { [unowned self] in self.devicesChanged() }
    listen(kAudioHardwarePropertyDefaultInputDevice) { [unowned self] in self.enforceInput() }
    listen(kAudioHardwarePropertyDefaultOutputDevice) { [unowned self] in self.outputChanged() }
    watchBluetoothDevices()
    enforceInput()
    if config.guardMusic { watchMusic() }
  }

  // MARK: Music guard
  //
  // Why: when the AirPods send "Play", bluetoothd forwards it to mediaremoted,
  // which opens com.apple.Music if no player is active. No setting turns this
  // off, and disabling rcd, the usual advice, does not help on recent macOS:
  // rcd is not involved. The launch looks the same as a manual one (Music even
  // comes to the front), except that no click or key press precedes it.

  func watchMusic() {
    NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.willLaunchApplicationNotification, object: nil, queue: nil
    ) { [unowned self] note in
      guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
        app.bundleIdentifier == "com.apple.Music", !openedByUser(),
        allDevices().contains(where: { isBluetooth($0) && hasStreams($0, kAudioObjectPropertyScopeOutput) })
      else { return }
      apply("quit Apple Music: it opened without a click or a key press") { app.forceTerminate() }
    }
  }

  /// A click or a key press within the last second. Only the age of the last
  /// event is read, never its content, so no permission is needed.
  func openedByUser() -> Bool {
    [CGEventType.leftMouseUp, .leftMouseDown, .keyDown].contains {
      CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) < 1
    }
  }

  // MARK: Call-mode watchdog
  //
  // Why: the AirPods were found stuck in call mode for over an
  // hour. The System Settings "Sound" pane had opened their mic for one second
  // and released it, yet coreaudiod kept the HFP session (SInput true) and
  // never went back to A2DP; switching the output did not help, only a
  // Bluetooth reconnection did. Finding the culprit took a manual dig through
  // the unified log. The agent now names the app the moment the AirPods mic
  // opens, and warns when call mode outlives every recorder.

  var watched: Set<AudioDeviceID> = []
  var stuckCheck: DispatchWorkItem?

  func watchBluetoothDevices() {
    let current = Set(allDevices())
    watched.formIntersection(current)  // a removed device takes its listeners with it
    for id in current.subtracting(watched) where isBluetooth(id) {
      watched.insert(id)
      if hasStreams(id, kAudioObjectPropertyScopeInput) {
        listenDevice(id, kAudioDevicePropertyDeviceIsRunningSomewhere) { [unowned self] in self.micActivity(id) }
      }
      if hasStreams(id, kAudioObjectPropertyScopeOutput) {
        listenDevice(id, kAudioDevicePropertyNominalSampleRate) { [unowned self] in self.rateChanged(id) }
        if isCallMode(id) { rateChanged(id) }
      }
    }
  }

  func listenDevice(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector, _ handler: @escaping () -> Void) {
    var addr = address(selector)
    let status = AudioObjectAddPropertyListenerBlock(id, &addr, DispatchQueue.main) { _, _ in handler() }
    if status != noErr { log("could not watch \(describe(id)) property \(selector): OSStatus \(status)") }
  }

  func micActivity(_ id: AudioDeviceID) {
    guard isRunningSomewhere(id) else {
      log("\(describe(id)) mic released")
      scheduleStuckCheck()
      return
    }
    // The process list can lag the device flag by a few ms.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
      let who = processesRecording(from: id)
      let culprit = who.isEmpty ? "an unidentified process" : who.joined(separator: ", ")
      log("\(describe(id)) mic opened by \(culprit): playback drops to call quality")
      self.notify("\(culprit) opened the AirPods mic: sound switches to call quality.")
    }
  }

  func rateChanged(_ id: AudioDeviceID) {
    let rate = Int(sampleRate(id))
    if isCallMode(id) {
      log("\(describe(id)) output in call mode (\(rate) Hz)")
      scheduleStuckCheck()
    } else {
      stuckCheck?.cancel()
      log("\(describe(id)) output back to high quality (\(rate) Hz)")
    }
  }

  /// Call mode with nobody recording any Bluetooth mic for 10 s is the stuck
  /// state: only a Bluetooth reconnection clears it.
  func scheduleStuckCheck() {
    stuckCheck?.cancel()
    let item = DispatchWorkItem { [unowned self] in
      let stuck = allDevices().filter { isBluetooth($0) && hasStreams($0, kAudioObjectPropertyScopeOutput) && isCallMode($0) }
      let recording = allDevices().contains { isBluetooth($0) && hasStreams($0, kAudioObjectPropertyScopeInput) && isRunningSomewhere($0) }
      guard let device = stuck.first, !recording else { return }
      log("\(describe(device)) stuck in call mode with no app recording")
      self.notify("AirPods stuck in call quality. Put them in the case for 10 seconds to reset.")
    }
    stuckCheck = item
    DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: item)
  }

  func notify(_ message: String) {
    if config.dryRun { log("[dry run] notification: \(message)"); return }
    airpodsFixerNotify(message)
  }

  func listen(_ selector: AudioObjectPropertySelector, _ handler: @escaping () -> Void) {
    var addr = address(selector)
    let status = AudioObjectAddPropertyListenerBlock(system, &addr, DispatchQueue.main) { _, _ in handler() }
    if status != noErr { log("could not listen to property \(selector): OSStatus \(status)") }
  }

  /// A Bluetooth output that just appeared (AirPods taken out of the case)
  /// becomes the output, as most users expect on every reconnect.
  func devicesChanged() {
    let current = Set(allDevices())
    let added = current.subtracting(knownDevices)
    knownDevices = current
    watchBluetoothDevices()
    if let headset = added.first(where: { isBluetooth($0) && hasStreams($0, kAudioObjectPropertyScopeOutput) }) {
      log("connected: \(describe(headset))")
      if defaultDevice(kAudioHardwarePropertyDefaultOutputDevice) != headset {
        apply("output -> \(describe(headset))") { setDefaultDevice(kAudioHardwarePropertyDefaultOutputDevice, headset) }
      }
      startBurst()
    }
    enforceInput()
  }

  func outputChanged() {
    let output = defaultDevice(kAudioHardwarePropertyDefaultOutputDevice)
    guard output != lastOutput else { return }
    lastOutput = output
    if isBluetooth(output) {
      logOnce("output -> \(describe(output))")
      startBurst()
    }
  }

  /// macOS (and the AirPods firmware) often re-apply their own input and
  /// volume a second or two after the connection, so we re-assert a few times
  /// over ~6 s instead of once. Only volume changes inside this window are
  /// overridden; after it, the user's own adjustments are left alone.
  func startBurst() {
    burst.forEach { $0.cancel() }
    burst = [0.0, 0.5, 1.5, 3.0, 6.0].map { delay in
      let item = DispatchWorkItem { [unowned self] in
        self.enforceInput()
        self.enforceVolume()
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
      return item
    }
  }

  func enforceVolume() {
    guard config.setVolume else { return }
    let output = defaultDevice(kAudioHardwarePropertyDefaultOutputDevice)
    if isBluetooth(output) {
      setLevel(output, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput, config.volume, "volume")
      // Centered left/right: a drifted balance makes one earbud quieter.
      setLevel(output, kAudioHardwareServiceDeviceProperty_VirtualMainBalance, kAudioObjectPropertyScopeOutput, 0.5, "balance")
    }
    let input = defaultDevice(kAudioHardwarePropertyDefaultInputDevice)
    if input != 0 && !isBluetooth(input) {
      setLevel(input, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeInput, config.inputVolume, "input volume")
    }
  }

  func setLevel(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope, _ target: Float32, _ label: String) {
    guard let current: Float32 = read(id, selector, scope), abs(current - target) > 0.005 else { return }
    apply(String(format: "%@ of %@ %.0f %% -> %.0f %%", label, describe(id), current * 100, target * 100)) {
      var addr = address(selector, scope)
      var value = target
      return AudioObjectSetPropertyData(id, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &value) == noErr
    }
  }

  func enforceInput() {
    guard config.guardMic else { return }
    let input = defaultDevice(kAudioHardwarePropertyDefaultInputDevice)
    guard isBluetooth(input) else { return }
    guard let builtIn = allDevices().first(where: isBuiltInInput) else {
      log("\(describe(input)) is the input but no built-in mic exists; leaving it")
      return
    }
    apply("input \(describe(input)) -> \(describe(builtIn))") {
      setDefaultDevice(kAudioHardwarePropertyDefaultInputDevice, builtIn)
    }
  }

  func apply(_ change: String, _ action: () -> Bool) {
    if config.dryRun { logOnce("[dry run] \(change)"); return }
    logOnce(action() ? change : "FAILED: \(change)")
  }

  var recent: Set<String> = []
  var recentStart = Date.distantPast

  /// macOS undoes the same setting several times per connection. Each fix is
  /// applied again, but written to the log only once per 10 seconds.
  func logOnce(_ message: String) {
    if Date().timeIntervalSince(recentStart) > 10 {
      recent.removeAll()
      recentStart = Date()
    }
    if recent.insert(message).inserted { log(message) }
  }
}

// MARK: - Entry point

let fixer = Fixer(config: parseConfig())
fixer.start()
var signalSources: [DispatchSourceSignal] = []
for sig in [SIGTERM, SIGINT] {
  signal(sig, SIG_IGN)
  let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
  source.setEventHandler { log("stopped"); exit(0) }
  source.resume()
  signalSources.append(source)
}
RunLoop.main.run()  // NSWorkspace notifications need a run loop; it also serves the main queue

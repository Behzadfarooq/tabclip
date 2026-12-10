// tabclip bridge: keeps this Mac's clipboard and the Android tablet's clipboard the same, over the USB cable or Wi-Fi.
// It runs scrcpy's own helper on the tablet (video and audio off, clipboard control on), so nothing is installed there.
// Started and stopped by ~/.local/bin/tabclip. Text only. Mac copies that apps mark as passwords (concealed or
// transient) are not sent; Android gives the helper no such mark, so everything copied on the tablet comes across.
// Build: swiftc -O -swift-version 5 -o bridge bridge.swift
import AppKit

let home = NSHomeDirectory()
let dir = home + "/.local/share/tabclip"
let adb = ProcessInfo.processInfo.environment["ADB"] ?? home + "/Library/Android/sdk/platform-tools/adb"
// adb's built-in network discovery misses the tablet on this Mac; with this it uses macOS's own (Bonjour) instead
let adbEnv = ProcessInfo.processInfo.environment.merging(["ADB_MDNS_OPENSCREEN": "0"]) { $1 }
let pinFile = dir + "/serial"   // the one tablet tabclip uses: saved at the first connection; edit or delete it to change tablets
let jar = "/data/local/tmp/tabclip-server.jar"   // pushed for each connection, deleted once the helper has loaded it
let pb = NSPasteboard.general
let secret: Set<NSPasteboard.PasteboardType> = [.init("org.nspasteboard.ConcealedType"), .init("org.nspasteboard.TransientType")]

// Touched on the main queue only.
var sock: Int32 = -1   // connection to the helper; -1 while the tablet is not connected
var last = ""          // the text both sides hold, so a change is not sent back to where it came from
var seen = pb.changeCount
var server: Process?
var port = ""
var target = ["-d"]    // which tablet adb talks to: the one on the cable, else the one paired for Wi-Fi

@discardableResult
func adbRun(_ args: [String]) -> String { run(adb, target + args) }

@discardableResult
func run(_ path: String, _ args: [String]) -> String {
    let p = Process(), out = Pipe()
    p.executableURL = URL(fileURLWithPath: path)
    p.environment = adbEnv
    p.arguments = args
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return "" }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}

func readFully(_ fd: Int32, _ n: Int) -> [UInt8]? {
    var buf = [UInt8](repeating: 0, count: n), got = 0
    while got < n {
        let r = buf.withUnsafeMutableBytes { read(fd, $0.baseAddress! + got, n - got) }
        if r <= 0 { return nil }
        got += r
    }
    return buf
}

func writeAll(_ fd: Int32, _ bytes: [UInt8]) {
    var sent = 0
    while sent < bytes.count {
        let r = bytes.withUnsafeBytes { write(fd, $0.baseAddress! + sent, bytes.count - sent) }
        if r <= 0 { return }
        sent += r
    }
}

func bigEndian(_ b: ArraySlice<UInt8>) -> Int { b.reduce(0) { $0 << 8 | Int($1) } }

// The last line of the log is what `tabclip` reports.
func log(_ line: String) { FileHandle.standardError.write(Data((line + "\n").utf8)) }

let maxText = (1 << 18) - 14   // the helper's message limit

func connectOnce(_ port: UInt16) -> Int32 {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    var addr = sockaddr_in()
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = port.bigEndian
    addr.sin_addr.s_addr = inet_addr("127.0.0.1")
    let connected = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    } == 0
    if connected, readFully(fd, 1) != nil { return fd }   // the helper sends one byte once it is listening
    close(fd)
    return -1
}

func stop() {
    if sock >= 0 { close(sock); sock = -1 }   // the helper on the tablet exits when this closes
    server?.terminate(); server = nil
    if !port.isEmpty { adbRun(["forward", "--remove", "tcp:" + port]); port = "" }
}

// Tablet → Mac (main queue).
func fromTablet(_ text: String) {
    guard text != last else { return }
    last = text
    pb.clearContents()
    pb.setString(text, forType: .string)
    seen = pb.changeCount
}

// Mac → tablet: macOS has no clipboard-changed event, so the change counter is checked twice a second (main queue).
func checkMac() {
    guard pb.changeCount != seen else { return }
    seen = pb.changeCount
    guard sock >= 0, Set(pb.types ?? []).isDisjoint(with: secret),
          let text = pb.string(forType: .string), text != last else { return }
    last = text
    var data = Array(text.utf8.prefix(maxText))
    if data.count == maxText {   // cut whole characters only: drop a trailing partial UTF-8 sequence
        while let b = data.last, b & 0xC0 == 0x80 { data.removeLast() }
        if let b = data.last, b >= 0xC0 { data.removeLast() }
    }
    let n = UInt32(data.count)
    // SET_CLIPBOARD (9), sequence 0 (no reply wanted), paste off, length, text
    let head: [UInt8] = [9, 0, 0, 0, 0, 0, 0, 0, 0, 0, UInt8(n >> 24), UInt8(n >> 16 & 0xff), UInt8(n >> 8 & 0xff), UInt8(n & 0xff)]
    writeAll(sock, head + data)
}

// The tablet to use: one on the USB cable first, else one paired for Wi-Fi (Android's Wireless debugging), which adb
// finds and connects to by itself once paired.
func pinned() -> String { (try? String(contentsOfFile: pinFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }

func pickTablet() -> (args: [String], way: String)? {
    let pin = pinned()
    let lines = adbRun(["devices", "-l"]).split(separator: "\n").map { $0.split(separator: " ").map(String.init) }
    let ready = lines.filter { $0.count > 1 && $0[1] == "device" && (pin.isEmpty || $0[0] == pin || $0[0].hasPrefix("adb-" + pin + "-")) }
    if let usb = ready.first(where: { $0.contains { $0.hasPrefix("usb:") } }) { return (["-s", usb[0]], "USB") }
    if let wifi = ready.first(where: { $0[0].contains("_adb-tls-connect") }) { return (["-s", wifi[0]], "Wi-Fi") }
    return nil
}

// One connection: wait for the tablet, start the helper, read its clipboard changes until the tablet or the helper goes away.
func session() {
    log("waiting for the tablet")
    target = []
    var way = "", tries = 0
    while target.isEmpty {
        if let t = pickTablet() { target = t.args; way = t.way; break }
        tries += 1
        // macOS sees the tablet on the cable but adb's server has lost it (it does after a USB drop); only a fresh server finds it again
        let pin = pinned()
        if tries % 5 == 0, !pin.isEmpty, run("/usr/sbin/ioreg", ["-p", "IOUSB", "-l", "-w0"]).contains("\"USB Serial Number\" = \"\(pin)\"") {
            log("the tablet is on the cable but adb lost it, restarting adb")
            adbRun(["kill-server"])
        }
        sleep(2)
    }
    let scid = String(format: "%08x", UInt32.random(in: 1..<0x7fff_ffff))
    adbRun(["push", dir + "/scrcpy-server", jar])
    let s = Process()
    s.executableURL = URL(fileURLWithPath: adb)
    s.environment = adbEnv
    s.arguments = target + ["shell", "CLASSPATH=" + jar, "app_process", "/", "com.genymobile.scrcpy.Server", "5.0.1", "scid=" + scid,
                   "log_level=warn", "tunnel_forward=true", "video=false", "audio=false", "control=true",
                   "power_on=false", "send_device_meta=false", "cleanup=false"]   // no clean-up process: nothing is changed to undo
    try? s.run()
    DispatchQueue.main.sync { server = s }   // recorded at once, so `tabclip off` mid-start still cleans up
    let p = adbRun(["forward", "tcp:0", "localabstract:scrcpy_" + scid])
    DispatchQueue.main.sync { port = p }
    var fd: Int32 = -1
    for _ in 0..<50 where fd < 0 {
        fd = connectOnce(UInt16(p) ?? 0)
        if fd < 0 { usleep(200_000) }
    }
    adbRun(["shell", "rm", "-f", jar])
    DispatchQueue.main.sync { sock = fd }
    if fd >= 0 {
        log("connected over " + way)
        if !FileManager.default.fileExists(atPath: pinFile) {
            try? adbRun(["shell", "getprop", "ro.serialno"]).write(toFile: pinFile, atomically: true, encoding: .utf8)
        }
    }
    if fd >= 0 && way == "Wi-Fi" {
        Thread {   // a cable plugged in later wins: end this Wi-Fi connection, and the next one uses USB
            while DispatchQueue.main.sync(execute: { sock }) == fd, pickTablet()?.way != "USB" { sleep(3) }
            if DispatchQueue.main.sync(execute: { sock }) == fd { shutdown(fd, SHUT_RDWR) }
        }.start()
    }
    loop: while fd >= 0, let type = readFully(fd, 1)?.first {
        switch type {
        case 0:   // CLIPBOARD: length, text
            guard let h = readFully(fd, 4), bigEndian(h[...]) <= 1 << 18,
                  let t = readFully(fd, bigEndian(h[...])) else { break loop }
            let text = String(decoding: t, as: UTF8.self)
            DispatchQueue.main.async { fromTablet(text) }
        case 1:   // ACK_CLIPBOARD: sequence
            guard readFully(fd, 8) != nil else { break loop }
        case 2:   // UHID_OUTPUT: id, size, data
            guard let h = readFully(fd, 4), readFully(fd, bigEndian(h[2...])) != nil else { break loop }
        default:
            break loop
        }
    }
    DispatchQueue.main.sync { stop() }
}

signal(SIGPIPE, SIG_IGN)
var signalSources: [DispatchSourceSignal] = []
for sig in [SIGTERM, SIGINT] {
    signal(sig, SIG_IGN)
    let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
    src.setEventHandler { stop(); exit(0) }
    src.resume()
    signalSources.append(src)
}
let timer = DispatchSource.makeTimerSource(queue: .main)
timer.schedule(deadline: .now(), repeating: .milliseconds(500), leeway: .milliseconds(200))
timer.setEventHandler(handler: checkMac)
timer.resume()
Thread { while true { session(); sleep(2) } }.start()
dispatchMain()

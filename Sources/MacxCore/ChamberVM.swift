import Darwin
import Foundation
import Virtualization

/// What the agent printed on the chamber's console, split at its markers.
public struct ChamberConsole: Sendable, Equatable {
    public var ready: Bool
    public var trace: String
    public var output: String
    /// The agent got to the end (the trace wasn't cut off by the time limit).
    public var complete: Bool
    /// What the network stand-ins wrote down (`ChamberRequest.parse`) and the waits the sleep stand-in skipped.
    public var requests: String = ""
    public var sleeps: String = ""

    public static func parse(_ text: String) -> ChamberConsole {
        let lines = text.split(whereSeparator: \.isNewline).map(String.init)
        func section(_ start: String, _ end: String, trimming: CharacterSet = .whitespacesAndNewlines) -> (String, Bool) {
            // The last copy: the agent prints its sections after everything else is killed, so an earlier copy is the
            // sample's forgery.
            guard let s = lines.lastIndex(of: start) else { return ("", false) }
            let rest = lines[(s + 1)...]
            let e = rest.firstIndex(of: end)
            let body = rest[..<(e ?? rest.endIndex)].joined(separator: "\n").trimmingCharacters(in: trimming)
            return (body, e != nil)
        }
        let (trace, traceDone) = section("==MACX-TRACE==", "==MACX-END==")
        let (output, _) = section("==MACX-OUTPUT==", "==MACX-OUTPUT-END==")
        // Tab-separated records: a record's empty last fields are tabs, which must survive.
        let (requests, _) = section("==MACX-REQUESTS==", "==MACX-REQUESTS-END==", trimming: .newlines)
        let (sleeps, _) = section("==MACX-SLEEPS==", "==MACX-SLEEPS-END==", trimming: .newlines)
        return ChamberConsole(
            ready: lines.contains("==MACX-READY=="), trace: trace, output: output, complete: traceDone, requests: requests, sleeps: sleeps)
    }
}

/// Boots the light chamber: Apple's Virtualization framework, the raw kernel and a per-run initramfs, one CPU,
/// 768 MB, one console port and an entropy device. No disk, no network device, no shared folder. The VM is
/// thrown away when the agent powers off or the time limit passes.
public enum ChamberVM {
    public enum Problem: Error, CustomStringConvertible {
        case needsEntitlement
        case needsNewerMacOS
        case configuration(String)
        case startFailed(String)

        public var description: String {
            switch self {
            case .needsEntitlement:
                "This macx can't start virtual machines: it needs the Virtualization entitlement. Use the installed macx (scripts/install.sh signs it with the entitlement)."
            case .needsNewerMacOS: "The detonation chamber needs macOS 12 or later."
            case .configuration(let why): "The chamber's VM setup was refused: \(why)"
            case .startFailed(let why): "The chamber didn't start: \(why)"
            }
        }
    }

    public struct Run: Sendable {
        public var console: ChamberConsole
        public var seconds: Double
        public var stoppedByTimeLimit: Bool
    }

    /// `onReady` is called once, when the guest prints its ready line: booting is over and the sample starts.
    public static func run(
        kernel: URL, initramfs: Data, timeLimit: TimeInterval, onReady: (@Sendable () -> Void)? = nil
    ) throws -> Run {
        guard #available(macOS 12, *) else { throw Problem.needsNewerMacOS }
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("macx-chamber-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: tmp) }
        let initrd = tmp.appendingPathComponent("initramfs.cpio")
        try initramfs.write(to: initrd)

        let boot = VZLinuxBootLoader(kernelURL: kernel)
        boot.initialRamdiskURL = initrd
        boot.commandLine = "console=hvc0 quiet loglevel=0 rdinit=/init"
        let config = VZVirtualMachineConfiguration()
        config.bootLoader = boot
        config.platform = VZGenericPlatformConfiguration()
        config.cpuCount = 1
        config.memorySize = 768 * 1024 * 1024
        let pipe = Pipe()
        let port = VZVirtioConsoleDeviceSerialPortConfiguration()
        port.attachment = VZFileHandleSerialPortAttachment(fileHandleForReading: nil, fileHandleForWriting: pipe.fileHandleForWriting)
        config.serialPorts = [port]
        config.entropyDevices = [VZVirtioEntropyDeviceConfiguration()]
        do {
            try config.validate()
        } catch {
            if error.localizedDescription.contains("com.apple.security.virtualization") { throw Problem.needsEntitlement }
            throw Problem.configuration(error.localizedDescription)
        }

        let collected = Collector()
        pipe.fileHandleForReading.readabilityHandler = { handle in
            collected.append(handle.availableData)
            if let onReady, collected.markReady() { onReady() }
        }
        let queue = DispatchQueue(label: "macx.chamber.vm")
        let state = RunState()
        let started = Date()
        let vm = queue.sync { VZVirtualMachine(configuration: config, queue: queue) }
        let delegate = Delegate(state: state)
        queue.sync {
            vm.delegate = delegate
            vm.start { result in
                if case .failure(let e) = result { state.finish(error: e.localizedDescription) }
            }
        }
        if !state.wait(timeout: timeLimit) {
            state.timedOut = true
            queue.sync { if vm.canStop { vm.stop { _ in state.finish(error: nil) } } else { state.finish(error: nil) } }
            _ = state.wait(timeout: 10)
        }
        pipe.fileHandleForReading.readabilityHandler = nil
        Thread.sleep(forTimeInterval: 0.2)
        collected.append(pipe.fileHandleForReading.availableDataIfAny())
        if let e = state.error, !state.timedOut, collected.text.isEmpty { throw Problem.startFailed(e) }
        _ = delegate
        return Run(
            console: ChamberConsole.parse(collected.text), seconds: Date().timeIntervalSince(started), stoppedByTimeLimit: state.timedOut)
    }

    final class Collector: @unchecked Sendable {
        let lock = NSLock()
        var data = Data()
        func append(_ d: Data) { lock.withLock { data.append(d.prefix(max(0, 30_000_000 - data.count))) } }
        var readySeen = false
        /// True once, the first time the ready line is in the console.
        func markReady() -> Bool {
            lock.withLock {
                guard !readySeen, data.range(of: Data("==MACX-READY==".utf8)) != nil else { return false }
                readySeen = true
                return true
            }
        }
        var text: String { lock.withLock { String(decoding: data, as: UTF8.self) } }
    }

    final class RunState: @unchecked Sendable {
        let done = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var finished = false
        var error: String?
        var timedOut = false
        func finish(error: String?) {
            lock.withLock {
                guard !finished else { return }
                finished = true
                self.error = error
                done.signal()
            }
        }
        func wait(timeout: TimeInterval) -> Bool { done.wait(timeout: .now() + timeout) == .success }
    }

    final class Delegate: NSObject, VZVirtualMachineDelegate {
        let state: RunState
        init(state: RunState) { self.state = state }
        func guestDidStop(_ virtualMachine: VZVirtualMachine) { state.finish(error: nil) }
        func virtualMachine(_ virtualMachine: VZVirtualMachine, didStopWithError error: Error) {
            state.finish(error: error.localizedDescription)
        }
    }
}

extension FileHandle {
    /// Whatever is waiting, without blocking when nothing is.
    func availableDataIfAny() -> Data {
        var out = Data()
        let fd = fileDescriptor
        let flags = fcntl(fd, F_GETFL)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        var buf = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = Darwin.read(fd, &buf, buf.count)
            if n <= 0 { break }
            out.append(contentsOf: buf[0..<n])
        }
        _ = fcntl(fd, F_SETFL, flags)
        return out
    }
}

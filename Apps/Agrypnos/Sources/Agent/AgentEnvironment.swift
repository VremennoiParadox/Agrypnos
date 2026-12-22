import Darwin
import Foundation

#if canImport(AgrypnosCore)
import AgrypnosCore
#endif

/// The session-folder variables each running agent was started with. Agrypnos runs from launchd and
/// never sees the shell's exports, so a `CLAUDE_CONFIG_DIR` set in .zshrc is only visible here.
enum AgentEnvironment {
    static func environments(for processes: [ProcessRecord]) -> [[String: String]] {
        var seen: [[String: String]] = []
        for process in processes where AgentKindClassifier.classify(processName: process.name, executable: process.executable) != nil {
            let env = variables(pid: pid_t(process.pid), keys: SessionFileLayout.environmentKeys)
            if !env.isEmpty, !seen.contains(env) { seen.append(env) }
        }
        return seen
    }

    /// `KERN_PROCARGS2` for an own-user process. macOS leaves the environment out for its own system
    /// binaries; agents (node, bun, native CLIs) include it.
    static func variables(pid: pid_t, keys: [String]) -> [String: String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [:] }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return [:] }
        return variables(procargs: Array(buffer.prefix(size)), keys: keys)
    }

    /// Layout: argc (Int32), exec path, NUL padding, argc arguments, then `KEY=value` entries.
    static func variables(procargs buffer: [UInt8], keys: [String]) -> [String: String] {
        let size = buffer.count
        guard size > MemoryLayout<Int32>.size else { return [:] }
        let argc = Int(buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        var index = MemoryLayout<Int32>.size
        func skipString() { while index < size, buffer[index] != 0 { index += 1 } }
        skipString()                                                  // exec path
        while index < size, buffer[index] == 0 { index += 1 }         // padding
        for _ in 0..<argc { skipString(); index += 1 }                 // argv
        var found: [String: String] = [:]
        while index < size {
            let start = index
            skipString()
            // A process that renamed itself leaves blanks here, in front of its environment.
            guard index > start else { index += 1; continue }
            let entry = String(decoding: buffer[start..<index], as: UTF8.self)
            if let equals = entry.firstIndex(of: "="), keys.contains(String(entry[..<equals])) {
                let value = String(entry[entry.index(after: equals)...])
                if !value.isEmpty { found[String(entry[..<equals])] = value }
            }
            index += 1
        }
        return found
    }
}

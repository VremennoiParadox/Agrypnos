public struct ProcessRecord: Equatable, Sendable {
    public var pid: Int
    public var cpuPercent: Double
    public var name: String
    /// Lets a command the agent started count toward that agent's CPU.
    public var parentPID: Int?
    /// argv[0] from `ps -o comm=`, spaces kept. Nil when that read missed this process.
    public var executable: String?

    public init(pid: Int, cpuPercent: Double, name: String, parentPID: Int? = nil, executable: String? = nil) {
        self.pid = pid
        self.cpuPercent = cpuPercent
        self.name = name
        self.parentPID = parentPID
        self.executable = executable
    }
}

public enum ProcessTableParser: Sendable {
    /// Parses `ps -axo pid= -o ppid= -o pcpu= -o args=` (pid, parent, cpu, rest is command). Never log `name`.
    public static func parse(stdout: String) -> [ProcessRecord] {
        stdout.split(whereSeparator: \.isNewline).compactMap(parseLine)
    }

    /// Parses `ps -axo pid= -o comm=` into argv[0] by pid. `comm` is last, so it keeps its spaces.
    public static func parseExecutables(stdout: String) -> [Int: String] {
        var result: [Int: String] = [:]
        for line in stdout.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let parts = trimmed.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count == 2, let pid = Int(parts[0]) else { continue }
            result[pid] = parts[1].trimmingCharacters(in: .whitespaces)
        }
        return result
    }

    static func parseLine(_ line: Substring) -> ProcessRecord? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.split(maxSplits: 3, whereSeparator: { $0 == " " || $0 == "\t" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard parts.count == 4, let pid = Int(parts[0]), let parent = Int(parts[1]), let cpu = Double(parts[2]) else {
            return nil
        }
        return ProcessRecord(pid: pid, cpuPercent: cpu, name: parts[3], parentPID: parent)
    }
}

import Foundation

extension String {
    func string(at atIndex: Int) -> String {
        guard !isEmpty else { return self }

        let offset = max(min(count - 1, atIndex), 0)

        return String(self[index(startIndex, offsetBy: offset)])
    }
}

extension String {
    func runCommand(
        requireSudo: Bool,
        completion: @escaping (_ output: String, _ errorOutput: String, _ exitCode: Int32) -> Void
    ) {
        let process = Process()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()

        if requireSudo {
            let escaped = self
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            let appleScript = """
            do shell script "\(escaped)" with administrator privileges
            """
            process.launchPath = "/usr/bin/osascript"
            process.arguments = ["-e", appleScript]
        } else {
            process.launchPath = "/bin/bash"
            process.arguments = ["-c", self]
        }

        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let group = DispatchGroup()
        let lock = NSLock()
        var outputData = Data()
        var errorData = Data()

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            lock.withLock { outputData = data }
            group.leave()
        }

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            lock.withLock { errorData = data }
            group.leave()
        }

        process.terminationHandler = { proc in
            group.notify(queue: .main) {
                let (out, err) = lock.withLock { (outputData, errorData) }
                let output = String(data: out, encoding: .utf8) ?? ""
                let errorOutput = String(data: err, encoding: .utf8) ?? ""
                let exitCode = proc.terminationStatus
                completion(output, errorOutput, exitCode)
            }
        }

        do {
            try process.run()
        } catch {
            try? stdoutPipe.fileHandleForWriting.close()
            try? stderrPipe.fileHandleForWriting.close()
            DispatchQueue.main.async {
                completion("", "Process failed to start: \(error)", -1)
            }
        }
    }
}

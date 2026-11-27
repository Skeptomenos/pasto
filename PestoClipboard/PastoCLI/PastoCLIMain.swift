import Darwin
import Foundation

@main
struct PastoCLIMain {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        let result = PastoCLIRunner.run(arguments: args)

        if let binary = result.stdoutBinary {
            FileHandle.standardOutput.write(binary)
        } else if !result.stdout.isEmpty, let data = result.stdout.data(using: .utf8) {
            FileHandle.standardOutput.write(data)
        }

        if !result.stderr.isEmpty, let errData = result.stderr.data(using: .utf8) {
            FileHandle.standardError.write(errData)
        }

        Darwin.exit(result.exitCode)
    }
}

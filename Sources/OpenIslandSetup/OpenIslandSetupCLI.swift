import Foundation
import OpenIslandCore

@main
struct OpenIslandSetupCLI {
    static func main() {
        do {
            let command = try OpenIslandSetupCommand(arguments: Array(CommandLine.arguments.dropFirst()))
            for line in try command.run() {
                print(line)
            }
        } catch let error as OpenIslandSetupError {
            fputs("error: \(error.localizedDescription)\n", stderr)
            exit(1)
        } catch {
            fputs("error: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }
}

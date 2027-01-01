import Foundation
import CheapshotCLI
import CheapshotCore

@main
struct Main {
    static func main() async {
        // Tall images and PDFs are read by a few copies of this binary at once (CheapshotCore's VisionPool).
        // Started from the path the kernel ran, not argv[0], which a caller can set to anything.
        var size: UInt32 = 0
        _NSGetExecutablePath(nil, &size)
        var path = [CChar](repeating: 0, count: Int(size))
        if _NSGetExecutablePath(&path, &size) == 0 { VisionPool.shared = VisionPool(executable: String(cString: path)) }
        let code = await CLI.run(arguments: Array(CommandLine.arguments.dropFirst()),
                                 io: CLIIO.standard.calledAs(CommandLine.arguments.first))
        exit(code)
    }
}

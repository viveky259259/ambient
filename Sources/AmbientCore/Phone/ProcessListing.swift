import Foundation

/// Reads `ps -o pid=,stat= -t <tty>`. The processes in a terminal's foreground group, the ones that get what is typed
/// there, carry `+` in their state.
public enum ProcessListing {
    public static func foreground(_ listing: String) -> Set<Int32> {
        var pids = Set<Int32>()
        for line in listing.split(separator: "\n") {
            let fields = line.split(separator: " ", omittingEmptySubsequences: true)
            guard fields.count >= 2, let pid = Int32(fields[0]), fields[1].contains("+") else { continue }
            pids.insert(pid)
        }
        return pids
    }
}

import Darwin
import Foundation

extension Process {
    private typealias ChangeDirectory = @convention(c) (UnsafePointer<CChar>) -> Int32
    private typealias RestoreDirectory = @convention(c) (Int32) -> Int32

    /// Runs `body` with this thread's current folder set to `/`. Create and launch a `Process` for a system tool inside.
    ///
    /// Foundation opens the current folder when a `Process` is created and launched, even with `currentDirectoryURL`
    /// set. In Documents, Desktop or Downloads without Full Disk Access that asks for privacy access and waits for the
    /// answer. Only this thread's folder moves (`pthread_chdir_np`, looked up like the other calls macOS keeps out of
    /// its headers; without it `body` just runs). Not for programs the user asked to run, which belong in their folder.
    public static func fromRootFolder<T>(_ body: () throws -> T) rethrows -> T {
        let anyImage = UnsafeMutableRawPointer(bitPattern: -2)
        guard let change = dlsym(anyImage, "pthread_chdir_np"), let restore = dlsym(anyImage, "pthread_fchdir_np") else {
            return try body()
        }
        let moved = unsafeBitCast(change, to: ChangeDirectory.self)("/") == 0
        // -1: back to following the process's folder.
        defer { if moved { _ = unsafeBitCast(restore, to: RestoreDirectory.self)(-1) } }
        return try body()
    }
}

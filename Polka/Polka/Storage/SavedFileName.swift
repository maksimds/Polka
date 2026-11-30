import Foundation

/// The name a file Polka saves into a folder of yours gets (see `FileSaver`): its own,
/// or, when that's taken, the first free numbered one, as Finder numbers copies.
enum SavedFileName {
    /// `name` for the first attempt, then "photo 2.jpg", "photo 3.jpg" and so on. The
    /// number goes before an extension macOS knows a type by, so "Notes v1.2" becomes
    /// "Notes v1.2 2", and a folder's name is numbered whole, whatever it ends in.
    /// `attempt` counts from 1.
    static func name(_ name: String, isFolder: Bool, attempt: Int) -> String {
        guard attempt > 1 else { return name }
        let fileExtension = isFolder ? "" : FileRenaming.realExtension(of: name)
        guard !fileExtension.isEmpty else { return "\(name) \(attempt)" }
        let base = String(name.dropLast(fileExtension.count + 1))
        // ".jpg" alone is all extension: number it whole.
        guard !base.isEmpty else { return "\(name) \(attempt)" }
        return "\(base) \(attempt).\(fileExtension)"
    }
}

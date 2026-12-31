import Foundation

/// A speech model found in Orca's `speech-models/` folder.
public struct InstalledModel: Equatable, Sendable {
    /// The model's folder name, e.g. `parakeet-tdt-0.6b-v3-int8`. This is what Orca stores as `sttModel`.
    public let folderName: String
    /// `general.name` from the GGUF header, else the folder name.
    public let displayName: String
    public let fileURL: URL
    /// `stt.variant` from the GGUF header, if any.
    public let variant: String?

    public init(folderName: String, displayName: String, fileURL: URL, variant: String? = nil) {
        self.folderName = folderName
        self.displayName = displayName
        self.fileURL = fileURL
        self.variant = variant
    }
}

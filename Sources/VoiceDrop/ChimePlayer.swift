import AppKit
import VoiceDropCore

/// Plays the Quick Mode tones: macOS system sounds, at the chosen volume.
@MainActor
final class ChimePlayer {
    private var cache: [String: NSSound] = [:]

    /// False if the sound could not be loaded or started.
    @discardableResult
    func play(_ name: String, volume: Double) -> Bool {
        guard let sound = sound(named: name) else { return false }
        // The same sound again (a quick second drop): restart it instead of skipping.
        if sound.isPlaying { sound.stop() }
        sound.volume = Float(volume)
        return sound.play()
    }

    private func sound(named name: String) -> NSSound? {
        if let cached = cache[name] { return cached }
        // Only names from the list reach here, so the path stays inside the system folder.
        guard ChimeSettings.sounds.contains(name),
              let sound = NSSound(contentsOfFile: "/System/Library/Sounds/\(name).aiff", byReference: true) else { return nil }
        cache[name] = sound
        return sound
    }
}

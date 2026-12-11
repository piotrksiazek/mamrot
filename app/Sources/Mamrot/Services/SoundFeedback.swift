import AppKit

enum SoundFeedback {
    static func playStart() {
        play(name: "Tink", volume: 0.35)
    }

    static func playStop() {
        play(name: "Pop", volume: 0.35)
    }

    static func playCancel() {
        play(name: "Basso", volume: 0.25)
    }

    private static func play(name: String, volume: Float) {
        guard let sound = NSSound(named: NSSound.Name(name)) else { return }
        sound.volume = volume
        sound.play()
    }
}

import CoreGraphics
import Foundation
import BabyLogKit

enum VoicePresentationHost: Equatable {
    case dock
    case chat
}

/// Isolated observable for live microphone metering so waveform updates don't re-render the full app.
@MainActor
final class VoiceLevelMeter: ObservableObject {
    @Published var level: Float = 0
}

/// The only recording session. The dock and the chat composer both call it.
@MainActor
final class VoiceSession: ObservableObject {
    @Published private(set) var machine = VoiceCaptureMachine()
    @Published private(set) var host: VoicePresentationHost = .dock
    @Published var editorText = ""
    let levelMeter = VoiceLevelMeter()
    private let speech = SpeechTranscriber()
    private var operation = 0
    private var awaitingPermission = false
    private var releasedDuringPermission = false

    var level: Float { levelMeter.level }

    var isPresented: Bool {
        switch machine.phase {
        case .idle: return false
        case .holding, .recording, .denied, .interrupted, .editing: return true
        }
    }

    var isCapturing: Bool {
        machine.phase == .holding || machine.phase == .recording
    }

    func pressDown(language: ResolvedLanguage = .zh, host: VoicePresentationHost = .dock) {
        let effect = machine.pressDown()
        if effect == .beginCapture {
            self.host = host
        }
        publish()
        guard effect == .beginCapture else { return }
        operation += 1
        let token = operation
        speech.onLevel = { [weak self] value in
            self?.levelMeter.level = value
        }
        speech.onInterrupted = { [weak self] in
            guard let self, self.operation == token else { return }
            self.operation += 1
            self.awaitingPermission = false
            self.releasedDuringPermission = false
            self.levelMeter.level = 0
            _ = self.machine.interrupted()
            self.publish()
        }
        Task { await begin(language: language, token: token) }
    }

    func move(_ translationY: CGFloat) {
        _ = machine.move(translationY)
        publish()
    }

    func release() {
        if awaitingPermission {
            releasedDuringPermission = true
            return
        }
        let effect = machine.release()
        publish()
        switch effect {
        case .stopForEdit:
            let token = operation
            Task { await finishIntoEditor(token: token) }
        case .discard:
            operation += 1
            speech.cancel()
            levelMeter.level = 0
            editorText = ""
        default:
            break
        }
    }

    func setTranscript(_ text: String) {
        machine.setTranscript(text)
        publish()
    }

    func confirm() -> String? {
        let effect = machine.confirm()
        publish()
        editorText = ""
        levelMeter.level = 0
        if case .send(let text) = effect { return text }
        return nil
    }

    func discard() {
        _ = machine.discardEdit()
        operation += 1
        awaitingPermission = false
        releasedDuringPermission = false
        speech.cancel()
        levelMeter.level = 0
        editorText = ""
        publish()
    }

    private func begin(language: ResolvedLanguage, token: Int) async {
        guard operation == token, machine.phase == .holding else { return }
        let needsPrompt = !SpeechTranscriber.hasPermissions
        awaitingPermission = needsPrompt
        releasedDuringPermission = false
        let started = await speech.start(language: language)
        awaitingPermission = false
        guard operation == token else { return }
        if releasedDuringPermission {
            releasedDuringPermission = false
            speech.cancel()
            levelMeter.level = 0
            if started == nil {
                _ = machine.captureDenied()
            } else {
                _ = machine.discardEdit()
            }
            publish()
            return
        }
        guard machine.phase == .holding else {
            speech.cancel()
            levelMeter.level = 0
            return
        }
        guard started != nil else {
            _ = machine.captureDenied()
            levelMeter.level = 0
            publish()
            return
        }
        _ = machine.captureReady()
        publish()
    }

    private func finishIntoEditor(token: Int) async {
        guard operation == token, machine.phase == .editing else { return }
        let text = await speech.stop() ?? ""
        guard operation == token, machine.phase == .editing else { return }
        levelMeter.level = 0
        editorText = text
        machine.setTranscript(text)
        publish()
    }

    private func publish() {
        machine = machine
    }
}

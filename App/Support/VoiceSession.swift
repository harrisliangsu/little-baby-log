import CoreGraphics
import Foundation
import BabyLogKit

/// The only recording session. The dock and the chat composer both call it.
@MainActor
final class VoiceSession: ObservableObject {
    @Published private(set) var machine = VoiceCaptureMachine()
    @Published private(set) var level: Float = 0
    @Published var editorText = ""
    private let speech = SpeechTranscriber()
    private var operation = 0

    var isPresented: Bool {
        switch machine.phase {
        case .idle: return false
        case .holding, .recording, .denied, .interrupted, .editing: return true
        }
    }

    var isCapturing: Bool {
        machine.phase == .holding || machine.phase == .recording
    }

    func pressDown(language: ResolvedLanguage = .zh) {
        let effect = machine.pressDown()
        publish()
        guard effect == .beginCapture else { return }
        operation += 1
        let token = operation
        speech.onLevel = { [weak self] value in
            self?.level = value
        }
        Task { await begin(language: language, token: token) }
    }

    func move(_ translationY: CGFloat) {
        _ = machine.move(translationY)
        publish()
    }

    func release() {
        let effect = machine.release()
        publish()
        switch effect {
        case .stopForEdit:
            let token = operation
            Task { await finishIntoEditor(token: token) }
        case .discard:
            operation += 1
            speech.cancel()
            level = 0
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
        level = 0
        if case .send(let text) = effect { return text }
        return nil
    }

    func discard() {
        _ = machine.discardEdit()
        operation += 1
        speech.cancel()
        level = 0
        editorText = ""
        publish()
    }

    private func begin(language: ResolvedLanguage, token: Int) async {
        guard operation == token, machine.phase == .holding else { return }
        let started = await speech.start(language: language)
        guard operation == token else { return }
        guard machine.phase == .holding else {
            speech.cancel()
            level = 0
            return
        }
        guard started != nil else {
            _ = machine.captureDenied()
            level = 0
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
        level = 0
        editorText = text
        machine.setTranscript(text)
        publish()
    }

    private func publish() {
        machine = machine
    }
}

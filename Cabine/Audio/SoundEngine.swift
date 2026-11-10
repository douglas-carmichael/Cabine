//
//  SoundEngine.swift
//  Cabine
//
//  Owns the audio graph: one source node running the synthesiser, plus speech for station announcements.
//

import Foundation
import AVFAudio
import AVFoundation

@MainActor
final class SoundEngine {
    var volume: Float = 0.8
    var announcementsEnabled = true
    /// Silences the synthesiser immediately (the game may stop sending updates while it is paused or hidden).
    var isMuted = false {
        didSet { updateSilence() }
    }
    /// True while the game's window is hidden. Nothing is drawn then, so the game stands still and sends no
    /// updates: its sound stops with it rather than holding the last frame's, whether or not the service pauses.
    var isHidden = false {
        didSet { updateSilence() }
    }
    private var isSilent: Bool { isMuted || isHidden }
    private var configurationObserver: (any NSObjectProtocol)?

    private let engine = AVAudioEngine()
    private var synth: Synth?
    private let speech = AVSpeechSynthesizer()
    private let voice = AVSpeechSynthesisVoice(language: "fr-FR")

    init() {
        let hardwareRate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        let sampleRate = hardwareRate > 0 ? hardwareRate : 48_000
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2) else { return }
        let synth = Synth(sampleRate: sampleRate)
        let node = AVAudioSourceNode(format: format, renderBlock: synth.makeRenderBlock())
        engine.attach(node)
        do {
            try engine.connectNode(node, to: engine.mainMixerNode, format: format)
            try engine.start()
            self.synth = synth
            // The engine stops when the output device changes (headphones, AirPlay…): start it again.
            configurationObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.engine.isRunning else { return }
                    try? self.engine.start()
                }
            }
        } catch {
            // The game is fully playable without sound; leave the synthesiser detached.
            self.synth = nil
        }
    }

    /// Copies this frame's sound state to the synthesiser and plays any one-shots the game raised.
    func update(from game: Game) {
        let s = game.sound
        if let synth {
            synth.set(.speed, s.speed)
            synth.set(.effort, s.effort)
            synth.set(.brake, s.brakeCylinder)
            synth.set(.horn, s.horn ? 1 : 0)
            synth.set(.alarm, s.alarm ? 1 : 0)
            synth.set(.buzzer, s.doorBuzzer ? 1 : 0)
            synth.set(.compressor, s.compressor ? 1 : 0)
            synth.set(.station, s.inStation)
            synth.set(.curvature, s.curvature)
            synth.set(.volume, volume)
            synth.set(.mute, s.paused || isSilent ? 1 : 0)
            if game.pendingClicks > 0 { synth.fire(.click) }
        }
        game.pendingClicks = 0
        for cue in game.pendingSounds {
            switch cue {
            case .doorOpen: synth?.fire(.doorOpen)
            case .doorClose: synth?.fire(.doorClose)
            case .doorLocked: synth?.fire(.doorLock)
            case .emergencyVent: synth?.fire(.vent)
            case .brakeRelease: synth?.fire(.release)
            case .chime: synth?.fire(.chime)
            case .departureBell, .warningBeep: synth?.fire(.bell)
            case let .announce(text): announce(text)
            case .doorBuzzer, .alarm, .alarmStop: break      // continuous sounds follow the state above
            }
        }
        game.pendingSounds.removeAll(keepingCapacity: true)
    }

    private func updateSilence() {
        synth?.set(.mute, isSilent ? 1 : 0)
        if isSilent, speech.isSpeaking { speech.pauseSpeaking(at: .immediate) }
        if !isSilent, speech.isPaused { speech.continueSpeaking() }
    }

    private func announce(_ text: String) {
        guard announcementsEnabled, volume > 0.02 else { return }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.94
        utterance.volume = min(1, volume * 0.85)
        speech.speak(utterance)
    }
}

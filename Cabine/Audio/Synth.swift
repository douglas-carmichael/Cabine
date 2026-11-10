//
//  Synth.swift
//  Cabine
//
//  Real-time sound synthesis. Nothing is sampled: traction motors, tyres, tunnel rumble, brakes, doors,
//  horn and alarms are all generated per sample on the audio thread from a handful of parameters that the
//  game writes once per frame.
//
//  The render path allocates nothing and takes no locks. Parameters are single Float words written by the
//  main thread and read by the audio thread; one-shot sounds are requested by bumping a counter.
//

import Foundation
import AVFAudio

final class Synth: @unchecked Sendable {
    enum Param: Int, CaseIterable {
        case speed          // m/s
        case effort         // +1 power … -1 brake
        case brake          // brake cylinder pressure, bar
        case horn, alarm, buzzer, compressor    // 0 or 1
        case station        // 0 tunnel … 1 station
        case curvature      // 1/m
        case volume
        case mute
    }

    enum Trigger: Int, CaseIterable {
        case click, doorOpen, doorClose, doorLock, vent, release, chime, bell
    }

    private struct State {
        var rng: UInt32 = 0x2F6E_2B1D
        var time: Float = 0

        // Smoothed parameters
        var speed: Float = 0
        var effort: Float = 0
        var brake: Float = 0
        var previousBrake: Float = 0
        var station: Float = 0
        var curvature: Float = 0
        var volume: Float = 0
        var hornEnv: Float = 0
        var alarmEnv: Float = 0
        var buzzEnv: Float = 0
        var compressorEnv: Float = 0

        // Oscillator phases (0 … 1)
        var motor: Float = 0
        var inverter: Float = 0
        var tyreA: Float = 0
        var tyreB: Float = 0
        var hornA: Float = 0
        var hornB: Float = 0
        var hornC: Float = 0
        var alarm: Float = 0
        var alarmGate: Float = 0
        var buzzA: Float = 0
        var buzzB: Float = 0
        var compressor: Float = 0
        var squeal: Float = 0
        var squealLFO: Float = 0
        var hum: Float = 0
        var murmurLFO: Float = 0

        // Filters
        var rollL: Float = 0
        var rollR: Float = 0
        var rumbleL: Float = 0
        var rumbleR: Float = 0
        var hornLP: Float = 0
        var hissHP: Float = 0
        var hissLP: Float = 0
        var hissEnv: Float = 0
        var curveLow: Float = 0
        var curveBand: Float = 0
        var murmurLow: Float = 0
        var murmurBand: Float = 0
        var ventLP: Float = 0
        var slideLP: Float = 0

        // One-shots
        var clickEnv: Float = 0
        var clickPhase: Float = 0
        var ventEnv: Float = 0
        var releaseEnv: Float = 0
        var slide: Float = 0            // seconds of door travel remaining
        var slideTotal: Float = 1
        var thunkEnv: Float = 0
        var thunkPhase: Float = 0
        var thunkPending: Float = -1    // seconds until a thunk fires
        var lockPending: Float = -1
        var chime: Float = -1           // seconds since the chime started
        var bell: Float = -1
        var jointDistance: Float = 0
        var jointEnv: Float = 0
        var jointPhase: Float = 0
    }

    private let params: UnsafeMutablePointer<Float>
    private let triggers: UnsafeMutablePointer<UInt32>
    private let seen: UnsafeMutablePointer<UInt32>
    private let state: UnsafeMutablePointer<State>
    private let sampleRate: Float

    init(sampleRate: Double) {
        self.sampleRate = Float(sampleRate)
        params = .allocate(capacity: Param.allCases.count)
        params.initialize(repeating: 0, count: Param.allCases.count)
        triggers = .allocate(capacity: Trigger.allCases.count)
        triggers.initialize(repeating: 0, count: Trigger.allCases.count)
        seen = .allocate(capacity: Trigger.allCases.count)
        seen.initialize(repeating: 0, count: Trigger.allCases.count)
        state = .allocate(capacity: 1)
        state.initialize(to: State())
    }

    deinit {
        params.deallocate()
        triggers.deallocate()
        seen.deallocate()
        state.deinitialize(count: 1)
        state.deallocate()
    }

    // MARK: Control side (main thread)

    func set(_ param: Param, _ value: Float) {
        params[param.rawValue] = value
    }

    func fire(_ trigger: Trigger) {
        triggers[trigger.rawValue] &+= 1
    }

    /// The block handed to AVAudioSourceNode. Built in a nonisolated context so it is free to run on the audio thread.
    func makeRenderBlock() -> AVAudioSourceNodeRenderBlock {
        { [self] isSilence, _, frameCount, audioBufferList in
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard buffers.count >= 1, let left = buffers[0].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            let right = buffers.count > 1 ? buffers[1].mData?.assumingMemoryBound(to: Float.self) : nil
            render(frames: Int(frameCount), left: left, right: right ?? left)
            isSilence.pointee = false
            return noErr
        }
    }

    /// Renders offline and reports peak and RMS level (used by the self-test to keep the mix in range).
    func measure(seconds: Double) -> (peak: Float, rms: Float) {
        let block = 512
        let left = UnsafeMutablePointer<Float>.allocate(capacity: block)
        let right = UnsafeMutablePointer<Float>.allocate(capacity: block)
        defer { left.deallocate(); right.deallocate() }
        var peak: Float = 0
        var sum: Double = 0
        var count = 0
        let total = Int(seconds * Double(sampleRate))
        while count < total {
            render(frames: block, left: left, right: right)
            for i in 0..<block {
                let v = left[i]
                if !v.isFinite { return (.infinity, .infinity) }
                peak = max(peak, abs(v))
                sum += Double(v * v)
            }
            count += block
        }
        return (peak, Float((sum / Double(max(count, 1))).squareRoot()))
    }

    // MARK: Audio thread

    @inline(__always) private static func noise(_ rng: inout UInt32) -> Float {
        rng ^= rng << 13
        rng ^= rng >> 17
        rng ^= rng << 5
        return Float(Int32(bitPattern: rng)) * (1.0 / 2_147_483_648.0)
    }

    @inline(__always) private static func sine(_ phase: Float) -> Float {
        // Parabolic approximation, plenty for tonal layers.
        let x = phase - 0.5
        let y = 16 * x * (0.5 - abs(x))
        return -(0.775 * y + 0.225 * y * abs(y))
    }

    @inline(__always) private static func advance(_ phase: inout Float, _ increment: Float) {
        phase += increment
        if phase >= 1 { phase -= 1 }
    }

    private func render(frames: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) {
        var s = state.pointee
        let sr = sampleRate
        let dt = 1 / sr

        // One-shot requests
        for t in Trigger.allCases {
            let count = triggers[t.rawValue]
            if count != seen[t.rawValue] {
                seen[t.rawValue] = count
                switch t {
                case .click: s.clickEnv = 1; s.clickPhase = 0
                case .doorOpen: s.slide = 2.0; s.slideTotal = 2.0; s.hissEnv = max(s.hissEnv, 0.7); s.thunkPending = 2.05
                case .doorClose: s.slide = 2.4; s.slideTotal = 2.4; s.thunkPending = 2.4
                case .doorLock: s.lockPending = 0.02
                case .vent: s.ventEnv = 1
                case .release: s.releaseEnv = 1
                case .chime: s.chime = 0
                case .bell: s.bell = 0
                }
            }
        }

        let targetSpeed = params[Param.speed.rawValue]
        let targetEffort = params[Param.effort.rawValue]
        let targetBrake = params[Param.brake.rawValue]
        let targetStation = params[Param.station.rawValue]
        let targetCurvature = params[Param.curvature.rawValue]
        let horn = params[Param.horn.rawValue]
        let alarm = params[Param.alarm.rawValue]
        let buzzer = params[Param.buzzer.rawValue]
        let compressor = params[Param.compressor.rawValue]
        let targetVolume = params[Param.mute.rawValue] > 0.5 ? 0 : params[Param.volume.rawValue]

        let smooth = 1 - exp(-dt / 0.06)
        let slow = 1 - exp(-dt / 0.4)
        let twoPi = 2 * Float.pi

        for i in 0..<frames {
            s.speed += (targetSpeed - s.speed) * smooth
            s.effort += (targetEffort - s.effort) * smooth
            s.brake += (targetBrake - s.brake) * smooth
            s.station += (targetStation - s.station) * slow
            s.curvature += (targetCurvature - s.curvature) * slow
            s.volume += (targetVolume - s.volume) * smooth
            let v = s.speed
            let speedNorm = min(v / 19.4, 1.2)
            let tunnel = 1 - s.station
            var l: Float = 0, r: Float = 0

            // --- Traction: gear and motor whine plus the inverter's rising tone
            let drive = min(abs(s.effort), 1)
            if drive > 0.004 && v > 0.05 {
                Synth.advance(&s.motor, (26 * v + 30) * dt)
                let m = Synth.sine(s.motor) + 0.5 * Synth.sine(s.motor * 2 - floor(s.motor * 2)) + 0.25 * Synth.sine(s.motor * 3 - floor(s.motor * 3))
                let motorGain = 0.055 * drive * min(v / 3, 1) * (s.effort > 0 ? 1 : 0.7)
                // The inverter steps through carrier frequencies as the train accelerates.
                let step = floor(min(v, 11) / 2.2)
                let carrier = 330 + step * 105 + (v - step * 2.2) * 38
                Synth.advance(&s.inverter, carrier * dt)
                let saw = 2 * s.inverter - 1
                let inverterGain = 0.028 * drive * max(0, 1 - v / 14)
                let t = m * motorGain + saw * inverterGain
                l += t
                r += t
            }

            // --- Rolling: tyre roar, tread hum, tunnel rumble
            let n1 = Synth.noise(&s.rng), n2 = Synth.noise(&s.rng)
            let rollCut = 1 - exp(-twoPi * (160 + 75 * v) * dt)
            s.rollL += (n1 - s.rollL) * rollCut
            s.rollR += (n2 - s.rollR) * rollCut
            let rollGain = 0.30 * speedNorm * sqrt(speedNorm) * (0.75 + 0.25 * tunnel)
            l += s.rollL * rollGain
            r += s.rollR * rollGain
            let rumbleCut = 1 - exp(-twoPi * 55 * dt)
            s.rumbleL += (n1 - s.rumbleL) * rumbleCut
            s.rumbleR += (n2 - s.rumbleR) * rumbleCut
            let rumbleGain = 0.9 * speedNorm * speedNorm * (0.35 + 0.65 * tunnel)
            l += s.rumbleL * rumbleGain
            r += s.rumbleR * rumbleGain
            if v > 0.3 {
                Synth.advance(&s.tyreA, 8.7 * v * dt)
                Synth.advance(&s.tyreB, 13.1 * v * dt)
                let hum = (Synth.sine(s.tyreA) + 0.6 * Synth.sine(s.tyreB)) * 0.032 * speedNorm
                l += hum
                r += hum
            }

            // --- Joints in the roll ways: a soft double thump every 18 m
            s.jointDistance += v * dt
            if s.jointDistance > 18 {
                s.jointDistance -= 18
                s.jointEnv = min(1, 0.25 + speedNorm)
                s.jointPhase = 0
            }
            if s.jointEnv > 0.001 {
                Synth.advance(&s.jointPhase, 62 * dt)
                let thump = Synth.sine(s.jointPhase) * s.jointEnv * 0.13
                l += thump
                r += thump
                s.jointEnv *= 1 - dt * 14
            }

            // --- Guide tyres singing in tight curves
            let curveAmount = max(0, min((s.curvature - 0.003) * 220, 1)) * min(v / 8, 1)
            if curveAmount > 0.002 {
                let f = 2 * sin(Float.pi * (1900 + 55 * v) / sr)
                s.curveLow += f * s.curveBand
                let high = n1 - s.curveLow - 0.045 * s.curveBand
                s.curveBand += f * high
                let c = s.curveBand * 0.012 * curveAmount
                l += c * 0.8
                r += c
            }

            // --- Brakes: air moving on every change of pressure, a squeal as the train comes to rest
            let brakeDelta = abs(s.brake - s.previousBrake) * sr
            s.previousBrake = s.brake
            s.hissEnv += (min(brakeDelta * 0.5, 1) - s.hissEnv) * (brakeDelta * 0.5 > s.hissEnv ? 0.02 : dt * 5)
            let air = max(s.hissEnv, max(s.ventEnv, s.releaseEnv * 0.5))
            if air > 0.001 {
                s.hissLP += (n2 - s.hissLP) * 0.55
                let hp = n2 - s.hissLP
                s.ventLP += (n1 - s.ventLP) * 0.18
                let h = hp * 0.10 * air + s.ventLP * 0.5 * s.ventEnv
                l += h
                r += h
            }
            s.ventEnv *= 1 - dt * 1.9
            s.releaseEnv *= 1 - dt * 3.2
            if s.brake > 0.4 && v > 0.15 && v < 3.8 {
                Synth.advance(&s.squealLFO, 5.3 * dt)
                Synth.advance(&s.squeal, (2140 + 60 * Synth.sine(s.squealLFO)) * dt)
                let amount = min(s.brake / 3, 1) * (1 - v / 3.8) * min(v / 0.6, 1)
                let q = Synth.sine(s.squeal) * 0.022 * amount
                l += q
                r += q * 0.8
            }

            // --- Doors: buzzer, sliding leaves, thunk and lock
            s.buzzEnv += ((buzzer > 0.5 ? 1 : 0) - s.buzzEnv) * (1 - exp(-dt / 0.012))
            if s.buzzEnv > 0.001 {
                Synth.advance(&s.buzzA, 452 * dt)
                Synth.advance(&s.buzzB, 911 * dt)
                let b = ((2 * s.buzzA - 1) * 0.6 + (s.buzzB < 0.5 ? 0.4 : -0.4)) * 0.11 * s.buzzEnv
                l += b
                r += b
            }
            if s.slide > 0 {
                s.slide -= dt
                let progress = 1 - s.slide / s.slideTotal
                let envelope = min(progress * 8, 1) * min(s.slide * 6, 1)
                s.slideLP += (n1 - s.slideLP) * 0.06
                let d = s.slideLP * 0.55 * envelope
                l += d
                r += d
            }
            if s.thunkPending >= 0 {
                s.thunkPending -= dt
                if s.thunkPending < 0 { s.thunkEnv = 1; s.thunkPhase = 0 }
            }
            if s.lockPending >= 0 {
                s.lockPending -= dt
                if s.lockPending < 0 { s.clickEnv = 1; s.clickPhase = 0; s.thunkEnv = max(s.thunkEnv, 0.5); s.thunkPhase = 0 }
            }
            if s.thunkEnv > 0.001 {
                Synth.advance(&s.thunkPhase, 86 * dt)
                let t = (Synth.sine(s.thunkPhase) + n2 * 0.25) * s.thunkEnv * 0.22
                l += t
                r += t
                s.thunkEnv *= 1 - dt * 22
            }

            // --- Controls: detent click
            if s.clickEnv > 0.001 {
                Synth.advance(&s.clickPhase, 2300 * dt)
                let c = (Synth.sine(s.clickPhase) * 0.5 + n1 * 0.5) * s.clickEnv * 0.16
                l += c
                r += c
                s.clickEnv *= 1 - dt * 240
            }

            // --- Horn: three reeds through a gentle low-pass
            s.hornEnv += ((horn > 0.5 ? 1 : 0) - s.hornEnv) * (1 - exp(-dt / (horn > 0.5 ? 0.03 : 0.07)))
            if s.hornEnv > 0.001 {
                Synth.advance(&s.hornA, 311 * dt)
                Synth.advance(&s.hornB, 392 * dt)
                Synth.advance(&s.hornC, 623.5 * dt)
                let raw = (2 * s.hornA - 1) + (2 * s.hornB - 1) + 0.4 * (2 * s.hornC - 1)
                s.hornLP += (raw - s.hornLP) * 0.22
                let h = s.hornLP * 0.16 * s.hornEnv
                l += h
                r += h
            }

            // --- Alarm: urgent pulsed tone
            s.alarmEnv += ((alarm > 0.5 ? 1 : 0) - s.alarmEnv) * (1 - exp(-dt / 0.01))
            if s.alarmEnv > 0.001 {
                Synth.advance(&s.alarm, 1480 * dt)
                Synth.advance(&s.alarmGate, 4.2 * dt)
                let gate: Float = s.alarmGate < 0.55 ? 1 : 0
                let a = (s.alarm < 0.5 ? 1 : -1) * 0.07 * s.alarmEnv * gate
                l += Float(a)
                r += Float(a)
            }

            // --- Chimes
            if s.chime >= 0 {
                let t = s.chime
                let f1: Float = 880, f2: Float = 659.3
                var c = sin(twoPi * f1 * t) * exp(-t * 3.2)
                if t > 0.34 { c += sin(twoPi * f2 * (t - 0.34)) * exp(-(t - 0.34) * 2.6) }
                c *= 0.085
                l += c
                r += c
                s.chime += dt
                if s.chime > 2.6 { s.chime = -1 }
            }
            if s.bell >= 0 {
                let t = s.bell
                let b = (sin(twoPi * 1318.5 * t) + 0.35 * sin(twoPi * 2637 * t)) * exp(-t * 4.5) * 0.075
                l += b
                r += b
                s.bell += dt
                if s.bell > 1.6 { s.bell = -1 }
            }

            // --- Compressor and cab ventilation
            s.compressorEnv += ((compressor > 0.5 ? 1 : 0) - s.compressorEnv) * (1 - exp(-dt / 0.5))
            Synth.advance(&s.hum, 100 * dt)
            var bed = Synth.sine(s.hum) * 0.004 + s.rumbleL * 0.05
            if s.compressorEnv > 0.001 {
                Synth.advance(&s.compressor, 47 * dt)
                bed += (Synth.sine(s.compressor) + (s.compressor < 0.3 ? 0.5 : 0)) * 0.03 * s.compressorEnv
            }
            l += bed
            r += bed

            // --- Platform murmur
            if s.station > 0.01 {
                Synth.advance(&s.murmurLFO, 0.37 * dt)
                let f = 2 * sin(Float.pi * 520 / sr)
                s.murmurLow += f * s.murmurBand
                let high = n2 - s.murmurLow - 0.9 * s.murmurBand
                s.murmurBand += f * high
                let mm = s.murmurBand * 0.035 * s.station * (0.7 + 0.3 * Synth.sine(s.murmurLFO)) * max(0, 1 - speedNorm * 1.5)
                l += mm
                r += mm * 0.85
            }

            // Master: soft clip keeps peaks civil.
            let gain = s.volume
            left[i] = tanh(l * 1.4) * gain
            right[i] = tanh(r * 1.4) * gain
        }
        s.time += Float(frames) * dt
        state.pointee = s
    }
}

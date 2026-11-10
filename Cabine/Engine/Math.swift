//
//  Math.swift
//  Cabine
//
//  Small linear-algebra and utility layer on top of simd.
//  Conventions: right-handed, +Y up, "forward" is -Z in any local frame.
//

import Foundation
import simd

typealias Vec2 = SIMD2<Float>
typealias Vec3 = SIMD3<Float>
typealias Vec4 = SIMD4<Float>
typealias DVec3 = SIMD3<Double>
typealias Mat3 = simd_float3x3
typealias Mat4 = simd_float4x4

@inline(__always) func lerp(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
@inline(__always) func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
@inline(__always) func lerp(_ a: Vec3, _ b: Vec3, _ t: Float) -> Vec3 { a + (b - a) * t }
@inline(__always) func lerp(_ a: Vec2, _ b: Vec2, _ t: Float) -> Vec2 { a + (b - a) * t }
@inline(__always) func clamp<T: Comparable>(_ x: T, _ lo: T, _ hi: T) -> T { min(max(x, lo), hi) }
@inline(__always) func saturate(_ x: Float) -> Float { min(max(x, 0), 1) }
@inline(__always) func saturate(_ x: Double) -> Double { min(max(x, 0), 1) }
@inline(__always) func radians(_ degrees: Float) -> Float { degrees * .pi / 180 }
@inline(__always) func radians(_ degrees: Double) -> Double { degrees * .pi / 180 }
@inline(__always) func degrees(_ radians: Float) -> Float { radians * 180 / .pi }

func smoothstep(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
    let t = saturate((x - e0) / (e1 - e0))
    return t * t * (3 - 2 * t)
}

func smoothstep(_ e0: Double, _ e1: Double, _ x: Double) -> Double {
    let t = saturate((x - e0) / (e1 - e0))
    return t * t * (3 - 2 * t)
}

/// Exponential smoothing factor that is frame-rate independent.
@inline(__always) func damp(_ rate: Float, _ dt: Float) -> Float { 1 - exp(-rate * dt) }
@inline(__always) func damp(_ rate: Double, _ dt: Double) -> Double { 1 - exp(-rate * dt) }

extension SIMD3 where Scalar == Float {
    var xz: Vec2 { Vec2(x, z) }
    init(_ d: DVec3) { self.init(Float(d.x), Float(d.y), Float(d.z)) }
    static let up = Vec3(0, 1, 0)
}

extension SIMD3 where Scalar == Double {
    init(_ f: Vec3) { self.init(Double(f.x), Double(f.y), Double(f.z)) }
}

extension SIMD4 where Scalar == Float {
    var xyz: Vec3 { Vec3(x, y, z) }
    init(_ v: Vec3, _ w: Float) { self.init(v.x, v.y, v.z, w) }
}

extension Mat4 {
    static let identity = matrix_identity_float4x4

    init(columns x: Vec3, _ y: Vec3, _ z: Vec3, origin: Vec3) {
        self.init(Vec4(x, 0), Vec4(y, 0), Vec4(z, 0), Vec4(origin, 1))
    }

    static func translation(_ t: Vec3) -> Mat4 {
        var m = matrix_identity_float4x4
        m.columns.3 = Vec4(t, 1)
        return m
    }

    static func translation(_ x: Float, _ y: Float, _ z: Float) -> Mat4 { translation(Vec3(x, y, z)) }

    static func scale(_ s: Vec3) -> Mat4 {
        Mat4(diagonal: Vec4(s.x, s.y, s.z, 1))
    }

    static func scale(_ s: Float) -> Mat4 { scale(Vec3(repeating: s)) }

    static func rotation(axis: Vec3, angle: Float) -> Mat4 {
        Mat4(simd_quatf(angle: angle, axis: simd_normalize(axis)))
    }

    static func rotationX(_ a: Float) -> Mat4 { rotation(axis: Vec3(1, 0, 0), angle: a) }
    static func rotationY(_ a: Float) -> Mat4 { rotation(axis: Vec3(0, 1, 0), angle: a) }
    static func rotationZ(_ a: Float) -> Mat4 { rotation(axis: Vec3(0, 0, 1), angle: a) }

    /// Reverse-Z perspective projection with an infinite far plane (Metal clip space, z in [0, 1]).
    static func perspectiveReverseZ(fovY: Float, aspect: Float, near: Float) -> Mat4 {
        let f = 1 / tan(fovY * 0.5)
        return Mat4(Vec4(f / aspect, 0, 0, 0),
                    Vec4(0, f, 0, 0),
                    Vec4(0, 0, 0, -1),
                    Vec4(0, 0, near, 0))
    }

    /// Standard perspective projection, z in [0, 1], used for shadow maps.
    static func perspective(fovY: Float, aspect: Float, near: Float, far: Float) -> Mat4 {
        let f = 1 / tan(fovY * 0.5)
        let zs = far / (near - far)
        return Mat4(Vec4(f / aspect, 0, 0, 0),
                    Vec4(0, f, 0, 0),
                    Vec4(0, 0, zs, -1),
                    Vec4(0, 0, zs * near, 0))
    }

    static func orthographic(left: Float, right: Float, bottom: Float, top: Float, near: Float, far: Float) -> Mat4 {
        Mat4(Vec4(2 / (right - left), 0, 0, 0),
             Vec4(0, 2 / (top - bottom), 0, 0),
             Vec4(0, 0, 1 / (near - far), 0),
             Vec4((left + right) / (left - right), (top + bottom) / (bottom - top), near / (near - far), 1))
    }

    /// Right-handed look-at view matrix.
    static func lookAt(eye: Vec3, target: Vec3, up: Vec3) -> Mat4 {
        let z = simd_normalize(eye - target)
        let x = simd_normalize(simd_cross(up, z))
        let y = simd_cross(z, x)
        return Mat4(Vec4(x.x, y.x, z.x, 0),
                    Vec4(x.y, y.y, z.y, 0),
                    Vec4(x.z, y.z, z.z, 0),
                    Vec4(-simd_dot(x, eye), -simd_dot(y, eye), -simd_dot(z, eye), 1))
    }

    /// Transform that maps local +Y onto `direction`, placing the origin at `origin`.
    static func alignY(to direction: Vec3, at origin: Vec3 = .zero) -> Mat4 {
        let y = simd_normalize(direction)
        let helper: Vec3 = abs(y.y) > 0.99 ? Vec3(1, 0, 0) : Vec3(0, 1, 0)
        let x = simd_normalize(simd_cross(helper, y))
        let z = simd_cross(x, y)
        return Mat4(columns: x, y, z, origin: origin)
    }

    var upperLeft3x3: Mat3 {
        Mat3(columns.0.xyz, columns.1.xyz, columns.2.xyz)
    }

    var translationPart: Vec3 { columns.3.xyz }

    @inline(__always) func transformPoint(_ p: Vec3) -> Vec3 {
        (columns.0 * p.x + columns.1 * p.y + columns.2 * p.z + columns.3).xyz
    }

    @inline(__always) func transformDirection(_ d: Vec3) -> Vec3 {
        (columns.0 * d.x + columns.1 * d.y + columns.2 * d.z).xyz
    }

    /// Inverse of a rigid transform (rotation + translation only).
    var rigidInverse: Mat4 {
        let r = upperLeft3x3.transpose
        let t = -(r * translationPart)
        return Mat4(columns: r.columns.0, r.columns.1, r.columns.2, origin: t)
    }
}

// MARK: - Colour helpers

/// Converts an sRGB-encoded channel to linear light.
@inline(__always) func srgbToLinear(_ c: Float) -> Float {
    c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
}

/// Linear RGB from a 0xRRGGBB sRGB hex literal.
func srgb(_ hex: UInt32) -> Vec3 {
    let r = Float((hex >> 16) & 0xFF) / 255
    let g = Float((hex >> 8) & 0xFF) / 255
    let b = Float(hex & 0xFF) / 255
    return Vec3(srgbToLinear(r), srgbToLinear(g), srgbToLinear(b))
}

/// Approximate linear RGB tint for a black-body colour temperature (Kelvin), normalised to max channel 1.
func colorTemperature(_ kelvin: Float) -> Vec3 {
    let t = kelvin / 100
    var r: Float, g: Float, b: Float
    if t <= 66 {
        r = 255
        g = 99.4708025861 * log(t) - 161.1195681661
        b = t <= 19 ? 0 : 138.5177312231 * log(t - 10) - 305.0447927307
    } else {
        r = 329.698727446 * pow(t - 60, -0.1332047592)
        g = 288.1221695283 * pow(t - 60, -0.0755148492)
        b = 255
    }
    let c = Vec3(srgbToLinear(clamp(r, 0, 255) / 255), srgbToLinear(clamp(g, 0, 255) / 255), srgbToLinear(clamp(b, 0, 255) / 255))
    return c / max(c.x, max(c.y, c.z))
}

/// Tint for a light source of the given colour temperature. The eye (and a camera's white balance) adapts
/// to most of the cast, so only part of the black-body colour is kept.
func lightTint(_ kelvin: Float, strength: Float = 0.45) -> Vec3 {
    let c = Vec3(1, 1, 1) + (colorTemperature(kelvin) - Vec3(1, 1, 1)) * strength
    return c / max(c.x, max(c.y, c.z))
}

// MARK: - Deterministic random numbers

struct SeededRandom {
    private var state: UInt64

    init(_ seed: UInt64) { state = seed &+ 0x9E3779B97F4A7C15 }

    mutating func nextUInt64() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    /// Uniform in [0, 1).
    mutating func unit() -> Float { Float(nextUInt64() >> 40) / Float(1 << 24) }
    mutating func unitDouble() -> Double { Double(nextUInt64() >> 11) / Double(1 << 53) }
    mutating func range(_ lo: Float, _ hi: Float) -> Float { lo + (hi - lo) * unit() }
    mutating func rangeDouble(_ lo: Double, _ hi: Double) -> Double { lo + (hi - lo) * unitDouble() }
    mutating func int(_ n: Int) -> Int { n <= 1 ? 0 : Int(nextUInt64() % UInt64(n)) }
    mutating func chance(_ p: Float) -> Bool { unit() < p }
    mutating func pick<T>(_ items: [T]) -> T { items[int(items.count)] }
}

/// Critically damped spring used for control and camera animation.
struct Spring {
    var value: Float
    var velocity: Float = 0
    var target: Float

    init(_ v: Float) { value = v; target = v }

    mutating func update(dt: Float, frequency: Float, damping: Float = 1) {
        let w = 2 * Float.pi * frequency
        let steps = max(1, Int(ceil(dt / 0.004)))
        let h = dt / Float(steps)
        for _ in 0..<steps {
            let accel = -w * w * (value - target) - 2 * damping * w * velocity
            velocity += accel * h
            value += velocity * h
        }
    }

    mutating func snap(_ v: Float) { value = v; target = v; velocity = 0 }
}

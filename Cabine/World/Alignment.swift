//
//  Alignment.swift
//  Cabine
//
//  The centre line of the double-track route: horizontal curves with easements, gradients with vertical
//  curves, integrated once into a sampled 3D path. Chainage `s` is measured in metres from the buffer
//  stops beyond the line's first station.
//

import Foundation
import simd

/// Moving frame along the route. `tangent` points towards increasing chainage.
struct TrackFrame {
    var position: DVec3
    var tangent: Vec3
    var right: Vec3
    var up: Vec3

    @inline(__always) func point(x: Double, y: Double) -> DVec3 {
        position + DVec3(right) * x + DVec3(up) * y
    }

    /// Frame for a train travelling towards decreasing chainage.
    var reversed: TrackFrame {
        TrackFrame(position: position, tangent: -tangent, right: -right, up: up)
    }

    /// Local (x right, y up, z back) → world rotation.
    var rotation: Mat3 { Mat3(right, up, -tangent) }
}

struct AlignmentPiece {
    var length: Double
    var curvature: Double       // 1/m, positive turns right
    var grade: Double           // rise over run at the end of the piece
}

final class Alignment: Sendable {
    static let step = 0.5

    let positions: [DVec3]
    let yaw: [Double]
    let grade: [Double]
    let curvature: [Double]
    let length: Double

    init(pieces: [AlignmentPiece], start: DVec3 = .zero, heading: Double = 0) {
        let step = Alignment.step
        let total = pieces.reduce(0) { $0 + $1.length }
        let n = Int((total / step).rounded(.up))
        var targetCurvature = [Double](repeating: 0, count: n + 1)
        var targetGrade = [Double](repeating: 0, count: n + 1)
        var cursor = 0.0
        var index = 0
        for piece in pieces {
            let end = cursor + piece.length
            while index <= n && Double(index) * step < end {
                targetCurvature[index] = piece.curvature
                targetGrade[index] = piece.grade
                index += 1
            }
            cursor = end
        }
        while index <= n {
            targetCurvature[index] = 0
            targetGrade[index] = pieces.last?.grade ?? 0
            index += 1
        }

        // Box filters turn the piecewise-constant targets into linear ramps: clothoid-like easements for
        // curvature and parabolic vertical curves for gradient.
        func smooth(_ values: [Double], window: Double) -> [Double] {
            let half = max(1, Int(window / step / 2))
            var prefix = [Double](repeating: 0, count: values.count + 1)
            for i in 0..<values.count { prefix[i + 1] = prefix[i] + values[i] }
            var out = values
            for i in 0..<values.count {
                let lo = max(0, i - half), hi = min(values.count - 1, i + half)
                out[i] = (prefix[hi + 1] - prefix[lo]) / Double(hi - lo + 1)
            }
            return out
        }
        let k = smooth(targetCurvature, window: 26)
        let g = smooth(smooth(targetGrade, window: 36), window: 12)

        var positions = [DVec3](repeating: .zero, count: n + 1)
        var yaw = [Double](repeating: 0, count: n + 1)
        positions[0] = start
        yaw[0] = heading
        for i in 0..<n {
            let psiMid = yaw[i] + 0.5 * k[i] * step
            let theta = atan(0.5 * (g[i] + g[i + 1]))
            let t = DVec3(sin(psiMid) * cos(theta), sin(theta), -cos(psiMid) * cos(theta))
            positions[i + 1] = positions[i] + t * step
            yaw[i + 1] = yaw[i] + 0.5 * (k[i] + k[i + 1]) * step
        }
        self.positions = positions
        self.yaw = yaw
        self.grade = g
        self.curvature = k
        self.length = Double(n) * step
    }

    @inline(__always) private func locate(_ s: Double) -> (Int, Double) {
        let f = min(max(s, 0), length) / Alignment.step
        let i = min(Int(f), positions.count - 2)
        return (i, f - Double(i))
    }

    func frame(at s: Double) -> TrackFrame {
        let (i, t) = locate(s)
        let p = positions[i] + (positions[i + 1] - positions[i]) * t
        let psi = yaw[i] + (yaw[i + 1] - yaw[i]) * t
        let theta = atan(grade[i] + (grade[i + 1] - grade[i]) * t)
        let tangent = Vec3(Float(sin(psi) * cos(theta)), Float(sin(theta)), Float(-cos(psi) * cos(theta)))
        let right = Vec3(Float(cos(psi)), 0, Float(sin(psi)))
        let up = simd_cross(right, tangent)
        return TrackFrame(position: p, tangent: tangent, right: right, up: up)
    }

    /// The way the line is heading at a chainage, rad, positive turning right from its start.
    func heading(at s: Double) -> Double {
        let (i, t) = locate(s)
        return yaw[i] + (yaw[i + 1] - yaw[i]) * t
    }

    func curvature(at s: Double) -> Double {
        let (i, t) = locate(s)
        return curvature[i] + (curvature[i + 1] - curvature[i]) * t
    }

    func grade(at s: Double) -> Double {
        let (i, t) = locate(s)
        return grade[i] + (grade[i + 1] - grade[i]) * t
    }

    func position(at s: Double) -> DVec3 {
        let (i, t) = locate(s)
        return positions[i] + (positions[i + 1] - positions[i]) * t
    }
}

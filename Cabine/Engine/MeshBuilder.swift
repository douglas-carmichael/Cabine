//
//  MeshBuilder.swift
//  Cabine
//
//  Procedural geometry toolkit. Everything in the game (tunnel, stations, trains, the driver's desk and
//  its controls) is modelled in code with these primitives; there are no external model assets.
//

import Foundation
import simd

/// Interleaved vertex, 40 bytes. Must match `VertexIn` in Shaders.metal.
struct Vertex {
    var px: Float, py: Float, pz: Float
    var nx: Float, ny: Float, nz: Float
    var u: Float, v: Float
    var color: UInt32       // rgb: albedo tint, a: baked ambient occlusion
    var material: UInt16
    var aux: UInt16
}

enum PassKind: UInt8 {
    case opaque = 0
    case transparent = 1
    case additive = 2
}

struct BatchKey: Hashable {
    var texture: Int        // TextureID, or -1 for none
    var pass: PassKind
}

struct Submesh {
    var key: BatchKey
    var indexStart: Int
    var indexCount: Int
}

struct MeshData {
    var vertices: [Vertex]
    var indices: [UInt32]
    var submeshes: [Submesh]
    var boundsMin: Vec3
    var boundsMax: Vec3
}

@inline(__always) func packColor(_ r: Float, _ g: Float, _ b: Float, _ a: Float = 1) -> UInt32 {
    let R = UInt32(saturate(r) * 255 + 0.5)
    let G = UInt32(saturate(g) * 255 + 0.5)
    let B = UInt32(saturate(b) * 255 + 0.5)
    let A = UInt32(saturate(a) * 255 + 0.5)
    return R | (G << 8) | (B << 16) | (A << 24)
}

@inline(__always) func packColor(_ c: Vec3, _ a: Float = 1) -> UInt32 { packColor(c.x, c.y, c.z, a) }

/// Grey tint with ambient occlusion in alpha.
@inline(__always) func packShade(_ shade: Float, ao: Float = 1) -> UInt32 { packColor(shade, shade, shade, ao) }

/// 2D outline used by sweeps, lathes and extrusions.
struct Profile {
    var points: [Vec2]
    var closed: Bool = false
    /// Adjacent segments whose normals differ by less than acos(this) share a smooth vertex.
    var smoothCos: Float = 0.75
    var segmentMaterials: [UInt16]? = nil
    var pointColors: [UInt32]? = nil

    init(_ points: [Vec2], closed: Bool = false, smoothCos: Float = 0.75) {
        self.points = points
        self.closed = closed
        self.smoothCos = smoothCos
    }
}

struct ProfileLayout {
    var position: [Vec2] = []
    var normal: [Vec2] = []
    var u: [Float] = []
    var material: [UInt16?] = []
    var color: [UInt32?] = []
    var segStart: [Int] = []
    var segEnd: [Int] = []
    var count: Int { position.count }
}

struct SweepFrame {
    var origin: Vec3
    var right: Vec3
    var up: Vec3
    var v: Float
    var scale: Float = 1

    init(origin: Vec3, right: Vec3, up: Vec3, v: Float, scale: Float = 1) {
        self.origin = origin; self.right = right; self.up = up; self.v = v; self.scale = scale
    }
}

enum CapUV {
    case metric          // uv = local xy in metres
    case fit             // uv spans 0...1 across the outline bounds, v = 0 at the top (max y)
}

final class MeshBuilder {
    private(set) var vertices: [Vertex] = []
    private var batchKeys: [BatchKey] = [BatchKey(texture: -1, pass: .opaque)]
    private var batchIndices: [[UInt32]] = [[]]
    private var current = 0

    var material: UInt16 = 0
    var color: UInt32 = 0xFFFF_FFFF
    var aux: UInt16 = 0

    private(set) var matrix: Mat4 = .identity
    private var normalMatrix: Mat3 = matrix_identity_float3x3
    private var flipped = false
    private var isIdentity = true
    private var stack: [(Mat4, Mat3, Bool, Bool)] = []

    init() {}

    var isEmpty: Bool { vertices.isEmpty }
    var triangleCount: Int { batchIndices.reduce(0) { $0 + $1.count } / 3 }

    // MARK: Batches

    func setBatch(texture: Int = -1, pass: PassKind = .opaque) {
        let key = BatchKey(texture: texture, pass: pass)
        if batchKeys[current] == key { return }
        if let i = batchKeys.firstIndex(of: key) {
            current = i
        } else {
            batchKeys.append(key)
            batchIndices.append([])
            current = batchKeys.count - 1
        }
    }

    var batch: BatchKey { batchKeys[current] }

    /// Runs `body` with a temporary material / colour / batch and restores the previous state afterwards.
    func with(material m: UInt16? = nil, color c: UInt32? = nil, texture: Int? = nil, pass: PassKind? = nil, _ body: () -> Void) {
        let savedMaterial = material, savedColor = color, savedBatch = batch
        if let m { material = m }
        if let c { color = c }
        if texture != nil || pass != nil { setBatch(texture: texture ?? savedBatch.texture, pass: pass ?? savedBatch.pass) }
        body()
        material = savedMaterial
        color = savedColor
        setBatch(texture: savedBatch.texture, pass: savedBatch.pass)
    }

    // MARK: Transform stack

    func push(_ m: Mat4) {
        stack.append((matrix, normalMatrix, flipped, isIdentity))
        matrix = matrix * m
        let m3 = matrix.upperLeft3x3
        normalMatrix = m3.inverse.transpose
        flipped = simd_determinant(m3) < 0
        isIdentity = false
    }

    func pop() {
        (matrix, normalMatrix, flipped, isIdentity) = stack.removeLast()
    }

    func transformed(_ m: Mat4, _ body: () -> Void) {
        push(m)
        body()
        pop()
    }

    // MARK: Low-level emission

    @discardableResult @inline(__always)
    func vertex(_ p: Vec3, _ n: Vec3, _ uv: Vec2) -> UInt32 {
        var wp = p, wn = n
        if !isIdentity {
            wp = matrix.transformPoint(p)
            wn = simd_normalize(normalMatrix * n)
        }
        vertices.append(Vertex(px: wp.x, py: wp.y, pz: wp.z, nx: wn.x, ny: wn.y, nz: wn.z,
                               u: uv.x, v: uv.y, color: color, material: material, aux: aux))
        return UInt32(vertices.count - 1)
    }

    @inline(__always)
    func tri(_ a: UInt32, _ b: UInt32, _ c: UInt32) {
        batchIndices[current].append(a)
        if flipped {
            batchIndices[current].append(c)
            batchIndices[current].append(b)
        } else {
            batchIndices[current].append(b)
            batchIndices[current].append(c)
        }
    }

    @inline(__always)
    func quad(_ a: UInt32, _ b: UInt32, _ c: UInt32, _ d: UInt32) {
        tri(a, b, c)
        tri(a, c, d)
    }

    // MARK: Flat primitives

    /// Flat quad; corners are counter-clockwise seen from the front.
    func quad(_ p0: Vec3, _ p1: Vec3, _ p2: Vec3, _ p3: Vec3,
              uv0: Vec2 = Vec2(0, 1), uv1: Vec2 = Vec2(1, 1), uv2: Vec2 = Vec2(1, 0), uv3: Vec2 = Vec2(0, 0)) {
        let n = simd_normalize(simd_cross(p1 - p0, p3 - p0))
        let a = vertex(p0, n, uv0), b = vertex(p1, n, uv1), c = vertex(p2, n, uv2), d = vertex(p3, n, uv3)
        quad(a, b, c, d)
    }

    /// Flat quad whose UVs are measured in metres along its edges.
    func quadMetric(_ p0: Vec3, _ p1: Vec3, _ p2: Vec3, _ p3: Vec3, uvOrigin: Vec2 = .zero) {
        let w = simd_length(p1 - p0), h = simd_length(p3 - p0)
        quad(p0, p1, p2, p3,
             uv0: uvOrigin, uv1: uvOrigin + Vec2(w, 0), uv2: uvOrigin + Vec2(w, h), uv3: uvOrigin + Vec2(0, h))
    }

    /// Textured rectangle: `origin` is the bottom-left corner, `right` and `up` are the full edge vectors.
    /// The texture's top-left corner maps to the rectangle's top-left corner.
    func decal(origin: Vec3, right: Vec3, up: Vec3, uvMin: Vec2 = Vec2(0, 0), uvMax: Vec2 = Vec2(1, 1)) {
        quad(origin, origin + right, origin + right + up, origin + up,
             uv0: Vec2(uvMin.x, uvMax.y), uv1: Vec2(uvMax.x, uvMax.y), uv2: Vec2(uvMax.x, uvMin.y), uv3: Vec2(uvMin.x, uvMin.y))
    }

    /// Convex polygon fan (points counter-clockwise seen from the front).
    func fan(_ points: [Vec3], uvs: [Vec2]? = nil) {
        guard points.count >= 3 else { return }
        let n = simd_normalize(simd_cross(points[1] - points[0], points[points.count - 1] - points[0]))
        var ids: [UInt32] = []
        ids.reserveCapacity(points.count)
        for (i, p) in points.enumerated() {
            ids.append(vertex(p, n, uvs?[i] ?? Vec2(p.x, p.y)))
        }
        for i in 1..<(points.count - 1) { tri(ids[0], ids[i], ids[i + 1]) }
    }

    // MARK: Box

    /// Axis-aligned box with optional chamfered edges. Chamfers are smooth-shaded so they catch highlights
    /// like a rounded edge would.
    func box(center c: Vec3, size: Vec3, bevel: Float = 0, uvScale: Float = 1) {
        let h = size * 0.5
        let b = max(0, min(bevel, min(h.x, min(h.y, h.z)) * 0.98))
        var faceVerts = [[UInt32]](repeating: [], count: 6)
        let signs: [(Float, Float)] = [(-1, -1), (1, -1), (1, 1), (-1, 1)]
        for a in 0..<3 {
            for sIdx in 0..<2 {
                let s: Float = sIdx == 0 ? -1 : 1
                let bAx = (a + 1) % 3, cAx = (a + 2) % 3
                let (uAx, vAx) = s > 0 ? (bAx, cAx) : (cAx, bAx)
                var n = Vec3.zero
                n[a] = s
                var ids: [UInt32] = []
                for (su, sv) in signs {
                    var p = c
                    p[a] += s * h[a]
                    p[uAx] += su * (h[uAx] - b)
                    p[vAx] += sv * (h[vAx] - b)
                    let uv = Vec2(su * (h[uAx] - b) + h[uAx], sv * (h[vAx] - b) + h[vAx]) * uvScale
                    ids.append(vertex(p, n, uv))
                }
                quad(ids[0], ids[1], ids[2], ids[3])
                faceVerts[a * 2 + sIdx] = ids
            }
        }
        guard b > 0 else { return }

        func faceVertex(_ a: Int, _ corner: Vec3) -> UInt32 {
            let s = corner[a]
            let bAx = (a + 1) % 3, cAx = (a + 2) % 3
            let (uAx, vAx) = s > 0 ? (bAx, cAx) : (cAx, bAx)
            let su = corner[uAx], sv = corner[vAx]
            let idx: Int = sv < 0 ? (su < 0 ? 0 : 1) : (su > 0 ? 2 : 3)
            return faceVerts[a * 2 + (s > 0 ? 1 : 0)][idx]
        }

        // Edge chamfers
        for cAx in 0..<3 {
            let a = (cAx + 1) % 3, bAx = (cAx + 2) % 3
            for sa in [Float(-1), 1] {
                for sb in [Float(-1), 1] {
                    var lo = Vec3.zero, hi = Vec3.zero
                    lo[a] = sa; lo[bAx] = sb; lo[cAx] = -1
                    hi[a] = sa; hi[bAx] = sb; hi[cAx] = 1
                    let v0 = faceVertex(a, lo), v1 = faceVertex(a, hi)
                    let v2 = faceVertex(bAx, hi), v3 = faceVertex(bAx, lo)
                    if sa * sb > 0 { quad(v0, v3, v2, v1) } else { quad(v0, v1, v2, v3) }
                }
            }
        }
        // Corner triangles
        for sx in [Float(-1), 1] {
            for sy in [Float(-1), 1] {
                for sz in [Float(-1), 1] {
                    let corner = Vec3(sx, sy, sz)
                    let t0 = faceVertex(0, corner), t1 = faceVertex(1, corner), t2 = faceVertex(2, corner)
                    if sx * sy * sz > 0 { tri(t0, t1, t2) } else { tri(t0, t2, t1) }
                }
            }
        }
    }

    func box(min lo: Vec3, max hi: Vec3, bevel: Float = 0, uvScale: Float = 1) {
        box(center: (lo + hi) * 0.5, size: hi - lo, bevel: bevel, uvScale: uvScale)
    }

    // MARK: Profiles

    static func layout(_ prof: Profile) -> ProfileLayout {
        let pts = prof.points
        let n = pts.count
        var out = ProfileLayout()
        guard n >= 2 else { return out }
        let segCount = prof.closed ? n : n - 1
        var segNormal = [Vec2](repeating: Vec2(1, 0), count: segCount)
        var segValid = [Bool](repeating: false, count: segCount)
        var cum = [Float](repeating: 0, count: segCount + 1)
        for i in 0..<segCount {
            let d = pts[(i + 1) % n] - pts[i]
            let len = simd_length(d)
            cum[i + 1] = cum[i] + len
            if len > 1e-7 {
                segNormal[i] = Vec2(d.y, -d.x) / len
                segValid[i] = true
            }
        }
        // Degenerate segments inherit a neighbour's normal so the shading stays continuous.
        for i in 0..<segCount where !segValid[i] {
            var j = i
            for _ in 0..<segCount {
                j = (j + 1) % segCount
                if segValid[j] { segNormal[i] = segNormal[j]; break }
            }
        }
        out.segStart = [Int](repeating: -1, count: segCount)
        out.segEnd = [Int](repeating: -1, count: segCount)
        let mats = prof.segmentMaterials
        let colors = prof.pointColors

        func emit(_ j: Int, _ normal: Vec2, _ u: Float, _ seg: Int) -> Int {
            out.position.append(pts[j])
            out.normal.append(normal)
            out.u.append(u)
            out.material.append(mats?[seg])
            out.color.append(colors?[j])
            return out.position.count - 1
        }

        for j in 0..<n {
            let inSeg: Int? = j > 0 ? j - 1 : (prof.closed ? segCount - 1 : nil)
            let outSeg: Int? = j < segCount ? j : nil
            if let i = inSeg, let o = outSeg {
                let sameMaterial = mats == nil || mats![i] == mats![o]
                let smooth = sameMaterial && simd_dot(segNormal[i], segNormal[o]) >= prof.smoothCos
                let seam = prof.closed && j == 0
                if smooth && !seam {
                    let nrm = simd_normalize(segNormal[i] + segNormal[o])
                    let idx = emit(j, nrm, cum[j], o)
                    out.segEnd[i] = idx
                    out.segStart[o] = idx
                } else {
                    let nIn = smooth ? simd_normalize(segNormal[i] + segNormal[o]) : segNormal[i]
                    let nOut = smooth ? nIn : segNormal[o]
                    out.segEnd[i] = emit(j, nIn, seam ? cum[segCount] : cum[j], i)
                    out.segStart[o] = emit(j, nOut, cum[j], o)
                }
            } else if let i = inSeg {
                out.segEnd[i] = emit(j, segNormal[i], cum[j], i)
            } else if let o = outSeg {
                out.segStart[o] = emit(j, segNormal[o], cum[j], o)
            }
        }
        return out
    }

    /// Sweeps a 2D profile along a sequence of frames. Seen from behind (looking along the direction of
    /// travel) the surface normal lies to the right of the profile's direction, so counter-clockwise outlines
    /// produce solids and clockwise outlines produce interiors.
    func sweep(_ prof: Profile, frames: [SweepFrame], capStart: Bool = false, capEnd: Bool = false, uScale: Float = 1) {
        guard frames.count >= 2 else { return }
        let lay = MeshBuilder.layout(prof)
        let savedMaterial = material, savedColor = color
        var bases: [UInt32] = []
        bases.reserveCapacity(frames.count)
        for f in frames {
            bases.append(UInt32(vertices.count))
            for k in 0..<lay.count {
                material = lay.material[k] ?? savedMaterial
                color = lay.color[k] ?? savedColor
                let p = lay.position[k] * f.scale
                let nrm = f.right * lay.normal[k].x + f.up * lay.normal[k].y
                vertex(f.origin + f.right * p.x + f.up * p.y, nrm, Vec2(lay.u[k] * uScale, f.v))
            }
        }
        material = savedMaterial
        color = savedColor
        for k in 0..<(frames.count - 1) {
            for i in 0..<lay.segStart.count {
                let a = bases[k] + UInt32(lay.segStart[i]), b = bases[k] + UInt32(lay.segEnd[i])
                let d = bases[k + 1] + UInt32(lay.segStart[i]), c = bases[k + 1] + UInt32(lay.segEnd[i])
                tri(a, d, c)
                tri(a, c, b)
            }
        }
        if prof.closed && (capStart || capEnd) {
            let tris = MeshBuilder.triangulate(prof.points)
            if capStart, let f = frames.first {
                let n = -simd_cross(f.up, f.right)
                let ids = prof.points.map { p in vertex(f.origin + f.right * (p.x * f.scale) + f.up * (p.y * f.scale), n, p) }
                for t in stride(from: 0, to: tris.count, by: 3) { tri(ids[tris[t]], ids[tris[t + 1]], ids[tris[t + 2]]) }
            }
            if capEnd, let f = frames.last {
                let n = simd_cross(f.up, f.right)
                let ids = prof.points.map { p in vertex(f.origin + f.right * (p.x * f.scale) + f.up * (p.y * f.scale), n, p) }
                for t in stride(from: 0, to: tris.count, by: 3) { tri(ids[tris[t]], ids[tris[t + 2]], ids[tris[t + 1]]) }
            }
        }
    }

    /// Straight extrusion of a profile along local -Z ("forward") from z0 to z1 (z1 < z0).
    func sweepStraight(_ prof: Profile, fromZ z0: Float, toZ z1: Float, capStart: Bool = true, capEnd: Bool = true) {
        let frames = [SweepFrame(origin: Vec3(0, 0, z0), right: Vec3(1, 0, 0), up: Vec3(0, 1, 0), v: 0),
                      SweepFrame(origin: Vec3(0, 0, z1), right: Vec3(1, 0, 0), up: Vec3(0, 1, 0), v: abs(z1 - z0))]
        sweep(prof, frames: frames, capStart: capStart, capEnd: capEnd)
    }

    /// Revolves a profile of (radius, height) points around the local Y axis.
    /// Traverse the profile bottom → outside → top for outward-facing normals.
    func lathe(_ prof: Profile, segments: Int = 24, startAngle: Float = 0, endAngle: Float = 2 * .pi, uRepeat: Float = 1) {
        let lay = MeshBuilder.layout(prof)
        guard lay.count >= 2 else { return }
        let savedMaterial = material, savedColor = color
        var bases: [UInt32] = []
        for j in 0...segments {
            let t = Float(j) / Float(segments)
            let ang = startAngle + (endAngle - startAngle) * t
            let er = Vec3(cos(ang), 0, sin(ang))
            bases.append(UInt32(vertices.count))
            for k in 0..<lay.count {
                material = lay.material[k] ?? savedMaterial
                color = lay.color[k] ?? savedColor
                let p = lay.position[k]
                var nrm = er * lay.normal[k].x + Vec3(0, lay.normal[k].y, 0)
                if simd_length_squared(nrm) < 1e-8 { nrm = Vec3(0, 1, 0) }
                vertex(er * p.x + Vec3(0, p.y, 0), nrm, Vec2(t * uRepeat, lay.u[k]))
            }
        }
        material = savedMaterial
        color = savedColor
        for j in 0..<segments {
            for i in 0..<lay.segStart.count {
                let s = lay.segStart[i], e = lay.segEnd[i]
                let a = bases[j] + UInt32(s), d = bases[j] + UInt32(e)
                let b = bases[j + 1] + UInt32(s), c = bases[j + 1] + UInt32(e)
                if abs(lay.position[e].x) > 1e-6 { tri(a, d, c) }
                if abs(lay.position[s].x) > 1e-6 { tri(a, c, b) }
            }
        }
    }

    // MARK: Solids built on the lathe

    /// Cylinder along local +Y from y = 0 to `height`, with optional chamfered rims.
    func cylinder(radius: Float, height: Float, segments: Int = 24, bevel: Float = 0, capBottom: Bool = true, capTop: Bool = true, topRadius: Float? = nil) {
        let rt = topRadius ?? radius
        let b = min(bevel, min(radius, rt) * 0.9, height * 0.45)
        var pts: [Vec2] = []
        if capBottom { pts.append(Vec2(0, 0)) }
        if b > 0 && capBottom { pts.append(Vec2(radius - b, 0)); pts.append(Vec2(radius, b)) } else { pts.append(Vec2(radius, 0)) }
        if b > 0 && capTop { pts.append(Vec2(rt, height - b)); pts.append(Vec2(rt - b, height)) } else { pts.append(Vec2(rt, height)) }
        if capTop { pts.append(Vec2(0, height)) }
        var prof = Profile(pts)
        prof.smoothCos = b > 0 ? 0.6 : 0.9
        lathe(prof, segments: segments)
    }

    /// Cylinder between two points.
    func cylinder(from a: Vec3, to b: Vec3, radius: Float, segments: Int = 12, bevel: Float = 0, capBottom: Bool = true, capTop: Bool = true, topRadius: Float? = nil) {
        let d = b - a
        let len = simd_length(d)
        guard len > 1e-6 else { return }
        transformed(Mat4.alignY(to: d, at: a)) {
            cylinder(radius: radius, height: len, segments: segments, bevel: bevel, capBottom: capBottom, capTop: capTop, topRadius: topRadius)
        }
    }

    func sphere(center: Vec3, radius: Float, segments: Int = 16, rings: Int = 10, squashY: Float = 1) {
        var pts: [Vec2] = []
        for i in 0...rings {
            let a = -Float.pi / 2 + Float.pi * Float(i) / Float(rings)
            pts.append(Vec2(i == 0 || i == rings ? 0 : cos(a) * radius, sin(a) * radius * squashY))
        }
        var prof = Profile(pts)
        prof.smoothCos = -1
        transformed(.translation(center)) { lathe(prof, segments: segments) }
    }

    /// Capsule along local +Y between y = 0 and y = height (total length includes the round ends).
    func capsule(radius: Float, height: Float, segments: Int = 12, rings: Int = 5) {
        var pts: [Vec2] = []
        let straight = max(0, height - 2 * radius)
        for i in 0...rings {
            let a = -Float.pi / 2 + (Float.pi / 2) * Float(i) / Float(rings)
            pts.append(Vec2(i == 0 ? 0 : cos(a) * radius, radius + sin(a) * radius))
        }
        for i in 0...rings {
            let a = (Float.pi / 2) * Float(i) / Float(rings)
            pts.append(Vec2(i == rings ? 0 : cos(a) * radius, radius + straight + sin(a) * radius))
        }
        var prof = Profile(pts)
        prof.smoothCos = -1
        lathe(prof, segments: segments)
    }

    /// Torus around local Y.
    func torus(majorRadius: Float, minorRadius: Float, segments: Int = 32, sides: Int = 12, startAngle: Float = 0, endAngle: Float = 2 * .pi) {
        var pts: [Vec2] = []
        for i in 0..<sides {
            let a = 2 * Float.pi * Float(i) / Float(sides)
            pts.append(Vec2(majorRadius + cos(a) * minorRadius, sin(a) * minorRadius))
        }
        var prof = Profile(pts, closed: true)
        prof.smoothCos = -1
        lathe(prof, segments: segments, startAngle: startAngle, endAngle: endAngle)
    }

    /// Round tube following a polyline.
    func tube(_ path: [Vec3], radius: Float, sides: Int = 8, capEnds: Bool = false) {
        guard path.count >= 2 else { return }
        var circle: [Vec2] = []
        for i in 0..<sides {
            let a = 2 * Float.pi * Float(i) / Float(sides)
            circle.append(Vec2(cos(a) * radius, sin(a) * radius))
        }
        var prof = Profile(circle, closed: true)
        prof.smoothCos = -1
        var frames: [SweepFrame] = []
        var prevUp: Vec3? = nil
        var v: Float = 0
        for i in 0..<path.count {
            let t: Vec3
            if i == 0 { t = simd_normalize(path[1] - path[0]) }
            else if i == path.count - 1 { t = simd_normalize(path[i] - path[i - 1]) }
            else { t = simd_normalize(simd_normalize(path[i + 1] - path[i]) + simd_normalize(path[i] - path[i - 1])) }
            var up: Vec3
            if let p = prevUp {
                up = p - t * simd_dot(p, t)
            } else {
                up = abs(t.y) > 0.95 ? Vec3(1, 0, 0) : Vec3(0, 1, 0)
                up = up - t * simd_dot(up, t)
            }
            up = simd_normalize(up)
            prevUp = up
            let right = simd_cross(t, up)
            if i > 0 { v += simd_length(path[i] - path[i - 1]) }
            frames.append(SweepFrame(origin: path[i], right: right, up: up, v: v))
        }
        sweep(prof, frames: frames, capStart: capEnds, capEnd: capEnds)
    }

    // MARK: Extrusions

    static func roundedRect(width: Float, height: Float, radius: Float, segments: Int = 5) -> [Vec2] {
        let r = min(radius, min(width, height) * 0.5)
        if r <= 0 {
            return [Vec2(-width / 2, -height / 2), Vec2(width / 2, -height / 2), Vec2(width / 2, height / 2), Vec2(-width / 2, height / 2)]
        }
        var pts: [Vec2] = []
        let centers = [Vec2(width / 2 - r, -height / 2 + r), Vec2(width / 2 - r, height / 2 - r),
                       Vec2(-width / 2 + r, height / 2 - r), Vec2(-width / 2 + r, -height / 2 + r)]
        let starts: [Float] = [-.pi / 2, 0, .pi / 2, .pi]
        for c in 0..<4 {
            for i in 0...segments {
                let a = starts[c] + (.pi / 2) * Float(i) / Float(segments)
                pts.append(centers[c] + Vec2(cos(a), sin(a)) * r)
            }
        }
        return pts
    }

    static func circle(radius: Float, segments: Int = 24) -> [Vec2] {
        (0..<segments).map { i in
            let a = 2 * Float.pi * Float(i) / Float(segments)
            return Vec2(cos(a) * radius, sin(a) * radius)
        }
    }

    /// Extrudes a counter-clockwise outline lying in the local XY plane from z = 0 to z = height (+Z is "out").
    /// The top face can carry its own material / texture so it can act as a printed faceplate.
    func extrude(_ outline: [Vec2], height: Float, bevel: Float = 0, capTop: Bool = true, capBottom: Bool = false,
                 topUV: CapUV = .metric, topMaterial: UInt16? = nil, topTexture: Int? = nil, smoothCos: Float = 0.75) {
        var prof = Profile(outline, closed: true)
        prof.smoothCos = smoothCos
        let lay = MeshBuilder.layout(prof)
        let b = min(bevel, height * 0.9)
        let wallTop = height - b
        var lower: [UInt32] = [], upper: [UInt32] = []
        for k in 0..<lay.count {
            let p = lay.position[k], n = lay.normal[k]
            lower.append(vertex(Vec3(p.x, p.y, 0), Vec3(n.x, n.y, 0), Vec2(lay.u[k], 0)))
            upper.append(vertex(Vec3(p.x, p.y, wallTop), Vec3(n.x, n.y, 0), Vec2(lay.u[k], wallTop)))
        }
        for i in 0..<lay.segStart.count {
            quad(lower[lay.segStart[i]], lower[lay.segEnd[i]], upper[lay.segEnd[i]], upper[lay.segStart[i]])
        }
        // Inset outline for the chamfer / top cap
        let n = outline.count
        var inset = outline
        if b > 0 {
            for j in 0..<n {
                let prev = outline[(j + n - 1) % n], cur = outline[j], next = outline[(j + 1) % n]
                var d0 = cur - prev, d1 = next - cur
                let l0 = simd_length(d0), l1 = simd_length(d1)
                if l0 < 1e-7 || l1 < 1e-7 { continue }
                d0 /= l0; d1 /= l1
                let n0 = Vec2(d0.y, -d0.x), n1 = Vec2(d1.y, -d1.x)
                let denom = max(0.3, 1 + simd_dot(n0, n1))
                inset[j] = cur - (n0 + n1) / denom * b
            }
            // Chamfer strip: lower edge keeps the wall normal, upper edge the cap normal.
            var chamferLow: [UInt32] = [], chamferHigh: [UInt32] = []
            for k in 0..<lay.count {
                let p = lay.position[k], nn = lay.normal[k]
                chamferLow.append(vertex(Vec3(p.x, p.y, wallTop), Vec3(nn.x, nn.y, 0), Vec2(lay.u[k], wallTop)))
            }
            // Map each layout vertex back to its outline index to find the inset position.
            var layToOutline = [Int](repeating: 0, count: lay.count)
            for i in 0..<lay.segStart.count {
                layToOutline[lay.segStart[i]] = i
                layToOutline[lay.segEnd[i]] = (i + 1) % n
            }
            for k in 0..<lay.count {
                let p = inset[layToOutline[k]]
                chamferHigh.append(vertex(Vec3(p.x, p.y, height), Vec3(0, 0, 1), Vec2(lay.u[k], height)))
            }
            for i in 0..<lay.segStart.count {
                quad(chamferLow[lay.segStart[i]], chamferLow[lay.segEnd[i]], chamferHigh[lay.segEnd[i]], chamferHigh[lay.segStart[i]])
            }
        }
        let tris = MeshBuilder.triangulate(inset)
        if capTop {
            var lo = Vec2(repeating: .greatestFiniteMagnitude), hi = Vec2(repeating: -.greatestFiniteMagnitude)
            for p in outline { lo = simd_min(lo, p); hi = simd_max(hi, p) }
            let ext = simd_max(hi - lo, Vec2(repeating: 1e-6))
            with(material: topMaterial, texture: topTexture) {
                let ids = inset.map { p -> UInt32 in
                    let uv: Vec2
                    switch topUV {
                    case .metric: uv = p
                    case .fit: uv = Vec2((p.x - lo.x) / ext.x, 1 - (p.y - lo.y) / ext.y)
                    }
                    return vertex(Vec3(p.x, p.y, height), Vec3(0, 0, 1), uv)
                }
                for t in stride(from: 0, to: tris.count, by: 3) { tri(ids[tris[t]], ids[tris[t + 1]], ids[tris[t + 2]]) }
            }
        }
        if capBottom {
            let ids = outline.map { p in vertex(Vec3(p.x, p.y, 0), Vec3(0, 0, -1), p) }
            let bt = MeshBuilder.triangulate(outline)
            for t in stride(from: 0, to: bt.count, by: 3) { tri(ids[bt[t]], ids[bt[t + 2]], ids[bt[t + 1]]) }
        }
    }

    /// Flat disc in the local XY plane facing +Z.
    func disc(radius: Float, segments: Int = 24, uvFit: Bool = true, innerRadius: Float = 0) {
        var outer: [UInt32] = [], inner: [UInt32] = []
        for i in 0...segments {
            let a = 2 * Float.pi * Float(i) / Float(segments)
            let dir = Vec2(cos(a), sin(a))
            let p = dir * radius
            let uv: Vec2 = uvFit ? Vec2(0.5 + dir.x * 0.5, 0.5 - dir.y * 0.5) : p
            outer.append(vertex(Vec3(p.x, p.y, 0), Vec3(0, 0, 1), uv))
            let q = dir * innerRadius
            let k = innerRadius / max(radius, 1e-6)
            let uvi: Vec2 = uvFit ? Vec2(0.5 + dir.x * 0.5 * k, 0.5 - dir.y * 0.5 * k) : q
            inner.append(vertex(Vec3(q.x, q.y, 0), Vec3(0, 0, 1), uvi))
        }
        for i in 0..<segments {
            tri(inner[i], outer[i], outer[i + 1])
            if innerRadius > 0 { tri(inner[i], outer[i + 1], inner[i + 1]) }
        }
    }

    // MARK: Triangulation

    /// Ear-clipping triangulation of a simple polygon. Triangles keep the polygon's own orientation.
    static func triangulate(_ poly: [Vec2]) -> [Int] {
        let n = poly.count
        guard n >= 3 else { return [] }
        var area: Float = 0
        for i in 0..<n {
            let a = poly[i], b = poly[(i + 1) % n]
            area += a.x * b.y - b.x * a.y
        }
        let ccw = area > 0
        var idx = Array(0..<n)
        var out: [Int] = []
        out.reserveCapacity((n - 2) * 3)

        func cross(_ o: Vec2, _ a: Vec2, _ b: Vec2) -> Float { (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x) }
        func inside(_ p: Vec2, _ a: Vec2, _ b: Vec2, _ c: Vec2) -> Bool {
            let d1 = cross(a, b, p), d2 = cross(b, c, p), d3 = cross(c, a, p)
            let neg = d1 < 0 || d2 < 0 || d3 < 0
            let pos = d1 > 0 || d2 > 0 || d3 > 0
            return !(neg && pos)
        }

        var guardCount = 0
        while idx.count > 3 && guardCount < n * n {
            guardCount += 1
            var clipped = false
            for i in 0..<idx.count {
                let i0 = idx[(i + idx.count - 1) % idx.count], i1 = idx[i], i2 = idx[(i + 1) % idx.count]
                let a = poly[i0], b = poly[i1], c = poly[i2]
                let cr = cross(a, b, c)
                if ccw ? cr <= 1e-12 : cr >= -1e-12 { continue }
                var ear = true
                for j in idx where j != i0 && j != i1 && j != i2 {
                    let p = poly[j]
                    if simd_distance_squared(p, a) < 1e-12 || simd_distance_squared(p, b) < 1e-12 || simd_distance_squared(p, c) < 1e-12 { continue }
                    if inside(p, a, b, c) { ear = false; break }
                }
                if ear {
                    out.append(contentsOf: [i0, i1, i2])
                    idx.remove(at: i)
                    clipped = true
                    break
                }
            }
            if !clipped {
                // Degenerate input: fall back to a fan so we always return something.
                for i in 1..<(idx.count - 1) { out.append(contentsOf: [idx[0], idx[i], idx[i + 1]]) }
                return out
            }
        }
        if idx.count == 3 { out.append(contentsOf: [idx[0], idx[1], idx[2]]) }
        return out
    }

    // MARK: Composition

    /// Appends another builder's geometry under the current transform (used to stamp prefabs).
    func append(_ other: MeshBuilder) {
        let base = UInt32(vertices.count)
        vertices.reserveCapacity(vertices.count + other.vertices.count)
        for v in other.vertices {
            var out = v
            if !isIdentity {
                let p = matrix.transformPoint(Vec3(v.px, v.py, v.pz))
                let nrm = simd_normalize(normalMatrix * Vec3(v.nx, v.ny, v.nz))
                out.px = p.x; out.py = p.y; out.pz = p.z
                out.nx = nrm.x; out.ny = nrm.y; out.nz = nrm.z
            }
            vertices.append(out)
        }
        let saved = batch
        for (i, key) in other.batchKeys.enumerated() {
            setBatch(texture: key.texture, pass: key.pass)
            let src = other.batchIndices[i]
            batchIndices[current].reserveCapacity(batchIndices[current].count + src.count)
            var t = 0
            while t + 2 < src.count {
                tri(src[t] + base, src[t + 1] + base, src[t + 2] + base)
                t += 3
            }
        }
        setBatch(texture: saved.texture, pass: saved.pass)
    }

    func build() -> MeshData {
        var indices: [UInt32] = []
        var submeshes: [Submesh] = []
        indices.reserveCapacity(batchIndices.reduce(0) { $0 + $1.count })
        for (i, key) in batchKeys.enumerated() where !batchIndices[i].isEmpty {
            submeshes.append(Submesh(key: key, indexStart: indices.count, indexCount: batchIndices[i].count))
            indices.append(contentsOf: batchIndices[i])
        }
        var lo = Vec3(repeating: .greatestFiniteMagnitude), hi = Vec3(repeating: -.greatestFiniteMagnitude)
        for v in vertices {
            let p = Vec3(v.px, v.py, v.pz)
            lo = simd_min(lo, p)
            hi = simd_max(hi, p)
        }
        if vertices.isEmpty { lo = .zero; hi = .zero }
        return MeshData(vertices: vertices, indices: indices, submeshes: submeshes, boundsMin: lo, boundsMax: hi)
    }
}

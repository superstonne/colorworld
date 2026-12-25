import RealityKit
import UIKit
import simd

/// 把 LushForm 拼好的网格放进画面。
extension Lush {
    /// 这个世界里换过的网格。关掉再打开新画面时接着用：换过的读不回原来的点。
    @MainActor
    final class Kept {
        /// 哪些元素换过了；云海分细的那份。
        var formed: Set<String> = []
        var mist: MeshResource?
    }

    /// 顶点交给显卡。草、花、叶和换过的网格都是这一种点。
    static func lowLevel(_ vertices: [LushVertex], _ indices: [UInt32]) -> LowLevelMesh? {
        var plan = LowLevelMesh.Descriptor()
        plan.vertexCapacity = vertices.count
        plan.indexCapacity = indices.count
        plan.indexType = .uint32
        plan.vertexAttributes = [
            .init(semantic: .position, format: .float3, layoutIndex: 0, offset: 0),
            .init(semantic: .normal, format: .char4Normalized, layoutIndex: 0, offset: 12),
            .init(semantic: .color, format: .uchar4Normalized, layoutIndex: 0, offset: 16),
            .init(semantic: .uv0, format: .float2, layoutIndex: 0, offset: 20),
            .init(semantic: .uv1, format: .float2, layoutIndex: 0, offset: 28),
        ]
        plan.vertexLayouts = [.init(bufferIndex: 0, bufferOffset: 0, bufferStride: MemoryLayout<LushVertex>.stride)]
        guard let mesh = try? LowLevelMesh(descriptor: plan) else { return nil }
        mesh.withUnsafeMutableBytes(bufferIndex: 0) { to in vertices.withUnsafeBytes { to.copyMemory(from: $0) } }
        mesh.withUnsafeMutableIndices { to in indices.withUnsafeBytes { to.copyMemory(from: $0) } }
        return mesh
    }

    static func resource(_ shape: LushForm.Shape) async -> MeshResource? {
        guard !shape.indices.isEmpty, let mesh = lowLevel(shape.vertices, shape.indices) else { return nil }
        let bounds = BoundingBox(min: shape.low, max: shape.high)
        mesh.parts.replaceAll(shape.parts.map {
            LowLevelMesh.Part(indexOffset: $0.first * MemoryLayout<UInt32>.stride, indexCount: $0.count, topology: .triangle, materialIndex: $0.material, bounds: bounds)
        })
        return try? await MeshResource(from: mesh)
    }

    /// 读出一个模型的每一份。读不出就是 nil。
    static func pieces(of model: Entity) -> [LushForm.Piece]? {
        guard let contents = model.components[ModelComponent.self]?.mesh.contents else { return nil }
        var known: [String: MeshResource.Model] = [:], all: [LushForm.Piece] = []
        for one in contents.models { known[one.id] = one }
        for place in contents.instances {
            guard let one = known[place.model] else { return nil }
            for part in one.parts {
                let points = part.positions.elements
                guard let normals = part.normals?.elements, let corners = part.triangleIndices?.elements, normals.count == points.count else { return nil }
                let papers = part.textureCoordinates?.elements ?? [SIMD2<Float>](repeating: .zero, count: points.count)
                guard papers.count == points.count else { return nil }
                let here = LushNet(points: points, normals: normals, corners: []).moved(by: place.transform)
                all.append(LushForm.Piece(points: here.points, normals: here.normals, papers: papers, corners: corners, material: part.materialIndex))
            }
        }
        return all.isEmpty ? nil : all
    }

    /// 沿着表面往外 width 米的描边外壳，朝里；和模型里原来的外壳一个做法。
    static func shell(points: [SIMD3<Float>], normals: [SIMD3<Float>], corners: [UInt32], width: Float) -> ModelEntity? {
        var plan = MeshDescriptor(name: "ink")
        plan.positions = MeshBuffer(zip(points, normals).map { $0 + $1 * width })
        plan.normals = MeshBuffer(normals.map { -$0 })
        plan.textureCoordinates = MeshBuffer([SIMD2<Float>](repeating: [width, 0], count: points.count))
        var inward: [UInt32] = []
        inward.reserveCapacity(corners.count)
        for i in stride(from: 0, to: corners.count - corners.count % 3, by: 3) {
            inward.append(corners[i])
            inward.append(corners[i + 2])
            inward.append(corners[i + 1])
        }
        plan.primitives = .triangles(inward)
        guard let mesh = try? MeshResource.generate(from: [plan]) else { return nil }
        let entity = ModelEntity(mesh: mesh, materials: [Toon.inkMaterial()])
        entity.name = "ink"
        return entity
    }

    /// 给一个现做的东西（吃的、乌云）里的每个模型套上描边。
    static func outline(_ entity: Entity, width: Float) {
        for child in Array(entity.children) { outline(child, width: width) }
        guard let component = entity.components[ModelComponent.self], component.materials.contains(where: { $0 is CustomMaterial }),
              let pieces = Self.pieces(of: entity) else { return }
        for piece in pieces {
            // 贴图接缝的地方点是分开的、朝向不一样，外壳会裂开：同一个位置的合成一个朝向
            var sums: [SIMD3<Float>: SIMD3<Float>] = [:]
            for (p, n) in zip(piece.points, piece.normals) { sums[p, default: .zero] += n }
            let normals = piece.points.indices.map { i -> SIMD3<Float> in
                let sum = sums[piece.points[i]] ?? .zero, long = simd_length(sum)
                return long > 1e-4 ? sum / long : piece.normals[i]
            }
            if let ink = shell(points: piece.points, normals: normals, corners: piece.corners, width: width) { entity.addChild(ink) }
        }
    }
}

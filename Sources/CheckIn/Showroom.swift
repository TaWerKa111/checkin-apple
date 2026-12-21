import SwiftUI
import RealityKit

#if os(macOS)
private typealias StudioColor = NSColor
#else
private typealias StudioColor = UIColor
#endif

private enum Location: String, CaseIterable {
    case studio = "Студия", parking = "Паркинг", night = "Ночной город"
}

// Keep the entity graph alive while orbiting. Only changes to the controls touch materials.
@MainActor private final class CoupeScene {
    let root = Entity()
    private let camera = PerspectiveCamera()
    private let environment = Entity()
    private let key = DirectionalLight()
    private var parts = [String: Entity]()
    private var doors = [(Entity, Transform, Float)]()

    func load() async throws {
        guard let url = CarArt.bundle.url(forResource: "Coupe", withExtension: "usdz") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let model = try await Entity(contentsOf: url)
        for name in ["Shell_Paint", "DoorL_Paint", "DoorR_Paint", "Shell_Rim", "Shell_Lamp", "Shell_Signal"] {
            guard let mesh = model.findEntity(named: name + "Mesh"), mesh.components[ModelComponent.self] != nil else {
                throw CocoaError(.fileReadCorruptFile)
            }
            parts[name] = mesh
        }
        for side in ["DoorL", "DoorR"] {
            for material in ["Paint", "Glass", "Steel", "Trim"] {
                guard let node = model.findEntity(named: side + "_" + material) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                doors.append((node, node.transform, side == "DoorL" ? 1 : -1))
            }
        }
        camera.camera.fieldOfViewInDegrees = 34
        for entity in [model, camera, environment, key] { root.addChild(entity) }
        key.look(at: .zero, from: [4, 7, 3], relativeTo: nil)
        let fill = DirectionalLight()
        fill.light.intensity = 950
        fill.look(at: .zero, from: [-4, 3, -4], relativeTo: nil)
        root.addChild(fill)
        let mesh = MeshResource.generateSphere(radius: 1)
        var material = UnlitMaterial(color: .black)
        material.blending = .transparent(opacity: .init(floatLiteral: 0.13))
        for level in 0..<8 {
            let shadow = ModelEntity(mesh: mesh, materials: [material])
            let inset = Float(level) * 0.05
            shadow.scale = [2.38 - inset, 0.002, 1.1 - inset]
            shadow.position.y = Float(level) * 0.0005
            root.addChild(shadow)
        }
    }

    #if DEBUG && os(macOS)
    func checkGeometry() throws {
        let closed = root.visualBounds(relativeTo: nil)
        open(true, animated: false)
        let opened = root.visualBounds(relativeTo: nil)
        guard closed.extents.x > 4.7, closed.extents.z < 2.3,
              opened.max.z > closed.max.z + 0.5, opened.min.z < closed.min.z - 0.5 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        open(false, animated: false)
        for location in Location.allCases {
            stage(location)
            orbit(yaw: 0.84, pitch: 0.24, aspect: 1.5)
            lights(true, signal: true)
            finish(paint: .blue, rims: .gray)
        }
    }
    #endif

    func orbit(yaw: Float, pitch: Float, aspect: Float) {
        let target = SIMD3<Float>(0, 0.66, 0)
        let distance = max(6.45, 9.8 / max(0.3, aspect))
        let view = SIMD3<Float>(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch))
        camera.look(at: target, from: target + distance * view, relativeTo: nil)
    }

    func open(_ value: Bool, animated: Bool) {
        for (door, closed, sign) in doors {
            var transform = closed
            if value { transform.rotation *= simd_quatf(angle: sign * 1.02, axis: [0, 0, 1]) }
            if animated {
                door.move(to: transform, relativeTo: door.parent, duration: 0.52, timingFunction: .easeInOut)
            } else { door.transform = transform }
        }
    }

    func finish(paint: Color, rims: Color) {
        for name in ["Shell_Paint", "DoorL_Paint", "DoorR_Paint"] {
            parts[name]?.components[ModelComponent.self]?.materials = [
                SimpleMaterial(color: StudioColor(paint), roughness: 0.23, isMetallic: true)
            ]
        }
        parts["Shell_Rim"]?.components[ModelComponent.self]?.materials = [
            SimpleMaterial(color: StudioColor(rims), roughness: 0.32, isMetallic: true)
        ]
    }

    func lights(_ enabled: Bool, signal: Bool) {
        parts["Shell_Lamp"]?.components[ModelComponent.self]?.materials = [
            UnlitMaterial(color: enabled ? .white : .darkGray)
        ]
        parts["Shell_Signal"]?.components[ModelComponent.self]?.materials = [
            UnlitMaterial(color: signal ? .orange : .darkGray)
        ]
    }

    func stage(_ location: Location) {
        environment.children.removeAll()
        let studio = location == .studio
        key.light.intensity = studio ? 4800 : location == .parking ? 2700 : 1800
        func block(_ parent: Entity, _ size: SIMD3<Float>, _ position: SIMD3<Float>, _ color: StudioColor, lit: Bool = false) {
            let material: any RealityKit.Material = lit ? UnlitMaterial(color: color) : SimpleMaterial(color: color, roughness: 0.7, isMetallic: false)
            let box = ModelEntity(mesh: .generateBox(size: size), materials: [material])
            box.position = position
            parent.addChild(box)
        }
        block(environment, [90, 0.1, 90], [0, -0.055, 0], StudioColor(white: studio ? 0.39 : 0.09, alpha: 1))
        if studio { return }
        if location == .parking {
            for z: Float in [-3, 3] {
                block(environment, [8, 0.003, 0.08], [0, 0, z], .lightGray)
            }
        }
        for i in 0..<24 {
            let column = Entity()
            column.orientation = simd_quatf(angle: Float(i) * .pi / 12, axis: [0, 1, 0])
            environment.addChild(column)
            if location == .night {
                let height = Float(4 + (i * 17 % 13))
                block(column, [9, height, 3], [0, height / 2, -40], StudioColor(white: 0.07, alpha: 1))
                for floor in 1..<Int(height / 2) {
                    let color: StudioColor = (floor + i).isMultiple(of: 4) ? .systemOrange : .systemTeal
                    block(column, [5, 0.24, 0.1], [0, Float(floor * 2), -38.45], color, lit: true)
                }
            } else {
                block(column, [0.9, 8, 0.9], [0, 4, -16], .gray)
                block(column, [1, 0.28, 1], [0, 1.1, -16], .systemYellow)
                block(column, [3.2, 0.1, 0.24], [0, 3.5, -15], .white, lit: true)
            }
        }
    }
}

struct Showroom: View {
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var scene = CoupeScene()
    @State private var loaded = false
    @State private var failed = false
    @State private var location = Location.studio
    @State private var doors = false
    @State private var headlights = true
    @State private var hazards = false
    @State private var orbiting = false
    @State private var paint = Color(red: 0.18, green: 0.46, blue: 0.89)
    @State private var rims = Color(white: 0.8)
    @State private var yaw: Float = 0.64
    @State private var pitch: Float = 0.24
    @GestureState private var drag = CGSize.zero

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("3D-студия").font(.title2.bold())
                Spacer()
                #if os(macOS)
                Button("На весь экран", systemImage: "arrow.up.left.and.arrow.down.right") {
                    NSApp.keyWindow?.toggleFullScreen(nil)
                }.labelStyle(.iconOnly)
                #endif
                Button("Готово", action: close).keyboardShortcut(.cancelAction)
            }.padding(.horizontal)
            Picker("Окружение", selection: $location) {
                ForEach(Location.allCases, id: \.self) { Text($0.rawValue) }
            }.pickerStyle(.segmented).frame(maxWidth: 410).padding(.horizontal)
            GeometryReader { geo in
                RealityView { content in
                    content.camera = .virtual
                    do {
                        try await scene.load()
                        scene.stage(location)
                        scene.finish(paint: paint, rims: rims)
                        scene.lights(headlights, signal: false)
                        content.add(scene.root)
                        loaded = true
                    } catch { failed = true }
                } update: { _ in
                    if loaded {
                        scene.orbit(yaw: yaw - Float(drag.width) * 0.008,
                                    pitch: clamp(pitch + Float(drag.height) * 0.006),
                                    aspect: Float(geo.size.width / max(1, geo.size.height)))
                    }
                }
                .contentShape(.rect)
                .gesture(DragGesture().updating($drag) { value, offset, _ in offset = value.translation }
                    .onEnded { value in
                        yaw -= Float(value.translation.width) * 0.008
                        pitch = clamp(pitch + Float(value.translation.height) * 0.006)
                        orbiting = false
                    })
                .overlay {
                    if failed { ContentUnavailableView("Не удалось открыть модель", systemImage: "cube") }
                    else if !loaded { ProgressView() }
                }
            }
            Text("Демонстрационное купе · Потяните, чтобы повернуть").font(.caption).foregroundStyle(.secondary)
            controls.disabled(!loaded)
        }
        .padding(.vertical, 20)
        #if os(macOS)
        .padding(.top, 24)
        #endif
        .background(LinearGradient(colors: [Color(white: 0.06), location == .studio ? .gray : Color(red: 0.07, green: 0.11, blue: 0.21)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .onChange(of: location) { scene.stage(location) }
        .onChange(of: doors) { scene.open(doors, animated: !reduced) }
        .onChange(of: paint) { scene.finish(paint: paint, rims: rims) }
        .onChange(of: rims) { scene.finish(paint: paint, rims: rims) }
        .task(id: [headlights, hazards, reduced, loaded]) {
            guard loaded else { return }
            var signal = hazards
            repeat {
                scene.lights(headlights, signal: signal)
                if !hazards || reduced { return }
                signal.toggle()
                try? await Task.sleep(for: .milliseconds(500))
            } while !Task.isCancelled
        }
        .task(id: orbiting && !reduced) {
            while orbiting && !reduced && !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(33))
                yaw += 0.006
            }
        }
    }

    #if DEBUG && os(macOS)
    static func verify() async throws {
        let model = CoupeScene()
        try await model.load()
        try model.checkGeometry()
    }
    #endif

    private func clamp(_ value: Float) -> Float { min(1.2, max(0.06, value)) }

    private var controls: some View {
        VStack(spacing: 14) {
            HStack {
                Toggle("Двери", systemImage: "car.side.front.open", isOn: $doors)
                Toggle("Свет", systemImage: "headlight.high.beam", isOn: $headlights)
                Toggle("Аварийка", systemImage: "exclamationmark.triangle", isOn: $hazards)
                Toggle("Вращение", systemImage: "rotate.3d", isOn: $orbiting).disabled(reduced)
            }
            .toggleStyle(.button).controlSize(.large)
            #if os(iOS)
            .labelStyle(.iconOnly)
            #endif
            HStack(spacing: 30) {
                ColorPicker("Кузов", selection: $paint, supportsOpacity: false).fixedSize()
                ColorPicker("Диски", selection: $rims, supportsOpacity: false).fixedSize()
            }
        }
    }
}

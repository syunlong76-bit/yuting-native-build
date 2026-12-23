import UIKit
import Metal
import RealityKit
import Combine

@main
final class App: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey:Any]? = nil) -> Bool {
        let w = UIWindow(frame: UIScreen.main.bounds)
        w.rootViewController = Room()
        window = w
        w.makeKeyAndVisible()
        return true
    }
}

struct Batch: Decodable {
    let role, name: String
    let offset, vertices, indices: Int
    let tex: Int?
    let rgb: [Float]
    let rough, metal: Float
}
typealias V = SIMD3<Float>
enum LoadFault: Error { case invalidAsset, noMetal }

final class Room: UIViewController {
    let stage = ARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
    let root = AnchorEntity(world: SIMD3<Float>.zero)
    let eye = PerspectiveCamera()
    let rotor = Entity(), sheer = Entity(), drape = Entity()
    var update: Cancellable?
    var textures = [String: TextureResource]()
    var yaw: Float = 1.34, pitch: Float = -0.12
    var goal = V(1.75,1.36,-1.32)
    var speed: Float = 0, running = false
    var fold: [Float] = [0,0], target: [Float] = [0,0]
    var samples = [Double]()
    override var prefersStatusBarHidden: Bool { true }
    override func loadView() { view = stage }

    override func viewDidLoad() {
        super.viewDidLoad()
        stage.environment.background = .color(UIColor(red: 0.78, green: 0.85, blue: 0.91, alpha: 1))
        stage.renderOptions.insert(.disableMotionBlur)
        stage.renderOptions.insert(.disableDepthOfField)
        stage.scene.addAnchor(root)
        for node in [rotor,sheer,drape] { root.addChild(node) }
        rotor.position = [0.282,0.999,-1.402]
        sheer.position.z = -0.449
        drape.position.z = -3.30
        eye.camera.fieldOfViewInDegrees = 62
        eye.position = goal
        root.addChild(eye)
        orient()
        let fill = DirectionalLight()
        fill.light.intensity = 1200
        fill.light.color = UIColor(red: 1,green: 0.94,blue: 0.86,alpha: 1)
        fill.look(at: .zero, from: [4,3,-0.3], relativeTo: nil)
        root.addChild(fill)
        let warm = PointLight()
        warm.light.intensity = 55
        warm.light.color = UIColor(red: 1, green: 0.73, blue: 0.45, alpha: 1)
        warm.position = [0.51,1.37,-1.48]
        root.addChild(warm)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(turn(_:)))
        pan.maximumNumberOfTouches = 1
        stage.addGestureRecognizer(pan)
        stage.addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(zoom(_:))))
        stage.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap(_:))))
        let label = UILabel()
        label.text = "雨庭唱片房　·　正在布置唱片墙"
        label.textAlignment = .center
        label.textColor = .white
        label.backgroundColor = UIColor(white: 0.09, alpha: 1)
        label.frame = stage.bounds
        label.autoresizingMask = [.flexibleWidth,.flexibleHeight]
        view.addSubview(label)
        Task { @MainActor in
            do {
                try await self.install()
                label.removeFromSuperview()
                self.update = self.stage.scene.subscribe(to: SceneEvents.Update.self) { [weak self] event in
                    self?.advance(event.deltaTime)
                }
            } catch {
                label.numberOfLines = 0
                label.text = "载入失败\n\(error)"
            }
        }
    }
    func file(_ name: String) throws -> URL {
        guard let url = Bundle.main.url(forResource: name, withExtension: nil, subdirectory: "Media") else { throw LoadFault.invalidAsset }
        return url
    }
    func image(_ name: String) throws -> TextureResource {
        if let t = textures[name] { return t }
        let t = try TextureResource.load(contentsOf: file(name), options: .init(semantic: name == "sun.png" ? .raw : .color))
        textures[name] = t
        return t
    }
    func install() async throws {
        guard let lib = MTLCreateSystemDefaultDevice()?.makeDefaultLibrary() else { throw LoadFault.noMetal }
        let shader = CustomMaterial.SurfaceShader(named: "daylight", in: lib)
        let data = try Data(contentsOf: file("room.bin"), options: .mappedIfSafe)
        let batches = try JSONDecoder().decode([Batch].self,from: Data(contentsOf: file("room.json")))
        let shadow = try image("sun.png")
        for b in batches {
            let node: Entity
            switch b.role {
            case "rotor": node = rotor
            case "sheer": node = sheer
            case "drape": node = drape
            default: node = root
            }
            var desc = MeshDescriptor(name: b.name)
            let end = b.offset + b.vertices*32
            guard end + b.indices*4 <= data.count else { throw LoadFault.invalidAsset }
            let center = node.position
            try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                let f = UnsafeRawBufferPointer(rebasing: raw[b.offset..<end]).bindMemory(to: Float.self)
                var xyz = [V](), normals = [V](), uv = [SIMD2<Float>]()
                xyz.reserveCapacity(b.vertices)
                for i in stride(from: 0,to: f.count,by: 8) {
                    xyz.append(V(f[i],f[i+1],f[i+2])-center)
                    normals.append(V(f[i+3],f[i+4],f[i+5]))
                    uv.append([f[i+6],f[i+7]])
                }
                desc.positions = .init(xyz)
                desc.normals = .init(normals)
                desc.textureCoordinates = .init(uv)
                let idx = UnsafeRawBufferPointer(rebasing: raw[end..<(end+b.indices*4)]).bindMemory(to: UInt32.self)
                guard idx.count % 3 == 0 else { throw LoadFault.invalidAsset }
                desc.primitives = .triangles(Array(idx))
            }
            var mat = try CustomMaterial(surfaceShader: shader, lightingModel: .lit)
            let base = try image(b.tex.map { "t\($0).png" } ?? "white.png")
            mat.baseColor = .init(texture: .init(base))
            mat.custom.texture = .init(shadow)
            let alpha: Float = b.role == "sheer" ? 0.49 : (b.name.contains("PMMA") ? 0.17 : 1)
            mat.custom.value = [b.rgb[0],b.rgb[1],b.rgb[2],b.name == "Pressed vinyl" ? -1 : alpha]
            mat.roughness = .init(floatLiteral: max(0.15,b.rough))
            mat.metallic = .init(floatLiteral: b.metal)
            if alpha < 1 { mat.blending = .transparent(opacity: .init(floatLiteral: 1)) }
            if alpha < 1 || b.role == "drape" || b.name.contains("Leaf") { mat.faceCulling = .none }
            let model = ModelEntity(mesh: try MeshResource.generate(from: [desc]), materials: [mat])
            model.name = b.name
            node.addChild(model)
            await Task.yield()
        }
    }
    func orient() {
        eye.orientation = simd_quatf(angle: yaw, axis: [0,1,0]) * simd_quatf(angle: pitch, axis: [1,0,0])
    }
    @objc func turn(_ g: UIPanGestureRecognizer) {
        let d = g.translation(in: stage)
        g.setTranslation(.zero,in: stage)
        let k = eye.camera.fieldOfViewInDegrees * 0.000065
        yaw -= Float(d.x)*k
        pitch = min(1.2,max(-1.41,pitch-Float(d.y)*k))
        orient()
    }
    @objc func zoom(_ g: UIPinchGestureRecognizer) {
        eye.camera.fieldOfViewInDegrees = max(22,min(79,eye.camera.fieldOfViewInDegrees/Float(g.scale)))
        g.scale = 1
    }
    @objc func tap(_ g: UITapGestureRecognizer) {
        guard let ray = stage.ray(through: g.location(in: stage)) else { return }
        let o = ray.origin, d = ray.direction
        if d.x < -0.001 {
            let p = o + d*((0.28-o.x)/d.x)
            if abs(p.z+1.44)<0.32 && abs(p.y-1.06)<0.27 { running.toggle(); return }
        }
        if d.x > 0.001 {
            let p = o + d*((4.14-o.x)/d.x)
            if p.y > 0.47 && p.y < 2.55 && -p.z > 0.44 && -p.z < 3.31 {
                let i = -p.z < 1.87 ? 0 : 1
                target[i] = 1-target[i]
                return
            }
        }
        guard d.y < -0.02 else { return }
        let p = o - d*(o.y/d.y)
        goal = [min(3.34,max(0.75,p.x)),1.36,min(-1.02,max(-3.23,p.z))]
    }
    func advance(_ elapsed: Double) {
        let dt = Float(min(0.08,elapsed))
        let diff = goal-eye.position
        eye.position += diff*min(1,1.35*dt/max(0.001,simd_length(diff)))
        speed += ((running ? 3.49066 : 0)-speed)*min(1,dt*5)
        if speed > 0.001 { rotor.orientation = simd_quatf(angle: speed*dt,axis: [0,-1,0])*rotor.orientation }
        for i in 0..<2 where fold[i] != target[i] {
            fold[i] += max(-dt,min(dt,target[i]-fold[i]))
            let t = fold[i]*fold[i]*(3-2*fold[i])
            let panel = i == 0 ? sheer : drape
            panel.scale.z = 1 + t*(i == 0 ? 4.91 : 7.45)
        }
        #if DEBUG
        samples.append(elapsed)
        if samples.count == 300 {
            print("Scene update Hz",300/samples.reduce(0,+),"p95 ms",samples.sorted()[284]*1000)
            samples.removeAll(keepingCapacity: true)
        }
        #endif
    }
}

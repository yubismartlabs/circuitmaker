import AppKit
import SceneKit
import ModelIO
import SceneKit.ModelIO
import ECADCore

enum ECADBoardOrientation: String, CaseIterable { case iso = "Isometric", top = "Top", bottom = "Bottom" }

/// Scene coordinates are millimeters. The board node converts the document's Y-down plane to SceneKit's Y-up world.
@MainActor final class ECADBoardScene {
    let scene = SCNScene()
    let board = SCNNode()
    private(set) var bodies: [UUID:SCNNode] = [:]
    private(set) var notices: [String] = []
    private var enclosure: SCNNode?
    private var originals: [ObjectIdentifier:NSColor] = [:]
    private var tagged: [(SCNNode,UUID? ,String?)] = []
    private let origin: ECADPoint
    private let extent: CGFloat
    private let copperGroup = SCNNode(), componentGroup = SCNNode(), silkGroup = SCNNode()

    init(snapshot: ECADSnapshot, projectFolder: URL?) {
        let d = snapshot.document, box = ECADBox(d.board.outline)
        origin = .init(x: (box.minX+box.maxX)/2,y: (box.minY+box.maxY)/2)
        extent = CGFloat(max(20,box.maxX-box.minX,box.maxY-box.minY))
        board.eulerAngles.x = -.pi/2
        board.position = SCNVector3(-origin.x,0,-origin.y)
        scene.rootNode.addChildNode(board)
        board.addChildNode(copperGroup); board.addChildNode(componentGroup); board.addChildNode(silkGroup)
        scene.background.contents = NSColor(calibratedWhite: 0.12,alpha: 1)
        func material(_ color: NSColor, metal: CGFloat = 0) -> SCNMaterial {
            let m = SCNMaterial(); m.diffuse.contents = color; m.metalness.contents = metal
            m.roughness.contents = 0.55; m.isDoubleSided = true; return m
        }
        let fr4 = material(NSColor(calibratedRed: 0.04,green: 0.30,blue: 0.19,alpha: 1))
        let copper = material(NSColor(calibratedRed: 0.78,green: 0.51,blue: 0.20,alpha: 1),metal: 0.7)
        let silk = material(.white), bodyMat = material(NSColor(white: 0.18,alpha: 1))
        func point(_ p: ECADPoint) -> NSPoint { .init(x: p.x,y: -p.y) }
        func path(_ points: [ECADPoint]) -> NSBezierPath {
            let p = NSBezierPath()
            if let first = points.first { p.move(to: point(first)); for v in points.dropFirst() { p.line(to: point(v)) }; p.close() }
            return p
        }
        func extrusion(_ path: NSBezierPath, depth: CGFloat, top: CGFloat, mat: SCNMaterial, parent: SCNNode) -> SCNNode {
            let shape = SCNShape(path: path, extrusionDepth: depth); shape.materials = [mat]
            let node = SCNNode(geometry: shape)
            // SCNShape may center its extrusion. Align its upper face to the requested plane.
            let (_,hi) = shape.boundingBox
            node.position.z = top-hi.z
            parent.addChildNode(node); return node
        }
        let outline = path(d.board.outline); outline.windingRule = .evenOdd
        func hole(_ p: ECADPoint, _ diameter: Double) {
            outline.appendOval(in: .init(x: p.x-diameter/2,y: -p.y-diameter/2,width: diameter,height: diameter))
        }
        for v in d.vias { hole(v.position,v.drill) }
        for c in d.components {
            guard let p = d.placements[c.id] else { continue }
            for pad in c.footprint.pads { if let drill = pad.drillDiameter { hole(p.world(pad.position),drill) } }
            for h in c.footprint.holes where h.drillOnBoard { hole(p.world(h.position),h.diameter) }
        }
        _ = extrusion(outline,depth: 1.6,top: 0.8,mat: fr4,parent: board)
        var netByPin: [PinReference:String] = [:]
        for n in snapshot.nets.values { for p in n.pins { netByPin[p] = n.name } }
        func tag(_ node: SCNNode, component: UUID? = nil, net: String? = nil) {
            func register(_ n: SCNNode) {
                if let geometry = n.geometry?.copy() as? SCNGeometry {
                    geometry.materials = geometry.materials.map { $0.copy() as! SCNMaterial }; n.geometry = geometry
                }
                tagged.append((n,component,net))
            }
            register(node)
            node.enumerateChildNodes { child,_ in register(child) }
        }
        func line(_ a: ECADPoint, _ b: ECADPoint, width: Double, z: CGFloat, mat: SCNMaterial, parent: SCNNode) -> SCNNode? {
            let length = ECADGeometry.distance(a,b)
            guard length > 0.00001 else { return nil }
            let geo = SCNBox(width: length,height: width,length: 0.035,chamferRadius: 0); geo.materials = [mat]
            let node = SCNNode(geometry: geo)
            node.position = SCNVector3((a.x+b.x)/2,-(a.y+b.y)/2,Double(z))
            node.eulerAngles.z = -CGFloat(atan2(b.y-a.y,b.x-a.x)); parent.addChildNode(node); return node
        }
        for t in d.traces where t.layer == .topCopper || t.layer == .bottomCopper {
            for (a,b) in zip(t.points,t.points.dropFirst()) {
                if let n = line(a,b,width: t.width,z: t.layer == .topCopper ? 0.82 : -0.82,mat: copper,parent: copperGroup) {
                    tag(n,net: netByPin[t.anchor])
                }
            }
        }
        for pour in d.pours where pour.layer == .topCopper || pour.layer == .bottomCopper {
            for s in ECADPourEngine.fill(pour,snapshot: snapshot) {
                let p = path([.init(x: s.x,y: s.y),.init(x: s.x+s.width,y: s.y),
                              .init(x: s.x+s.width,y: s.y+s.height),.init(x: s.x,y: s.y+s.height)])
                let n = extrusion(p,depth: 0.025,top: pour.layer == .topCopper ? 0.82 : -0.8,mat: copper,parent: copperGroup)
                tag(n,net: netByPin[pour.anchor])
            }
        }
        for v in d.vias {
            for z: CGFloat in [0.83,-0.83] {
                let ring = NSBezierPath(ovalIn: .init(x: v.position.x-v.diameter/2,y: -v.position.y-v.diameter/2,width: v.diameter,height: v.diameter))
                ring.windingRule = .evenOdd
                ring.appendOval(in: .init(x: v.position.x-v.drill/2,y: -v.position.y-v.drill/2,width: v.drill,height: v.drill))
                tag(extrusion(ring,depth: 0.03,top: z,mat: copper,parent: copperGroup),net: netByPin[v.anchor])
            }
        }
        for c in d.components {
            guard let p = d.placements[c.id] else { continue }
            for pad in c.footprint.pads {
                let polygon = ECADGeometry.padPolygon(pad,placement: p)
                for z: CGFloat in ((pad.drillDiameter ?? 0) > 0 ? [0.84,-0.82] : [p.bottom ? -0.8 : 0.84]) {
                    let shape = path(polygon); shape.windingRule = .evenOdd
                    if let drill = pad.drillDiameter {
                        let center = p.world(pad.position)
                        shape.appendOval(in: .init(x: center.x-drill/2,y: -center.y-drill/2,width: drill,height: drill))
                    }
                    let pin = c.symbol.pins.first { c.padNumbers(for: $0.pinNumber).contains(pad.padNumber) }
                    let net = pin.flatMap { netByPin[.init(c.id,$0.pinNumber)] }
                    tag(extrusion(shape,depth: 0.035,top: z,mat: copper,parent: copperGroup),component: c.id,net: net)
                }
            }
            let group = SCNNode()
            group.position = SCNVector3(p.position.x,-p.position.y,p.bottom ? -0.82 : 0.82)
            group.eulerAngles.z = -CGFloat(p.rotation * .pi/180)
            componentGroup.addChildNode(group)
            let local = SCNNode(); if p.bottom { local.eulerAngles.y = .pi }; group.addChildNode(local)
            var loaded = false
            if let asset = c.model3D {
                let url = asset.file.hasPrefix("/") ? URL(fileURLWithPath: asset.file) : projectFolder?.appendingPathComponent(asset.file)
                if let url, ["usdz","obj","dae","scn"].contains(url.pathExtension.lowercased()),
                   let imported = try? SCNScene(url: url,options: nil), !imported.rootNode.childNodes.isEmpty {
                    let transform = SCNNode(); transform.position = SCNVector3(asset.offset.x,asset.offset.y,asset.offset.z)
                    transform.eulerAngles = SCNVector3(asset.rotation.x * .pi/180,asset.rotation.y * .pi/180,asset.rotation.z * .pi/180)
                    let axes = SCNNode(); axes.eulerAngles.x = .pi/2
                    for child in imported.rootNode.childNodes { axes.addChildNode(child.clone()) }
                    transform.addChildNode(axes); local.addChildNode(transform); loaded = true
                } else { notices.append("\(c.designator) model unavailable or unsupported. Convert STEP to USDZ or OBJ.") }
            }
            if !loaded {
                let bounds: ECADBounds
                if let b = c.footprint.courtyard { bounds = b }
                else {
                    let pts = c.footprint.pads.map(\.position), b = ECADBox(pts,margin: 0.7)
                    bounds = .init(x: b.minX,y: b.minY,width: max(1,b.maxX-b.minX),height: max(1,b.maxY-b.minY))
                }
                let height = c.bodyHeightMM ?? 2.5
                let body = SCNBox(width: max(0.1,bounds.width),height: max(0.1,bounds.height),length: height,chamferRadius: 0.12)
                body.materials = [bodyMat]
                let n = SCNNode(geometry: body)
                n.position = SCNVector3(bounds.origin.x+bounds.width/2,-bounds.origin.y-bounds.height/2,height/2)
                local.addChildNode(n)
            }
            bodies[c.id] = group; tag(group,component: c.id)
            for g in c.footprint.silkscreen {
                for points in ECADGraphicGeometry.paths(g) {
                    let world = points.map(p.world)
                    for (a,b) in zip(world,world.dropFirst()) {
                        if let n = line(a,b,width: 0.12,z: p.bottom ? -0.84 : 0.84,mat: silk,parent: silkGroup) { tag(n,component: c.id) }
                    }
                }
            }
        }
        let distance = Float(max(20,box.maxX-box.minX,box.maxY-box.minY))
        let camera = SCNNode(); camera.name = "ECADCamera"; camera.camera = SCNCamera()
        camera.camera?.zNear = 0.1; camera.camera?.zFar = Double(distance)*100
        camera.position = SCNVector3(0, distance*0.95, distance*1.05)
        camera.look(at: SCNVector3Zero); scene.rootNode.addChildNode(camera)
    }

    func target(for node: SCNNode) -> (UUID?,String?)? {
        var n: SCNNode? = node
        while let current = n {
            if let entry = tagged.first(where: { $0.0 === current }) { return (entry.1,entry.2) }
            n = current.parent
        }
        return nil
    }
    func highlight(_ probe: ECADProbe?, collisions: Set<UUID>) {
        for (node,id,net) in tagged {
            guard let geo = node.geometry else { continue }
            let selected = id.map { probe?.componentIDs.contains($0) == true } ?? false
            let selectedNet: Bool
            if case let .net(n) = probe?.target { selectedNet = net == n } else { selectedNet = false }
            let collision = id.map(collisions.contains) ?? false
            for m in geo.materials {
                let key = ObjectIdentifier(m)
                if originals[key] == nil { originals[key] = (m.emission.contents as? NSColor) ?? .black }
                m.emission.contents = collision ? NSColor.systemRed.withAlphaComponent(0.6) :
                    (selected || selectedNet ? NSColor.systemYellow.withAlphaComponent(0.6) : originals[key] ?? .black)
            }
        }
    }
    func loadEnclosure(_ url: URL) throws {
        let imported = try SCNScene(url: url,options: nil)
        removeEnclosure()
        let node = SCNNode()
        for child in imported.rootNode.childNodes { node.addChildNode(child.clone()) }
        scene.rootNode.addChildNode(node); enclosure = node
    }
    func removeEnclosure() { enclosure?.removeFromParentNode(); enclosure = nil }
    func positionEnclosure(_ position: SCNVector3, rotation: SCNVector3) {
        enclosure?.position = position; enclosure?.eulerAngles = rotation
    }
    func visibility(copper: Bool, components: Bool, silk: Bool) {
        copperGroup.isHidden = !copper; componentGroup.isHidden = !components; silkGroup.isHidden = !silk
    }
    /// Moves the active camera along its view direction. Positive `delta` zooms in.
    func zoom(delta: Double, view: SCNView) {
        guard let camera = view.pointOfView, delta != 0 else { return }
        let step = Float(extent) * Float(0.16) * Float(delta)
        camera.simdPosition += camera.simdWorldFront * step
    }
    /// Enables or disables horizontal section clipping at `cutY` in world millimeters.
    func applySection(enabled: Bool, cutY: Float) {
        let snippet = """
        #pragma arguments
        float cutY;
        #pragma body
        float4 worldPos = scn_frame.inverseViewTransform * float4(_surface.position, 1.0);
        if (worldPos.y > cutY) { discard_fragment(); }
        """
        if sectionApplied != enabled {
            var seen = Set<ObjectIdentifier>()
            scene.rootNode.enumerateHierarchy { node, _ in
                guard let materials = node.geometry?.materials else { return }
                for m in materials where seen.insert(ObjectIdentifier(m)).inserted {
                    m.shaderModifiers = enabled ? [.surface: snippet] : nil
                }
            }
            sectionApplied = enabled
        }
        guard enabled else { return }
        var seen = Set<ObjectIdentifier>()
        scene.rootNode.enumerateHierarchy { node, _ in
            guard let materials = node.geometry?.materials else { return }
            for m in materials where seen.insert(ObjectIdentifier(m)).inserted {
                m.setValue(NSNumber(value: cutY), forKey: "cutY")
            }
        }
    }
    private var sectionApplied = false
    func orient(_ orientation: ECADBoardOrientation, orthographic: Bool, view: SCNView) {
        guard let camera = scene.rootNode.childNode(withName: "ECADCamera",recursively: false) else { return }
        view.pointOfView = camera
        camera.camera?.usesOrthographicProjection = orthographic
        camera.camera?.orthographicScale = Double(extent*0.85)
        let d = extent*1.15
        switch orientation {
        case .iso:
            camera.position = SCNVector3(0,d*0.95,d*1.05); camera.look(at: SCNVector3Zero)
        case .top:
            camera.position = SCNVector3(0,d,0)
            camera.look(at: SCNVector3Zero,up: SCNVector3(0,0,-1),localFront: SCNVector3(0,0,-1))
        case .bottom:
            camera.position = SCNVector3(0,-d,0)
            camera.look(at: SCNVector3Zero,up: SCNVector3(0,0,1),localFront: SCNVector3(0,0,-1))
        }
    }
    func focus(_ point: ECADPoint, view: SCNView) {
        guard let camera = view.pointOfView else { return }
        let target = board.convertPosition(SCNVector3(point.x,-point.y,0),to: nil)
        let distance: CGFloat = 35
        camera.position = SCNVector3(target.x,target.y+distance,target.z+distance)
        camera.look(at: target)
    }
    /// Conservative world-space bounding boxes per enclosure mesh. Enclosure coordinates use Y-up millimeters.
    func collisions() -> Set<UUID> {
        guard let enclosure else { return [] }
        func bounds(_ n: SCNNode) -> (SCNVector3,SCNVector3) {
            let (lo,hi) = n.boundingBox
            let pts = [lo.x,hi.x].flatMap { x in [lo.y,hi.y].flatMap { y in [lo.z,hi.z].map { z in n.convertPosition(SCNVector3(x,y,z),to: nil) } } }
            return (SCNVector3(pts.map(\.x).min() ?? 0,pts.map(\.y).min() ?? 0,pts.map(\.z).min() ?? 0),
                    SCNVector3(pts.map(\.x).max() ?? 0,pts.map(\.y).max() ?? 0,pts.map(\.z).max() ?? 0))
        }
        var meshes: [(SCNVector3,SCNVector3)] = []
        enclosure.enumerateChildNodes { n,_ in if n.geometry != nil { meshes.append(bounds(n)) } }
        return Set(bodies.compactMap { id,body in
            let (a,b) = bounds(body)
            return meshes.contains { lo,hi in a.x < hi.x && b.x > lo.x && a.y < hi.y && b.y > lo.y && a.z < hi.z && b.z > lo.z } ? id : nil
        })
    }
    func export(to url: URL) throws {
        let exportScene = SCNScene()
        exportScene.rootNode.addChildNode(board.clone())
        let asset = MDLAsset(scnScene: exportScene)
        guard MDLAsset.canExportFileExtension(url.pathExtension) else {
            throw ECADValidationError("This system cannot export \(url.pathExtension.uppercased()) through Model I/O. Try OBJ.")
        }
        try asset.export(to: url)
    }
}

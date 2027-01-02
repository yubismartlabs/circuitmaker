import SwiftUI
import SceneKit

struct PCBPreview: View {
    let board: PCBLayout
    @Environment(\.dismiss) private var dismiss
    private let scene: SCNScene
    init(board: PCBLayout) {
        self.board = board
        let scene = SCNScene()
        func material(_ color: NSColor, metal: CGFloat = 0) -> SCNMaterial {
            let m = SCNMaterial(); m.diffuse.contents = color
            m.metalness.contents = metal; m.roughness.contents = 0.55
            return m
        }
        let substrate = material(NSColor(calibratedRed: 0.04, green: 0.32, blue: 0.22, alpha: 1))
        let copper = material(NSColor(calibratedRed: 0.78, green: 0.52, blue: 0.19, alpha: 1), metal: 0.65)
        let body = material(NSColor(white: 0.16, alpha: 1))
        let moduleBoard = material(NSColor(calibratedRed: 0.02, green: 0.37, blue: 0.42, alpha: 1))
        let metal = material(NSColor(white: 0.7, alpha: 1), metal: 0.85)
        func position(_ p: PCBPoint, _ height: Float) -> SCNVector3 {
            SCNVector3(Float(p.x-board.width/2), height, Float(p.y-board.height/2))
        }
        func add(_ geometry: SCNGeometry, _ mat: SCNMaterial, _ pos: SCNVector3) {
            geometry.materials = [mat]
            let node = SCNNode(geometry: geometry); node.position = pos; scene.rootNode.addChildNode(node)
        }
        add(SCNBox(width: board.width, height: 1.6, length: board.height, chamferRadius: 0.1),
            substrate, SCNVector3Zero)
        for f in board.footprints where f.placed {
            for pad in f.pads {
                let center = f.world(pad.position)
                let geometry: SCNGeometry
                if pad.shape == "circle" && abs(pad.width-pad.height) < 0.001 {
                    geometry = SCNCylinder(radius: pad.width/2, height: 0.08)
                } else {
                    geometry = SCNBox(width: pad.width, height: 0.08, length: pad.height,
                                      chamferRadius: pad.shape == "oval" || pad.shape == "roundrect" ? min(pad.width,pad.height)/4 : 0)
                }
                geometry.materials = [copper]
                let node = SCNNode(geometry: geometry); node.position = position(center, 0.84)
                node.eulerAngles.y = -CGFloat((pad.angle+f.rotation) * .pi / 180)
                scene.rootNode.addChildNode(node)
                if (pad.drill ?? 0) > 0 {
                    add(geometry.copy() as! SCNGeometry, copper, position(center, -0.84))
                }
            }
            if f.isModule == true {
                let path = NSBezierPath()
                for (i,p) in UnoModule.boardOutline(f).enumerated() {
                    let local = PCBPoint(p.x-f.x,p.y-f.y).rotated(-f.rotation)
                    let point = NSPoint(x: local.x, y: -local.y)
                    if i == 0 { path.move(to: point) } else { path.line(to: point) }
                }
                path.close()
                let shape = SCNShape(path: path, extrusionDepth: 1.6); shape.materials = [moduleBoard]
                let node = SCNNode(geometry: shape)
                node.position = position(PCBPoint(f.x,f.y), 1.6)
                node.eulerAngles = SCNVector3(-CGFloat.pi/2, -CGFloat(f.rotation * .pi/180), 0)
                scene.rootNode.addChildNode(node)
                func assembly(_ x: Double, _ y: Double, _ w: Double, _ d: Double, _ h: Double, _ mat: SCNMaterial) {
                    let p = f.world(PCBPoint(x-6.35,y-24.13))
                    let g = SCNBox(width: w, height: h, length: d, chamferRadius: 0.15); g.materials = [mat]
                    let n = SCNNode(geometry: g); n.position = position(p, Float(1.6+h/2))
                    n.eulerAngles.y = -CGFloat(f.rotation * .pi/180); scene.rootNode.addChildNode(n)
                }
                assembly(-23.2,5.1,13.3,8.9,5,metal)
                assembly(-26.2,35.5,15.9,11.4,8,body)
                assembly(13,30.5,30,7,3,body)
                assembly(-16,6,6,6,1.5,body)
                for range in [1...8,9...14,15...22,23...28,29...32] {
                    let physical = UnoModule.footprint()?.pads ?? []
                    let labels = ["NC","IOREF","RESET","3V3","5V","GND","GND","VIN","A0","A1","A2","A3","SDA/A4","SCL/A5",
                                  "D0/RX","D1/TX","D2","D3","D4","D5","D6","D7","D8","D9","D10","D11","D12","D13","GND","AREF","SDA","SCL"]
                    let group = physical.filter { pad in
                        guard let index = labels.firstIndex(of: pad.label ?? "") else { return false }
                        return range.contains(index+1)
                    }
                    if let min = group.map({ $0.position.x }).min(), let max = group.map({ $0.position.x }).max(),
                       let y = group.first?.position.y {
                        assembly((min+max)/2+6.35, y+24.13, max-min+2.5, 2.5, 5, body)
                    }
                }
            } else if let first = f.pads.first {
                let points = f.pads.map { f.world($0.position) }
                let minX = points.map(\.x).min() ?? first.position.x, maxX = points.map(\.x).max() ?? first.position.x
                let minY = points.map(\.y).min() ?? first.position.y, maxY = points.map(\.y).max() ?? first.position.y
                let width = max(1.2, maxX-minX-0.7), depth = max(1.2, maxY-minY-0.7)
                add(SCNBox(width: width, height: 2.5, length: depth, chamferRadius: 0.2), body,
                    position(PCBPoint((minX+maxX)/2,(minY+maxY)/2), 2.1))
            }
        }
        for trace in board.traces {
            for (a,b) in zip(trace.points,trace.points.dropFirst()) {
                let length = PCBGeometry.distance(a,b)
                guard length > 0 else { continue }
                let geometry = SCNBox(width: length, height: 0.04, length: trace.width, chamferRadius: 0)
                geometry.materials = [copper]
                let node = SCNNode(geometry: geometry)
                node.position = position(PCBPoint((a.x+b.x)/2,(a.y+b.y)/2), trace.layer == .top ? 0.83 : -0.83)
                node.eulerAngles.y = -CGFloat(atan2(b.y-a.y,b.x-a.x))
                scene.rootNode.addChildNode(node)
            }
        }
        for via in board.vias {
            add(SCNCylinder(radius: via.diameter/2, height: 0.08), copper, position(via.point, 0.84))
            add(SCNCylinder(radius: via.diameter/2, height: 0.08), copper, position(via.point, -0.84))
        }
        let camera = SCNNode(); camera.camera = SCNCamera()
        camera.camera?.zFar = 5000
        let distance = Float(max(board.width,board.height))
        camera.position = SCNVector3(0, distance*0.85, distance*0.85)
        let look = SCNLookAtConstraint(target: scene.rootNode); look.isGimbalLockEnabled = true
        camera.constraints = [look]; scene.rootNode.addChildNode(camera)
        scene.background.contents = NSColor(white: 0.12, alpha: 1)
        self.scene = scene
    }
    var body: some View {
        VStack(spacing: 0) {
            PSDialogHeader(icon: "cube",
                           title: "PCB 3D Preview",
                           subtitle: "Drag to orbit and scroll to zoom. Component bodies are approximate.")
            PSHairline()
            SceneView(scene: scene, options: [.allowsCameraControl, .autoenablesDefaultLighting])
            PSDialogFooter {
                PSDialogButton(title: "Done", style: .primary, shortcut: .defaultAction) { dismiss() }
            }
        }
        .frame(width: 800, height: 600)
        .background(Color(nsColor: PSColor.panel))
    }
}

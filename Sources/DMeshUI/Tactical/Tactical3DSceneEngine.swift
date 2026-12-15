import Foundation
import SceneKit
import simd
import DMeshCore

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// High-performance 3D SceneKit tactical engine rendering real-world geographic disaster scenes.
/// Cross-platform across iOS (iPhone 12) and macOS (Rescue Station).
public final class Tactical3DSceneEngine: NSObject, @unchecked Sendable {
    public let scene: SCNScene
    public let cameraNode: SCNNode
    public let rootTerrainNode: SCNNode
    public let nodesGroup: SCNNode
    public let linksGroup: SCNNode
    public let effectsGroup: SCNNode
    
    private var node3DMap: [String: SCNNode] = [:]
    private var link3DMap: [String: SCNNode] = [:]
    private var pulseActions: [String: SCNAction] = [:]
    
    public var onNodeTapped: ((String) -> Void)?
    
    public override init() {
        self.scene = SCNScene()
        self.cameraNode = SCNNode()
        self.rootTerrainNode = SCNNode()
        self.nodesGroup = SCNNode()
        self.linksGroup = SCNNode()
        self.effectsGroup = SCNNode()
        
        super.init()
        
        setupSceneHierarchy()
        setupLighting()
        setupTacticalTerrain()
    }
    
    // MARK: - Scene Hierarchy & Lighting
    
    private func setupSceneHierarchy() {
        scene.rootNode.addChildNode(rootTerrainNode)
        scene.rootNode.addChildNode(nodesGroup)
        scene.rootNode.addChildNode(linksGroup)
        scene.rootNode.addChildNode(effectsGroup)
        
        // Setup Camera
        let camera = SCNCamera()
        camera.zNear = 0.5
        camera.zFar = 5000.0
        camera.fieldOfView = 55.0
        cameraNode.camera = camera
        
        // Initial overview camera position: elevated angle looking at center
        cameraNode.position = SCNVector3(0, 120, 150)
        cameraNode.eulerAngles = SCNVector3(-0.65, 0, 0)
        scene.rootNode.addChildNode(cameraNode)
    }
    
    private func setupLighting() {
        // 1. Ambient Tactical Light (Restrained slate-blue)
        let ambientLight = SCNLight()
        ambientLight.type = .ambient
        #if canImport(UIKit)
        ambientLight.color = UIColor(red: 0.15, green: 0.20, blue: 0.28, alpha: 1.0)
        #else
        ambientLight.color = NSColor(red: 0.15, green: 0.20, blue: 0.28, alpha: 1.0)
        #endif
        let ambientNode = SCNNode()
        ambientNode.light = ambientLight
        scene.rootNode.addChildNode(ambientNode)
        
        // 2. Directional Key Light (Simulating high-angle emergency searchlight)
        let directionalLight = SCNLight()
        directionalLight.type = .directional
        #if canImport(UIKit)
        directionalLight.color = UIColor(white: 0.85, alpha: 1.0)
        #else
        directionalLight.color = NSColor(white: 0.85, alpha: 1.0)
        #endif
        directionalLight.castsShadow = true
        let dirNode = SCNNode()
        dirNode.light = directionalLight
        dirNode.position = SCNVector3(100, 200, 100)
        dirNode.eulerAngles = SCNVector3(-0.9, 0.4, 0)
        scene.rootNode.addChildNode(dirNode)
    }
    
    // MARK: - Tactical Terrain & Geographic Ground Plane
    
    public func setupTacticalTerrain(gridSize: Float = 600.0) {
        rootTerrainNode.childNodes.forEach { $0.removeFromParentNode() }
        
        // 1. Ground Plane
        let groundGeo = SCNPlane(width: CGFloat(gridSize), height: CGFloat(gridSize))
        groundGeo.cornerRadius = 4.0
        let groundMat = SCNMaterial()
        
        #if canImport(UIKit)
        groundMat.diffuse.contents = UIColor(red: 0.04, green: 0.06, blue: 0.08, alpha: 1.0)
        groundMat.emission.contents = UIColor(red: 0.02, green: 0.03, blue: 0.05, alpha: 1.0)
        #else
        groundMat.diffuse.contents = NSColor(red: 0.04, green: 0.06, blue: 0.08, alpha: 1.0)
        groundMat.emission.contents = NSColor(red: 0.02, green: 0.03, blue: 0.05, alpha: 1.0)
        #endif
        groundMat.isDoubleSided = true
        groundGeo.materials = [groundMat]
        
        let groundNode = SCNNode(geometry: groundGeo)
        groundNode.eulerAngles = SCNVector3(-Float.pi / 2.0, 0, 0) // Lay flat on XZ plane
        groundNode.position = SCNVector3(0, -0.1, 0)
        rootTerrainNode.addChildNode(groundNode)
        
        // 2. Tactical Grid Lines (every 20 meters)
        let halfSize = gridSize / 2.0
        let step: Float = 25.0
        
        var gridPositions: [SCNVector3] = []
        for x in stride(from: -halfSize, through: halfSize, by: step) {
            gridPositions.append(SCNVector3(x, 0.05, -halfSize))
            gridPositions.append(SCNVector3(x, 0.05, halfSize))
        }
        for z in stride(from: -halfSize, through: halfSize, by: step) {
            gridPositions.append(SCNVector3(-halfSize, 0.05, z))
            gridPositions.append(SCNVector3(halfSize, 0.05, z))
        }
        
        let gridSource = SCNGeometrySource(vertices: gridPositions)
        var indices: [Int32] = []
        for i in 0..<Int32(gridPositions.count) {
            indices.append(i)
        }
        let gridElement = SCNGeometryElement(indices: indices, primitiveType: .line)
        let gridLinesGeo = SCNGeometry(sources: [gridSource], elements: [gridElement])
        let gridLinesMat = SCNMaterial()
        #if canImport(UIKit)
        gridLinesMat.diffuse.contents = UIColor(red: 0.12, green: 0.22, blue: 0.32, alpha: 0.5)
        #else
        gridLinesMat.diffuse.contents = NSColor(red: 0.12, green: 0.22, blue: 0.32, alpha: 0.5)
        #endif
        gridLinesGeo.materials = [gridLinesMat]
        
        let gridLinesNode = SCNNode(geometry: gridLinesGeo)
        rootTerrainNode.addChildNode(gridLinesNode)
        
        // 3. True North Indicator Arrow on Ground
        setupNorthIndicator(at: SCNVector3(-halfSize + 30.0, 0.2, -halfSize + 30.0))
    }
    
    /// Updates the ground terrain texture with an offline OSM tile
    public func updateTerrainTexture(with cgImage: CGImage) {
        if let groundNode = rootTerrainNode.childNodes.first,
           let groundGeo = groundNode.geometry as? SCNPlane,
           let groundMat = groundGeo.materials.first {
            #if canImport(UIKit)
            groundMat.diffuse.contents = UIImage(cgImage: cgImage)
            #else
            let rect = CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height)
            groundMat.diffuse.contents = NSImage(cgImage: cgImage, size: rect.size)
            #endif
        }
    }
    
    private func setupNorthIndicator(at position: SCNVector3) {
        let northGroup = SCNNode()
        northGroup.position = position
        
        // Red North Needle (points along -Z)
        let needleGeo = SCNCone(topRadius: 0.0, bottomRadius: 2.0, height: 10.0)
        let needleMat = SCNMaterial()
        #if canImport(UIKit)
        needleMat.diffuse.contents = UIColor.systemRed
        needleMat.emission.contents = UIColor(red: 0.8, green: 0.1, blue: 0.1, alpha: 1.0)
        #else
        needleMat.diffuse.contents = NSColor.systemRed
        needleMat.emission.contents = NSColor(red: 0.8, green: 0.1, blue: 0.1, alpha: 1.0)
        #endif
        needleGeo.materials = [needleMat]
        
        let needleNode = SCNNode(geometry: needleGeo)
        needleNode.eulerAngles = SCNVector3(-Float.pi / 2.0, 0, 0)
        needleNode.position = SCNVector3(0, 0.1, -5.0)
        northGroup.addChildNode(needleNode)
        
        // Compass Base Ring
        let ringGeo = SCNTorus(ringRadius: 8.0, pipeRadius: 0.4)
        let ringMat = SCNMaterial()
        #if canImport(UIKit)
        ringMat.diffuse.contents = UIColor(red: 0.3, green: 0.6, blue: 0.9, alpha: 0.8)
        #else
        ringMat.diffuse.contents = NSColor(red: 0.3, green: 0.6, blue: 0.9, alpha: 0.8)
        #endif
        ringGeo.materials = [ringMat]
        let ringNode = SCNNode(geometry: ringGeo)
        ringNode.position = SCNVector3(0, 0.1, 0)
        northGroup.addChildNode(ringNode)
        
        rootTerrainNode.addChildNode(northGroup)
    }
    
    // MARK: - Node Rendering (Survivor, Rescue Base, Relay)
    
    public func updateNode(
        _ node: TacticalNode,
        accuracyRadius: Float? = nil
    ) {
        let nodeId = node.id
        let targetPos = SCNVector3(node.worldPosition.x, node.worldPosition.y, node.worldPosition.z)
        
        let container: SCNNode
        if let existing = node3DMap[nodeId] {
            container = existing
            SCNTransaction.begin()
            SCNTransaction.animationDuration = 0.4
            container.position = targetPos
            SCNTransaction.commit()
        } else {
            container = SCNNode()
            container.name = "NODE_\(nodeId)"
            container.position = targetPos
            nodesGroup.addChildNode(container)
            node3DMap[nodeId] = container
            
            // Build custom 3D asset based on node role
            switch node.nodeType {
            case .survivor:
                buildSurvivorBeaconAsset(in: container, isSOS: node.isSOSOrigin, accuracyRadius: accuracyRadius)
            case .rescueStation:
                buildRescueStationAsset(in: container)
            case .relay:
                buildRelayNodeAsset(in: container)
            }
        }
    }
    
    public func removeNode(id: String) {
        if let existing = node3DMap.removeValue(forKey: id) {
            existing.removeFromParentNode()
        }
    }
    
    // MARK: - 3D Tactical Assets
    
    /// 3D Survivor Distress Beacon with Pulsing RF Waves and Accuracy Disc
    private func buildSurvivorBeaconAsset(in container: SCNNode, isSOS: Bool, accuracyRadius: Float?) {
        container.childNodes.forEach { $0.removeFromParentNode() }
        
        // 1. GPS Accuracy Disc on Ground
        if let radius = accuracyRadius, radius > 0 {
            let discGeo = SCNCylinder(radius: CGFloat(max(5.0, radius)), height: 0.1)
            let discMat = SCNMaterial()
            #if canImport(UIKit)
            discMat.diffuse.contents = UIColor(red: 1.0, green: 0.2, blue: 0.2, alpha: 0.18)
            discMat.emission.contents = UIColor(red: 1.0, green: 0.1, blue: 0.1, alpha: 0.15)
            #else
            discMat.diffuse.contents = NSColor(red: 1.0, green: 0.2, blue: 0.2, alpha: 0.18)
            discMat.emission.contents = NSColor(red: 1.0, green: 0.1, blue: 0.1, alpha: 0.15)
            #endif
            discGeo.materials = [discMat]
            let discNode = SCNNode(geometry: discGeo)
            discNode.position = SCNVector3(0, 0.05, 0)
            container.addChildNode(discNode)
        }
        
        // 2. Base Pedestal
        let baseGeo = SCNCylinder(radius: 2.2, height: 1.0)
        let baseMat = SCNMaterial()
        #if canImport(UIKit)
        baseMat.diffuse.contents = UIColor(white: 0.18, alpha: 1.0)
        #else
        baseMat.diffuse.contents = NSColor(white: 0.18, alpha: 1.0)
        #endif
        baseGeo.materials = [baseMat]
        let baseNode = SCNNode(geometry: baseGeo)
        baseNode.position = SCNVector3(0, 0.5, 0)
        container.addChildNode(baseNode)
        
        // 3. Glowing Distress Beacon Mast
        let mastGeo = SCNCylinder(radius: 0.6, height: 6.0)
        let mastMat = SCNMaterial()
        #if canImport(UIKit)
        mastMat.diffuse.contents = UIColor(red: 0.8, green: 0.1, blue: 0.1, alpha: 1.0)
        mastMat.emission.contents = UIColor(red: 1.0, green: 0.15, blue: 0.15, alpha: 0.9)
        #else
        mastMat.diffuse.contents = NSColor(red: 0.8, green: 0.1, blue: 0.1, alpha: 1.0)
        mastMat.emission.contents = NSColor(red: 1.0, green: 0.15, blue: 0.15, alpha: 0.9)
        #endif
        mastGeo.materials = [mastMat]
        let mastNode = SCNNode(geometry: mastGeo)
        mastNode.position = SCNVector3(0, 3.5, 0)
        container.addChildNode(mastNode)
        
        // 4. Hovering Distress Diamond
        let diamondGeo = SCNPyramid(width: 2.5, height: 3.5, length: 2.5)
        let diamondMat = SCNMaterial()
        #if canImport(UIKit)
        diamondMat.diffuse.contents = UIColor(red: 1.0, green: 0.2, blue: 0.2, alpha: 1.0)
        diamondMat.emission.contents = UIColor(red: 1.0, green: 0.2, blue: 0.2, alpha: 1.0)
        #else
        diamondMat.diffuse.contents = NSColor(red: 1.0, green: 0.2, blue: 0.2, alpha: 1.0)
        diamondMat.emission.contents = NSColor(red: 1.0, green: 0.2, blue: 0.2, alpha: 1.0)
        #endif
        diamondGeo.materials = [diamondMat]
        let diamondNode = SCNNode(geometry: diamondGeo)
        diamondNode.eulerAngles = SCNVector3(Float.pi, 0, 0)
        diamondNode.position = SCNVector3(0, 10.0, 0)
        container.addChildNode(diamondNode)
        
        // Diamond gentle bobbing & rotation animation
        let rotate = SCNAction.rotateBy(x: 0, y: CGFloat(Float.pi * 2.0), z: 0, duration: 4.0)
        diamondNode.runAction(SCNAction.repeatForever(rotate))
        
        let hoverUp = SCNAction.moveBy(x: 0, y: 1.2, z: 0, duration: 1.2)
        hoverUp.timingMode = .easeInEaseOut
        let hoverDown = hoverUp.reversed()
        diamondNode.runAction(SCNAction.repeatForever(SCNAction.sequence([hoverUp, hoverDown])))
        
        // 5. Concentric SOS Shockwave Pulse Ring
        let ringGeo = SCNTorus(ringRadius: 3.0, pipeRadius: 0.25)
        let ringMat = SCNMaterial()
        #if canImport(UIKit)
        ringMat.diffuse.contents = UIColor.systemRed
        ringMat.emission.contents = UIColor(red: 1.0, green: 0.1, blue: 0.1, alpha: 0.8)
        #else
        ringMat.diffuse.contents = NSColor.systemRed
        ringMat.emission.contents = NSColor(red: 1.0, green: 0.1, blue: 0.1, alpha: 0.8)
        #endif
        ringGeo.materials = [ringMat]
        let ringNode = SCNNode(geometry: ringGeo)
        ringNode.position = SCNVector3(0, 0.2, 0)
        container.addChildNode(ringNode)
        
        // Continuous pulse shockwave action
        let expand = SCNAction.scale(to: 6.0, duration: 1.8)
        let fadeOut = SCNAction.fadeOpacity(to: 0.0, duration: 1.8)
        let pulseGroup = SCNAction.group([expand, fadeOut])
        let reset = SCNAction.run { node in
            node.scale = SCNVector3(1, 1, 1)
            node.opacity = 0.9
        }
        ringNode.runAction(SCNAction.repeatForever(SCNAction.sequence([pulseGroup, reset])))
    }
    
    /// 3D Rescue Station Command Center Asset
    private func buildRescueStationAsset(in container: SCNNode) {
        container.childNodes.forEach { $0.removeFromParentNode() }
        
        // 1. Hexagonal Command Bunker
        let bunkerGeo = SCNCylinder(radius: 4.5, height: 2.5)
        let bunkerMat = SCNMaterial()
        #if canImport(UIKit)
        bunkerMat.diffuse.contents = UIColor(red: 0.12, green: 0.18, blue: 0.25, alpha: 1.0)
        bunkerMat.emission.contents = UIColor(red: 0.05, green: 0.15, blue: 0.25, alpha: 0.4)
        #else
        bunkerMat.diffuse.contents = NSColor(red: 0.12, green: 0.18, blue: 0.25, alpha: 1.0)
        bunkerMat.emission.contents = NSColor(red: 0.05, green: 0.15, blue: 0.25, alpha: 0.4)
        #endif
        bunkerGeo.materials = [bunkerMat]
        let bunkerNode = SCNNode(geometry: bunkerGeo)
        bunkerNode.position = SCNVector3(0, 1.25, 0)
        container.addChildNode(bunkerNode)
        
        // 2. Communications Radar Dish
        let dishGeo = SCNCylinder(radius: 2.2, height: 0.3)
        let dishMat = SCNMaterial()
        #if canImport(UIKit)
        dishMat.diffuse.contents = UIColor(red: 0.2, green: 0.7, blue: 0.9, alpha: 1.0)
        dishMat.emission.contents = UIColor(red: 0.1, green: 0.5, blue: 0.8, alpha: 0.7)
        #else
        dishMat.diffuse.contents = NSColor(red: 0.2, green: 0.7, blue: 0.9, alpha: 1.0)
        dishMat.emission.contents = NSColor(red: 0.1, green: 0.5, blue: 0.8, alpha: 0.7)
        #endif
        dishGeo.materials = [dishMat]
        let dishNode = SCNNode(geometry: dishGeo)
        dishNode.eulerAngles = SCNVector3(0.5, 0, 0)
        dishNode.position = SCNVector3(0, 5.0, 0)
        container.addChildNode(dishNode)
        
        // Radar continuous rotation
        let rotateRadar = SCNAction.rotateBy(x: 0, y: CGFloat(Float.pi * 2.0), z: 0, duration: 6.0)
        dishNode.runAction(SCNAction.repeatForever(rotateRadar))
        
        // 3. Cyan Perimeter Security Ring
        let perimeterGeo = SCNTorus(ringRadius: 7.5, pipeRadius: 0.2)
        let perMat = SCNMaterial()
        #if canImport(UIKit)
        perMat.diffuse.contents = UIColor(red: 0.1, green: 0.8, blue: 0.6, alpha: 0.8)
        perMat.emission.contents = UIColor(red: 0.1, green: 0.8, blue: 0.6, alpha: 0.6)
        #else
        perMat.diffuse.contents = NSColor(red: 0.1, green: 0.8, blue: 0.6, alpha: 0.8)
        perMat.emission.contents = NSColor(red: 0.1, green: 0.8, blue: 0.6, alpha: 0.6)
        #endif
        perimeterGeo.materials = [perMat]
        let perNode = SCNNode(geometry: perimeterGeo)
        perNode.position = SCNVector3(0, 0.15, 0)
        container.addChildNode(perNode)
    }
    
    /// 3D Mesh Relay Node Asset
    private func buildRelayNodeAsset(in container: SCNNode) {
        container.childNodes.forEach { $0.removeFromParentNode() }
        
        // Tetrahedral Relay Body
        let bodyGeo = SCNPyramid(width: 3.0, height: 4.5, length: 3.0)
        let bodyMat = SCNMaterial()
        #if canImport(UIKit)
        bodyMat.diffuse.contents = UIColor.systemOrange
        bodyMat.emission.contents = UIColor(red: 0.9, green: 0.5, blue: 0.1, alpha: 0.6)
        #else
        bodyMat.diffuse.contents = NSColor.systemOrange
        bodyMat.emission.contents = NSColor(red: 0.9, green: 0.5, blue: 0.1, alpha: 0.6)
        #endif
        bodyGeo.materials = [bodyMat]
        let bodyNode = SCNNode(geometry: bodyGeo)
        bodyNode.position = SCNVector3(0, 0, 0)
        container.addChildNode(bodyNode)
        
        // Rotating signal halo
        let haloGeo = SCNTorus(ringRadius: 2.8, pipeRadius: 0.15)
        let haloMat = SCNMaterial()
        #if canImport(UIKit)
        haloMat.diffuse.contents = UIColor(red: 1.0, green: 0.7, blue: 0.2, alpha: 0.7)
        #else
        haloMat.diffuse.contents = NSColor(red: 1.0, green: 0.7, blue: 0.2, alpha: 0.7)
        #endif
        haloGeo.materials = [haloMat]
        let haloNode = SCNNode(geometry: haloGeo)
        haloNode.position = SCNVector3(0, 3.0, 0)
        container.addChildNode(haloNode)
        
        let spin = SCNAction.rotateBy(x: 0, y: CGFloat(Float.pi * 2.0), z: 0, duration: 5.0)
        haloNode.runAction(SCNAction.repeatForever(spin))
    }
    
    // MARK: - Dynamic Mesh Links & Animated Packet Pulse
    
    public func updateLink(_ link: TacticalLink) {
        let linkId = link.id
        let p1 = SCNVector3(link.sourcePosition.x, link.sourcePosition.y + 2.0, link.sourcePosition.z)
        let p2 = SCNVector3(link.targetPosition.x, link.targetPosition.y + 2.0, link.targetPosition.z)
        
        let container: SCNNode
        if let existing = link3DMap[linkId] {
            container = existing
        } else {
            container = SCNNode()
            container.name = "LINK_\(linkId)"
            linksGroup.addChildNode(container)
            link3DMap[linkId] = container
        }
        
        container.childNodes.forEach { $0.removeFromParentNode() }
        
        // 1. Render 3D Cylinder between p1 and p2
        let distance = SCNVector3Distance(p1, p2)
        guard distance > 0.1 else { return }
        
        let linkCylinder = SCNCylinder(radius: link.isSOSPath ? 0.35 : 0.18, height: CGFloat(distance))
        let cylinderMat = SCNMaterial()
        
        if link.isSOSPath {
            #if canImport(UIKit)
            cylinderMat.diffuse.contents = UIColor.systemRed
            cylinderMat.emission.contents = UIColor(red: 1.0, green: 0.2, blue: 0.2, alpha: 0.8)
            #else
            cylinderMat.diffuse.contents = NSColor.systemRed
            cylinderMat.emission.contents = NSColor(red: 1.0, green: 0.2, blue: 0.2, alpha: 0.8)
            #endif
        } else {
            #if canImport(UIKit)
            cylinderMat.diffuse.contents = UIColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 0.7)
            cylinderMat.emission.contents = UIColor(red: 0.1, green: 0.4, blue: 0.8, alpha: 0.4)
            #else
            cylinderMat.diffuse.contents = NSColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 0.7)
            cylinderMat.emission.contents = NSColor(red: 0.1, green: 0.4, blue: 0.8, alpha: 0.4)
            #endif
        }
        linkCylinder.materials = [cylinderMat]
        
        let cylinderNode = SCNNode(geometry: linkCylinder)
        cylinderNode.position = SCNVector3((p1.x + p2.x) / 2.0, (p1.y + p2.y) / 2.0, (p1.z + p2.z) / 2.0)
        
        // Orient cylinder between p1 and p2
        orientCylinder(cylinderNode, from: p1, to: p2, distance: distance)
        container.addChildNode(cylinderNode)
        
        // 2. Animated Packet Hop Energy Pulse
        let pulseSphere = SCNSphere(radius: link.isSOSPath ? 0.7 : 0.4)
        let pulseMat = SCNMaterial()
        #if canImport(UIKit)
        pulseMat.diffuse.contents = link.isSOSPath ? UIColor.white : UIColor.cyan
        pulseMat.emission.contents = link.isSOSPath ? UIColor.white : UIColor.cyan
        #else
        pulseMat.diffuse.contents = link.isSOSPath ? NSColor.white : NSColor.cyan
        pulseMat.emission.contents = link.isSOSPath ? NSColor.white : NSColor.cyan
        #endif
        pulseSphere.materials = [pulseMat]
        
        let pulseNode = SCNNode(geometry: pulseSphere)
        pulseNode.position = p1
        container.addChildNode(pulseNode)
        
        let travel = SCNAction.move(to: p2, duration: link.isSOSPath ? 0.9 : 1.6)
        travel.timingMode = .easeInEaseOut
        let reset = SCNAction.move(to: p1, duration: 0.0)
        pulseNode.runAction(SCNAction.repeatForever(SCNAction.sequence([travel, reset])))
    }
    
    public func removeLink(id: String) {
        if let existing = link3DMap.removeValue(forKey: id) {
            existing.removeFromParentNode()
        }
    }
    
    private func orientCylinder(_ node: SCNNode, from p1: SCNVector3, to p2: SCNVector3, distance: Float) {
        let v1 = p1.simd
        let v2 = p2.simd
        let dir = simd_normalize(v2 - v1)
        let up = simd_float3(0, 1, 0)
        
        let axis = simd_cross(up, dir)
        let dot = simd_dot(up, dir)
        let angle = acos(max(-1.0, min(1.0, dot)))
        
        if simd_length(axis) > 0.001 {
            node.rotation = SCNVector4(axis.x, axis.y, axis.z, angle)
        }
    }
    
    // MARK: - Camera Controls & Transitions
    
    public func focusOn(position: SCNVector3, distance: Float = 60.0) {
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 1.0
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        
        let targetX = SCNFloat(position.floatX)
        let targetY = SCNFloat(position.floatY + distance * 0.7)
        let targetZ = SCNFloat(position.floatZ + distance * 0.8)
        
        cameraNode.position = SCNVector3(targetX, targetY, targetZ)
        cameraNode.look(at: position)
        
        SCNTransaction.commit()
    }
    
    public func resetToOverview(gridSize: Float = 600.0) {
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 1.0
        cameraNode.position = SCNVector3(0, 130, 160)
        cameraNode.eulerAngles = SCNVector3(-0.65, 0, 0)
        SCNTransaction.commit()
    }
}

// MARK: - SceneKit Cross-Platform Helpers

#if canImport(AppKit)
public typealias SCNFloat = CGFloat
#else
public typealias SCNFloat = Float
#endif

extension SCNVector3 {
    public var floatX: Float { Float(x) }
    public var floatY: Float { Float(y) }
    public var floatZ: Float { Float(z) }
    
    public var simd: simd_float3 {
        simd_float3(floatX, floatY, floatZ)
    }
}

private func SCNVector3Distance(_ a: SCNVector3, _ b: SCNVector3) -> Float {
    return simd_distance(a.simd, b.simd)
}

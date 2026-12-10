import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import RFB
@testable import RFBDemoServer

@Suite struct DemoDesktopTests {
    @Test func tracksDirtyRegions() {
        let desktop = DemoDesktop()
        #expect(desktop.takeDirtyRect() == desktop.bounds)
        #expect(desktop.takeDirtyRect() == nil)
        desktop.handlePointer(x: Int(desktop.checkbox.midX), y: Int(desktop.checkbox.midY), buttons: .left)
        let dirty = try? #require(desktop.takeDirtyRect())
        #expect(desktop.subscribed)
        #expect(dirty.map { $0.area < desktop.bounds.area / 4 } == true)
    }

    @Test func validatesEmptyName() {
        let desktop = DemoDesktop()
        desktop.handlePointer(x: Int(desktop.createButton.midX), y: Int(desktop.createButton.midY), buttons: .left)
        #expect(desktop.status == "Please enter your name.")
        #expect(desktop.statusIsError)
    }

    /// Writes a PNG of the demo desktop when `DEMO_SNAPSHOT_PATH` is set (used for docs).
    @Test func exportsSnapshotWhenRequested() throws {
        guard let path = ProcessInfo.processInfo.environment["DEMO_SNAPSHOT_PATH"] else { return }
        let desktop = DemoDesktop()
        let fb = Framebuffer(width: desktop.width, height: desktop.height)
        fb.write(desktop.bounds, pixels: desktop.pixels)
        let image = try #require(fb.makeImage())
        let destination = try #require(CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
    }
}

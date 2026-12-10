// A tiny VNC server that serves the interactive VNCChat demo desktop.
//
//   swift run --package-path Packages/VNCKit vnc-demo-server [--port 5901] [--password secret]
import Foundation
import RFBDemoServer

var port: UInt16 = 5901
var password: String?
var arguments = CommandLine.arguments.dropFirst().makeIterator()
while let argument = arguments.next() {
    switch argument {
    case "--port": port = arguments.next().flatMap(UInt16.init) ?? port
    case "--password": password = arguments.next()
    default:
        print("usage: vnc-demo-server [--port N] [--password P]")
        exit(2)
    }
}

let server = try DemoTCPServer(port: port, password: password)
server.start { print($0) }
print("VNCChat demo server listening on port \(port)\(password == nil ? "" : " (VNC password required)")")
dispatchMain()

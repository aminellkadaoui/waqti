import AppKit
import ImageIO
import UniformTypeIdentifiers
_ = NSApplication.shared
let args = CommandLine.arguments
let svg = URL(fileURLWithPath: args[1]), out = URL(fileURLWithPath: args[2])
guard let img = NSImage(contentsOf: svg) else { print("cannot load svg"); exit(1) }
let px = 1024
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
guard let cg = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                         bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { print("no ctx"); exit(1) }
cg.setFillColor(NSColor.black.cgColor); cg.fill(CGRect(x: 0, y: 0, width: px, height: px))
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: false)
img.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
NSGraphicsContext.restoreGraphicsState()
let image = cg.makeImage()!
let dest = CGImageDestinationCreateWithURL(out as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, image, nil)
CGImageDestinationFinalize(dest)
print("ok", out.path)

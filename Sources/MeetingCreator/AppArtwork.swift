import AppKit

@MainActor
enum AppArtwork {
    static var statusIcon: NSImage? {
        let size = NSSize(width: 18, height: 18)
        let icon = NSImage(size: size)
        for resource in ["StatusLamp", "StatusLamp@2x"] {
            guard let url = Bundle.main.url(forResource: resource, withExtension: "png"),
                  let data = try? Data(contentsOf: url),
                  let bitmap = NSBitmapImageRep(data: data) else { continue }
            bitmap.size = size
            icon.addRepresentation(bitmap)
        }
        if icon.representations.isEmpty {
            return NSImage(systemSymbolName: "video", accessibilityDescription: AppIdentity.name)
        }
        icon.isTemplate = true
        icon.accessibilityDescription = AppIdentity.name
        return icon
    }

    static func image(_ name: String, extension fileExtension: String) -> NSImage? {
        guard let url = Bundle.main.url(forResource: name, withExtension: fileExtension) else { return nil }
        return NSImage(contentsOf: url)
    }
}

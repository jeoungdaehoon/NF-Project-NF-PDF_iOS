import AppKit
@testable import NF_macOS

// Run against the Debug app's module and debug dylib, using only a temporary archive.
@main struct LiveMarkupSyncRegression {
    @MainActor static func main() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:directory) }
        let stroke = UUID().uuidString.lowercased()
        let picture = UUID().uuidString.lowercased()
        let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil, pixelsWide:8, pixelsHigh:8,
            bitsPerSample:8, samplesPerPixel:4, hasAlpha:true, isPlanar:false, colorSpaceName:.deviceRGB,
            bytesPerRow:0, bitsPerPixel:0)!
        bitmap.setColor(.blue, atX:2, y:3)
        let png = bitmap.representation(using:.png,properties:[:])!
        let items: [[String:Any]] = [
            ["id":stroke,"kind":"highlighter","color":"#3377cc","width":12,"markupLayer":"front",
             "points":[[10,20],[30,40]]],
            ["id":picture,"kind":"image","color":"#123456","width":1,"markupLayer":"back",
             "x":24,"y":52,"w":70,"h":60,"image":"data:image/png;base64," + png.base64EncodedString()]
        ]
        let layout = ["width": 900.0, "content": 700, "left": 45, "right": 23, "top": 12,
                      "inset": 88, "header": 56, "zoom": 0.9]
        let old = try JSONSerialization.data(withJSONObject:["annotations":items, "layout":layout])
        let local = try MacPDFLiveSurface.applySync(directory:directory,legacy:Data(),response:old)
        func readArchive() throws -> [[String:Any]] {
            let data = try MacPDFLiveSurface.syncData(directory:directory,legacy:local)
            let payload = try JSONSerialization.jsonObject(with:data) as! [String:Any]
            precondition(payload["layout"] as? [String:Double] == layout)
            return payload["annotations"] as! [[String:Any]]
        }
        var portable = try readArchive()
        precondition(portable.count == 2 && portable[0]["id"] as? String == stroke)
        precondition(portable[0]["kind"] as? String == "highlighter")
        precondition(portable[0]["points"] as? [[Double]] == [[10,20],[30,40]])
        precondition(portable[1]["markupLayer"] as? String == "back")
        precondition((portable[1]["image"] as? String)?.hasPrefix("data:image/png;base64,") == true)
        portable[1]["x"] = 108
        let moved = try JSONSerialization.data(withJSONObject:["annotations":portable,"keep":[stroke]])
        _ = try MacPDFLiveSurface.applySync(directory:directory,legacy:local,response:moved)
        let restored = try readArchive()
        precondition(restored[1]["x"] as? Int == 108 && restored[1]["id"] as? String == picture)
        precondition(FileManager.default.fileExists(atPath:directory.appendingPathComponent("before-sync.plist").path))
        print("macOS live markup archive round-trip passed")
    }
}

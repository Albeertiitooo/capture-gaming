import Foundation
import ImageIO

// Standard ICNS family of PNG records for normal and Retina displays.
let sizes = [("icp4",16,1),("ic11",16,2),("icp5",32,1),("ic12",32,2),
             ("ic07",128,1),("ic13",128,2),("ic08",256,1),("ic14",256,2),
             ("ic09",512,1),("ic10",512,2)]
func record(_ type:String,_ data:Data)->Data {
    var length=UInt32(data.count+8).bigEndian
    return Data(type.utf8)+Data(bytes:&length,count:4)+data
}
let base=URL(fileURLWithPath:CommandLine.arguments[1])
var family=Data()
for (type,size,scale) in sizes {
    let suffix=scale==1 ? "":"@2x"
    let path=base.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
    let data=try Data(contentsOf:path)
    guard let src=CGImageSourceCreateWithData(data as CFData,nil),
          let image=CGImageSourceCreateImageAtIndex(src,0,nil),
          image.width==size*scale,image.height==size*scale else {fatalError("Invalid image: \(path)")}
    family+=record(type,data)
}
let data=record("icns",family)
guard let src=CGImageSourceCreateWithData(data as CFData,nil),
      (0..<CGImageSourceGetCount(src)).contains(where:{CGImageSourceCreateImageAtIndex(src,$0,nil)?.width==1024}) else{fatalError("ICNS validation failed")}
try data.write(to:URL(fileURLWithPath:CommandLine.arguments[2]))

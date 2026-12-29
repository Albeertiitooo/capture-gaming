import Foundation

enum PictureMode: String, CaseIterable {
  case direct = "Direct"
  case clean = "Clean"
  case enhanced = "Enhanced"
  case ultra = "Ultra"
  case auto = "Auto"

  var usesSharpness: Bool { self == .enhanced || self == .ultra || self == .auto }
}

// CAS runs on luma before YUV conversion. Auto modulates its strength without
// changing the color grade or switching modes on every network sample.
struct Picture {
  var mode: PictureMode = .direct
  var strength: Float = 0.45
  var compare = false
  var qp: Double?

  func parameters(height: Int) -> SIMD4<Float> {
    let amount = min(max(strength, 0), 1)
    let split: Float = compare ? 1 : 0
    switch mode {
    case .direct: return .zero
    case .clean: return [0.75, 0, 0, split]
    case .enhanced: return [0.45, amount, 0, split]
    case .ultra: return [0.55, amount, 1, split]
    case .auto:
      let compression = Float(min(max(((qp ?? 28) - 22) / 18, 0), 1))
      let scale: Float = height <= 1080 ? 1 : 0.8
      return [0.25 + compression * 0.6, amount * scale * (1 - 0.65 * compression), 0, split]
    }
  }
}

func checkPicture() {
  var picture = Picture()
  picture.compare = true
  precondition(picture.parameters(height: 1440) == .zero)
  picture.mode = .clean
  precondition(picture.parameters(height: 1440).y == 0)
  picture.mode = .enhanced
  precondition(picture.parameters(height: 1440).y > 0)
  picture.mode = .ultra
  precondition(picture.parameters(height: 1440).z == 1)
  picture.mode = .auto
  picture.qp = 22
  let low = picture.parameters(height: 1440)
  picture.qp = 40
  let high = picture.parameters(height: 1440)
  precondition(high.x > low.x && high.y < low.y && high.w == 1)
  print("OK · native-resolution picture modes, split and adaptive strength")
}

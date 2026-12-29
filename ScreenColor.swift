import CoreVideo

let sampleWidth = 96
let sampleHeight = 54
let captureScale = 5

private let hueBinCount = 24
private let minColorfulness = 0.03
private let minColorToLightRatio = 0.15
private let saturationBoost = 3
private let darkScreenBrightness = 0.04
private let minChannelChange = 12
private let minBrightnessChange = 3

struct LampColor: Equatable {
    var red: Int
    var green: Int
    var blue: Int

    static let white = LampColor(red: 255, green: 255, blue: 255)

    var rgb: Int { red << 16 | green << 8 | blue }
}

struct LampState {
    var color: LampColor
    var brightness: Int

    func isNoticeablyDifferent(from other: LampState?) -> Bool {
        guard let other else { return true }
        if (brightness == 0) != (other.brightness == 0) { return true }
        if brightness == 0 { return false }
        return abs(brightness - other.brightness) >= minBrightnessChange
            || abs(color.red - other.color.red) >= minChannelChange
            || abs(color.green - other.color.green) >= minChannelChange
            || abs(color.blue - other.color.blue) >= minChannelChange
    }
}

func shrinkToSample(_ pixelBuffer: CVPixelBuffer) -> [SIMD3<Double>] {
    CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
    let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
    let bytes = CVPixelBufferGetBaseAddress(pixelBuffer)!.assumingMemoryBound(to: UInt8.self)

    var sample = [SIMD3<Double>](repeating: .zero, count: sampleWidth * sampleHeight)
    for y in 0..<sampleHeight * captureScale {
        for x in 0..<sampleWidth * captureScale {
            let bgra = bytes + y * bytesPerRow + x * 4
            sample[y / captureScale * sampleWidth + x / captureScale] +=
                SIMD3(Double(bgra[2]), Double(bgra[1]), Double(bgra[0]))
        }
    }
    let scale = 1 / (255 * Double(captureScale * captureScale))
    return sample.map { $0 * scale }
}

func computeLampState(sample: [SIMD3<Double>], maxBrightness: Int) -> LampState {
    let screenBrightness = sample.reduce(0) { $0 + $1.max() } / Double(sample.count)
    let brightness = screenBrightness < darkScreenBrightness
        ? 0 : max(1, Int((screenBrightness * Double(maxBrightness)).rounded()))
    return LampState(color: computeDominantColor(sample), brightness: brightness)
}

func computeDominantColor(_ sample: [SIMD3<Double>]) -> LampColor {
    var weights = [Double](repeating: 0, count: hueBinCount)
    var weightedColors = [SIMD3<Double>](repeating: .zero, count: hueBinCount)
    var totalBrightness = 0.0
    for pixel in sample {
        let hsv = toHSV(pixel)
        let weight = hsv.saturation * hsv.value
        let bin = Int((hsv.hue * Double(hueBinCount)).rounded()) % hueBinCount
        weights[bin] += weight
        weightedColors[bin] += pixel * weight
        totalBrightness += hsv.value
    }

    let totalColor = weights.reduce(0, +)
    if totalColor < max(minColorfulness * Double(sample.count), minColorToLightRatio * totalBrightness) {
        return .white
    }
    let dominantBin = weights.indices.max { weights[$0] < weights[$1] }!
    let average = toHSV(weightedColors[dominantBin] / weights[dominantBin])
    var paleness = 1.0
    for _ in 0..<saturationBoost { paleness *= 1 - average.saturation }
    return toBrightestRGB(hue: average.hue, saturation: 1 - paleness)
}

private func toHSV(_ pixel: SIMD3<Double>) -> (hue: Double, saturation: Double, value: Double) {
    let value = pixel.max()
    let range = value - pixel.min()
    guard range > 0 else { return (0, 0, value) }
    let sector: Double
    if pixel.x == value {
        sector = (pixel.y - pixel.z) / range
    } else if pixel.y == value {
        sector = 2 + (pixel.z - pixel.x) / range
    } else {
        sector = 4 + (pixel.x - pixel.y) / range
    }
    return ((sector < 0 ? sector + 6 : sector) / 6, range / value, value)
}

private func toBrightestRGB(hue: Double, saturation: Double) -> LampColor {
    func toChannel(_ offset: Double) -> Int {
        let position = (offset + hue * 6).truncatingRemainder(dividingBy: 6)
        return Int((255 * (1 - saturation * max(0, min(position, 4 - position, 1)))).rounded())
    }
    return LampColor(red: toChannel(5), green: toChannel(3), blue: toChannel(1))
}

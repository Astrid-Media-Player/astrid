import CoreGraphics
import Foundation

/// Silo supplies a complete Blu-ray SUP with absolute 90 kHz source timestamps.
/// Keep the compressed objects, sharing unchanged palettes and objects across
/// display sets. A seek only needs a binary search and one screen's pixels.
nonisolated struct PGSTimeline: Sendable {
    private let screens: [Screen]

    @concurrent
    static func parse(_ data: Data) async throws -> PGSTimeline {
        try PGSTimeline(data: data)
    }

    init(data: Data) throws {
        guard data.count <= 128 * 1024 * 1024 else { throw InvalidSUP() }
        var parser = Parser()
        var input = Reader(bytes: data[...])
        while !input.bytes.isEmpty {
            try Task.checkCancellation()
            guard try input.number(2) == 0x5047 else { throw InvalidSUP() }
            let time = Double(try input.number(4)) / 90_000
            _ = try input.number(4) // decoding timestamp
            let type = try input.number()
            let length = try input.number(2)
            guard input.bytes.count >= length else { throw InvalidSUP() }
            var body = Reader(bytes: input.bytes.prefix(length))
            input.bytes.removeFirst(length)
            try parser.read(type, time: time, body: &body)
        }
        guard parser.screens.contains(where: { !$0.layers.isEmpty }) else { throw InvalidSUP() }
        screens = parser.screens.sorted { $0.time < $1.time }
    }

    var count: Int { screens.count }

    func index(at time: Double) -> Int? {
        var low = 0, high = screens.count
        while low < high {
            let mid = (low + high) / 2
            if screens[mid].time <= time { low = mid + 1 } else { high = mid }
        }
        guard low > 0, !screens[low - 1].layers.isEmpty else { return nil }
        return low - 1
    }

    struct ImageLayer: Sendable {
        let image: CGImage
        let frame: CGRect
    }

    struct Frame: Sendable {
        let size: CGSize
        let layers: [ImageLayer]
    }

    @concurrent
    func render(_ index: Int) async throws -> Frame {
        let screen = screens[index]
        let layers = try screen.layers.map { layer in
            try Task.checkCancellation()
            let full = try layer.object.image(palette: screen.palette)
            let image: CGImage
            if let crop = layer.reference.crop {
                guard let cropped = full.cropping(to: crop) else { throw InvalidSUP() }
                image = cropped
            } else {
                image = full
            }
            return ImageLayer(image: image, frame: CGRect(
                origin: layer.reference.origin, size: CGSize(width: image.width, height: image.height)))
        }
        return Frame(size: screen.size, layers: layers)
    }

    private struct InvalidSUP: Error {}

    private struct Reader {
        var bytes: Data.SubSequence

        mutating func number(_ count: Int = 1) throws -> Int {
            guard bytes.count >= count else { throw InvalidSUP() }
            var result = 0
            for _ in 0..<count { result = result << 8 | Int(bytes.removeFirst()) }
            return result
        }

        mutating func point() throws -> CGPoint {
            try CGPoint(x: number(2), y: number(2))
        }

        mutating func size() throws -> CGSize {
            try CGSize(width: number(2), height: number(2))
        }
    }

    private struct Reference {
        let id: Int
        let origin: CGPoint
        let crop: CGRect?
    }

    private struct Layer {
        let reference: Reference
        let object: Bitmap
    }

    private struct Screen {
        let time: Double
        let size: CGSize
        let palette: [UInt32]
        let layers: [Layer]
    }

    private struct Parser {
        var screens: [Screen] = []
        var palettes: [Int: [UInt32]] = [:]
        var objects: [Int: Bitmap] = [:]
        var pending: [Int: Bitmap] = [:]
        var presentationTime: Double?
        var size = CGSize.zero
        var paletteID = 0
        var references: [Reference] = []

        mutating func read(_ type: Int, time: Double, body: inout Reader) throws {
            switch type {
            case 0x16: // Presentation composition, including explicit clears.
                presentationTime = time
                size = try body.size()
                guard size.width > 0, size.height > 0 else { throw InvalidSUP() }
                _ = try body.number(3) // frame rate and composition number
                if try body.number() & 0xc0 != 0 {
                    palettes.removeAll()
                    objects.removeAll()
                    pending.removeAll()
                }
                _ = try body.number() // palette update flag
                paletteID = try body.number()
                references.removeAll()
                let count = try body.number()
                guard count <= 64 else { throw InvalidSUP() }
                for _ in 0..<count {
                    let id = try body.number(2)
                    _ = try body.number() // window id, coordinates are plane-relative
                    let cropped = try body.number() & 0x80 != 0
                    let origin = try body.point()
                    let crop = cropped ? try CGRect(origin: body.point(), size: body.size()) : nil
                    references.append(Reference(id: id, origin: origin, crop: crop))
                }
            case 0x14: // Palette definition, possibly a partial update.
                let id = try body.number()
                _ = try body.number()
                var palette = palettes.removeValue(forKey: id) ?? Array(repeating: UInt32(0), count: 256)
                while !body.bytes.isEmpty {
                    let entry = try body.number()
                    palette[entry] = try color(&body)
                }
                palettes[id] = palette
            case 0x15: // Object fragments can be interleaved.
                let id = try body.number(2)
                _ = try body.number()
                let flags = try body.number()
                if flags & 0x80 != 0 {
                    let length = try body.number(3) - 4
                    let width = try body.number(2), height = try body.number(2)
                    guard length > 0, width > 0, height > 0, width * height <= 8_294_400 else {
                        throw InvalidSUP()
                    }
                    objects[id] = nil
                    pending[id] = Bitmap(width: width, height: height, length: length)
                }
                guard var bitmap = pending.removeValue(forKey: id) else { return }
                guard bitmap.data.count + body.bytes.count <= bitmap.length else { throw InvalidSUP() }
                bitmap.data.append(body.bytes)
                if flags & 0x40 != 0 {
                    guard bitmap.data.count == bitmap.length else { throw InvalidSUP() }
                    objects[id] = bitmap
                } else {
                    pending[id] = bitmap
                }
            case 0x80:
                guard let presentationTime else { return }
                self.presentationTime = nil
                guard references.isEmpty || palettes[paletteID] != nil else { return }
                var layers: [Layer] = []
                var pixels = 0
                for reference in references {
                    guard let object = objects[reference.id] else { return }
                    pixels += object.width * object.height
                    guard pixels <= 8_294_400 else { throw InvalidSUP() }
                    layers.append(Layer(reference: reference, object: object))
                }
                guard screens.count < 50_000 else { throw InvalidSUP() }
                screens.append(Screen(time: presentationTime, size: size,
                                      palette: palettes[paletteID] ?? [], layers: layers))
            default: break
            }
        }

        /// Limited-range YCrCb, BT.709 for HD and BT.601 for SD.
        func color(_ body: inout Reader) throws -> UInt32 {
            let y = 1.164 * (Double(try body.number()) - 16)
            let cr = Double(try body.number()) - 128
            let cb = Double(try body.number()) - 128
            let alpha = UInt32(try body.number())
            let hd = size.height > 576
            func channel(_ value: Double) -> UInt32 { UInt32(UInt8(clamping: Int(value.rounded()))) }
            let red = channel(y + (hd ? 1.793 : 1.596) * cr)
            let green = channel(y - (hd ? 0.213 : 0.392) * cb - (hd ? 0.533 : 0.813) * cr)
            let blue = channel(y + (hd ? 2.112 : 2.017) * cb)
            return (red << 24 | green << 16 | blue << 8 | alpha).bigEndian
        }
    }

    private struct Bitmap {
        let width: Int
        let height: Int
        let length: Int
        var data = Data()

        func image(palette: [UInt32]) throws -> CGImage {
            var pixels = [UInt32](repeating: 0, count: width * height)
            var input = Reader(bytes: data[...])
            var x = 0, y = 0
            while !input.bytes.isEmpty && y < height {
                var entry = try input.number()
                var run = 1
                if entry == 0 {
                    let flags = try input.number()
                    if flags == 0 {
                        try Task.checkCancellation()
                        y += 1
                        x = 0
                        continue
                    }
                    run = flags & 0x3f
                    if flags & 0x40 != 0 { run = try (run << 8) | input.number() }
                    if flags & 0x80 != 0 { entry = try input.number() }
                }
                guard run > 0, x + run <= width else { throw InvalidSUP() }
                let start = y * width + x
                for offset in start..<(start + run) { pixels[offset] = palette[entry] }
                x += run
            }
            let bytes = pixels.withUnsafeBytes { Data($0) }
            guard let provider = CGDataProvider(data: bytes as CFData),
                  let image = CGImage(width: width, height: height, bitsPerComponent: 8,
                      bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                      provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
            else { throw InvalidSUP() }
            return image
        }
    }
}

import CoreGraphics
import Foundation
import SwiftLibass

/// Each track owns its fonts and its libass state. No fonts are installed
/// into the process or the user's font collection.
actor StyledSubtitleRenderer {
    nonisolated let eventCount: Int
    private let state: State
    private let width: Int
    private let height: Int

    nonisolated private final class State {
        let library: OpaquePointer
        let renderer: OpaquePointer
        let track: UnsafeMutablePointer<ASS_Track>

        init?(script: Data, fonts: Data?) {
            guard script.count <= 16 * 1024 * 1024, let library = ass_library_init() else { return nil }
            ass_set_message_cb(library, { _, _, _, _ in }, nil)
            guard let renderer = ass_renderer_init(library) else {
                ass_library_done(library)
                return nil
            }
            if let fonts, fonts.count <= 48 * 1024 * 1024,
               let bundle = try? JSONDecoder().decode(FontBundle.self, from: fonts) {
                for font in bundle.items.prefix(64) where !font.data.isEmpty && font.data.count <= 16 * 1024 * 1024 {
                    font.data.withUnsafeBytes { bytes in
                        ass_add_font(library, font.name, bytes.bindMemory(to: CChar.self).baseAddress, Int32(bytes.count))
                    }
                }
            }
            ass_set_fonts(renderer, nil, "Helvetica", Int32(ASS_FONTPROVIDER_CORETEXT.rawValue), nil, 1)
            var buffer = script
            buffer.append(0)
            let track = buffer.withUnsafeMutableBytes { bytes in
                ass_read_memory(library, bytes.bindMemory(to: CChar.self).baseAddress, script.count, nil)
            }
            guard let track, track.pointee.n_events > 0 else {
                if let track { ass_free_track(track) }
                ass_renderer_done(renderer)
                ass_library_done(library)
                return nil
            }
            self.library = library
            self.renderer = renderer
            self.track = track
        }

        deinit {
            ass_free_track(track)
            ass_renderer_done(renderer)
            ass_library_done(library)
        }
    }

    nonisolated private struct FontBundle: Decodable {
        struct Font: Decodable { let name: String; let data: Data }
        let items: [Font]
    }

    @concurrent
    static func make(script: Data, fonts: Data?, aspect: Double) async -> StyledSubtitleRenderer? {
        StyledSubtitleRenderer(script: script, fonts: fonts, aspect: aspect)
    }

    init?(script: Data, fonts: Data?, aspect: Double) {
        guard let state = State(script: script, fonts: fonts) else { return nil }
        self.state = state
        eventCount = Int(state.track.pointee.n_events)
        let ratio = (0.25...4).contains(aspect) ? aspect : 16.0 / 9
        width = Int(min(1920, 1080 * ratio))
        height = Int(Double(width) / ratio)
        ass_set_frame_size(state.renderer, Int32(width), Int32(height))
    }

    enum Update: Sendable {
        case unchanged
        case display(PGSTimeline.Frame?)
    }

    /// libass supplies ordered monochrome coverage masks. Keep them in
    /// draw order and multiply coverage by the inverse ASS transparency.
    func render(seconds: Double) -> Update {
        guard seconds.isFinite, abs(seconds) < 1e9 else { return .display(nil) }
        var changed: Int32 = 0
        var next = ass_render_frame(state.renderer, state.track, Int64(seconds * 1000), &changed)
        guard changed != 0 else { return .unchanged }
        var layers: [PGSTimeline.ImageLayer] = []
        var remaining = 8_294_400
        while let pointer = next {
            let part = pointer.pointee
            next = part.next
            let w = Int(part.w), h = Int(part.h)
            guard w > 0, h > 0, let mask = part.bitmap, part.stride >= part.w else { continue }
            remaining -= w * h
            guard remaining >= 0, layers.count < 512 else { return .display(nil) }
            let rgb = part.color & 0xffffff00
            let opacity = 255 - (part.color & 255)
            var pixels = [UInt32](repeating: 0, count: w * h)
            for row in 0..<h {
                let line = mask.advanced(by: row * Int(part.stride))
                for x in 0..<w {
                    let alpha = UInt32(line[x]) * opacity / 255
                    pixels[row * w + x] = (rgb | alpha).bigEndian
                }
            }
            let bytes = pixels.withUnsafeBytes { Data($0) }
            guard let provider = CGDataProvider(data: bytes as CFData),
                  let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32,
                      bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                      provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
            else { continue }
            let frame = CGRect(x: Int(part.dst_x), y: Int(part.dst_y), width: w, height: h)
            layers.append(.init(image: image, frame: frame))
        }
        return .display(layers.isEmpty ? nil : .init(size: CGSize(width: width, height: height), layers: layers))
    }
}

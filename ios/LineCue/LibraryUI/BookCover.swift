import SwiftUI

struct BookCover: View {
    @Environment(Library.self) private var library
    let book: Book

    var body: some View {
        GeometryReader { bounds in
            let size = bounds.size
            ZStack(alignment: .leading) {
                if let image = library.artwork[book.id] {
                    Image(uiImage: image)
                        .resizable().scaledToFill()
                        .frame(width: size.width, height: size.height)
                } else {
                    TypographicCover(book: book, size: size)
                }
                LinearGradient(colors: [.black.opacity(0.22), .white.opacity(0.17), .black.opacity(0.08), .clear],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: size.width * 0.074)
            }
            .clipped()
        }
        .accessibilityHidden(true)
    }
}

struct CoverPalette {
    let sky: Color
    let ink: Color
    let sun: Color

    static func forBook(_ book: Book) -> Self {
        let options: [Self] = [
            .init(sky: Color(red: 0.78, green: 0.86, blue: 0.82), ink: Color(red: 0.11, green: 0.34, blue: 0.29), sun: .white),
            .init(sky: Color(red: 0.96, green: 0.84, blue: 0.67), ink: Color(red: 0.55, green: 0.22, blue: 0.14), sun: .orange),
            .init(sky: Color(red: 0.9, green: 0.84, blue: 0.86), ink: Color(red: 0.27, green: 0.21, blue: 0.41), sun: .white),
            .init(sky: Color(red: 0.76, green: 0.86, blue: 0.91), ink: Color(red: 0.07, green: 0.29, blue: 0.42), sun: Color(red: 0.96, green: 0.51, blue: 0.3))
        ]
        return options[(Int(book.id.prefix(1), radix: 16) ?? 0) % options.count]
    }
}

private struct TypographicCover: View {
    let book: Book
    let size: CGSize

    var body: some View {
        let palette = CoverPalette.forBook(book)
        let unit = size.width
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [palette.sky, Color(white: 0.99)], startPoint: .top, endPoint: .bottom)
            Canvas { context, size in
                let w = size.width, h = size.height
                context.fill(Path(ellipseIn: CGRect(x: w * 0.56, y: h * 0.46, width: w * 0.23, height: w * 0.23)),
                             with: .color(palette.sun))
                for index in 0..<6 {
                    var wave = Path()
                    let y = h * (0.61 + CGFloat(index) * 0.07)
                    let amplitude = (index.isMultiple(of: 2) ? 1.0 : -1.0) * h * 0.16
                    wave.move(to: CGPoint(x: 0, y: y))
                    wave.addCurve(to: CGPoint(x: w, y: y - h * 0.035),
                                  control1: CGPoint(x: w * 0.31, y: y - amplitude),
                                  control2: CGPoint(x: w * 0.68, y: y + amplitude))
                    wave.addLine(to: CGPoint(x: w, y: h))
                    wave.addLine(to: CGPoint(x: 0, y: h))
                    wave.closeSubpath()
                    context.fill(wave, with: .color(palette.ink.opacity(0.24 + Double(index) * 0.12)))
                }
            }
            VStack(alignment: .leading, spacing: unit * 0.06) {
                Text(book.title)
                    .font(.system(size: unit * 0.16, weight: .semibold, design: .serif))
                    .tracking(unit * 0.014)
                    .lineLimit(2).minimumScaleFactor(0.52)
                if !book.author.isEmpty {
                    Text(book.author).font(.system(size: unit * 0.066, design: .serif))
                        .tracking(unit * 0.02).lineLimit(1)
                }
            }
            .multilineTextAlignment(.leading)
            .foregroundStyle(palette.ink)
            .padding(.horizontal, unit * 0.115)
            .padding(.top, size.height * 0.11)
        }
    }
}

extension UIImage {
    var coverTint: Color? {
        guard let cgImage else { return nil }
        var pixel: [UInt8] = [0, 0, 0, 0]
        let drawn = pixel.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                          bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        guard drawn else { return nil }
        let color = UIColor(red: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255,
                            blue: CGFloat(pixel[2]) / 255, alpha: 1)
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0
        color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
        return Color(hue: hue, saturation: min(0.88, saturation * 1.32), brightness: min(0.68, max(0.36, brightness)))
    }
}

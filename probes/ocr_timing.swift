// Times Vision text recognition on a synthetic image (no screen content) with different options.
import CoreGraphics
import CoreText
import Foundation
import Vision

func image() -> CGImage {
    let ctx = CGContext(data: nil, width: 1200, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 1200, height: 400))
    let font = CTFontCreateWithName("Helvetica" as CFString, 30, nil)
    for (i, line) in ["The deployment finished without errors.", "Second line of synthetic text here.", "Third line for timing purposes."].enumerated() {
        let attr = CFAttributedStringCreate(nil, line as CFString, [kCTFontAttributeName: font] as CFDictionary)!
        ctx.textPosition = CGPoint(x: 30, y: 330 - CGFloat(i) * 45)
        CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
    }
    return ctx.makeImage()!
}
func run(_ label: String, level: VNRequestTextRecognitionLevel, detect: Bool, correction: Bool) {
    let req = VNRecognizeTextRequest()
    req.recognitionLevel = level
    req.usesLanguageCorrection = correction
    req.automaticallyDetectsLanguage = detect
    let t = Date()
    try? VNImageRequestHandler(cgImage: image(), options: [:]).perform([req])
    print(String(format: "%@: %.0f ms, lines=%d", label, Date().timeIntervalSince(t) * 1000, req.results?.count ?? -1))
}
run("accurate+detect (1st)", level: .accurate, detect: true, correction: true)
run("accurate+detect (2nd)", level: .accurate, detect: true, correction: true)
run("accurate no-detect", level: .accurate, detect: false, correction: true)
run("accurate no-detect (2nd)", level: .accurate, detect: false, correction: true)
run("fast", level: .fast, detect: false, correction: false)
run("fast (2nd)", level: .fast, detect: false, correction: false)

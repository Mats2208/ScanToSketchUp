import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Produces a small placeholder `preview.png` for a package. In Phase 2 this is
/// replaced by a snapshot of the reconstructed mesh.
public enum PreviewImage {

    public static func placeholderPNG(title: String) -> Data? {
        #if canImport(UIKit)
        let size = CGSize(width: 320, height: 200)
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { ctx in
            UIColor(red: 0.11, green: 0.13, blue: 0.16, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.boldSystemFont(ofSize: 20),
                .foregroundColor: UIColor.white,
            ]
            let text = title as NSString
            let bounds = text.boundingRect(with: size, options: .usesLineFragmentOrigin,
                                           attributes: attrs, context: nil)
            text.draw(at: CGPoint(x: (size.width - bounds.width) / 2,
                                  y: (size.height - bounds.height) / 2), withAttributes: attrs)
        }
        return image.pngData()
        #else
        return nil
        #endif
    }
}

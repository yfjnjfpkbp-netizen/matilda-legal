import SwiftUI
import AppKit

struct MatildaBrandMark: View {
    var body: some View {
        let suppliedLogo = Bundle.main.url(forResource: "matilda-logo", withExtension: "png").flatMap(NSImage.init(contentsOf:))
        Image(nsImage: suppliedLogo ?? NSImage())
            .resizable()
            .aspectRatio(contentMode: .fit)
            .accessibilityLabel("Matilda")
    }
}

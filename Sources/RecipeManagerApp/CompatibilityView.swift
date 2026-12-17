import SwiftUI
import RecipeCore

struct CompatibilityView: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            RecipeHeading(title: "Camera compatibility", subtitle: "Supported transfers and processor-family targets", symbol: "camera.badge.ellipsis")
            Text("Recipe transfers are enabled for X-M5 firmware 1.30, C1–C4. Download was tested; the complete macOS upload flow still needs testing.")
            Text("These cameras use X-Processor 5. Each additional model needs its own settings, slot and USB validation before transfers can be enabled.")
                .foregroundStyle(RecipeTheme.muted)
            List(CameraModel.processor5) { model in
                HStack {
                    Text(model.name)
                    Spacer()
                    Text(model.name == CameraProfile.xm5.model ? "Firmware 1.30 · experimental transfers" : "Transfers not enabled")
                        .font(.caption).foregroundStyle(RecipeTheme.muted)
                    Link("Specifications", destination: model.specificationURL)
                }
            }.scrollContentBackground(.hidden).background(RecipeTheme.panel, in: RoundedRectangle(cornerRadius: 12))
            Text("The offline editor currently uses X-M5 menus. This list identifies processor-family targets; it does not claim recipe compatibility for them.")
                .font(.caption).foregroundStyle(RecipeTheme.muted)
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.cancelAction) }
        }.padding(24).frame(width: 800, height: 620).recipeSurface()
    }
}

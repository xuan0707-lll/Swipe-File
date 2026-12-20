import AppIntents
import SwiftUI
import WidgetKit

@main
struct InspirationControlBundle: WidgetBundle {
    var body: some Widget {
        InspirationControl()
    }
}

struct InspirationControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.inspirationinbox.inspirationNext.Control.copy") {
            ControlWidgetButton(action: OpenCaptureIntent()) {
                Label("存到灵感库", systemImage: "wand.and.stars")
            }
        }
        .displayName("存到灵感库")
        .description("打开灵感库，粘贴刚复制的作品链接并自动保存。")
    }
}

import UIKit
import PoText

class HighlightViewController: ExampleBaseViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let style = PoText.Style(font: .system(size: 30), color: .systemBlue).underline()
        let text = PoText(style: style) {
            PoText("link1")
                .onTap(highlight: .systemRed.withAlphaComponent(0.3)) { print($0.selectedString) }
            " - "
            PoText("link2")
                .onTap(highlight: .systemYellow.withAlphaComponent(0.4)) { print($0.selectedString) }
                .onLongPress { print("Long press", $0.selectedString) }
        }
        let label = PoLabel(text).alignment(.center).lineLimit(nil)
        label.frame = view.bounds
        label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(label)
    }
}

import UIKit
import PoText

class CustomTailTruncationTokenViewController: ExampleBaseViewController {
    override func viewDidLoad() {
        super.viewDidLoad()

        let scroll = UIScrollView(frame: view.bounds)
        scroll.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(scroll)
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 18
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 24),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -40)
        ])

        let more = PoText {
            "… "
            PoText("more").foregroundColor(.systemBlue)
                .onTap { $0.label.lineLimit = nil }
        }
        let examples: [(String, PoText.Container.Truncation)] = [
            ("Head", .head()), ("Tail", .tail()), ("Middle", .middle()), ("Custom tail", .tail(more))
        ]
        let text = PoText("START0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZEND").font(.system(size: 20))
        for (title, mode) in examples {
            let heading = UILabel()
            heading.text = title
            heading.textColor = .secondaryLabel
            stack.addArrangedSubview(heading)
            let label = PoLabel(text).truncation(mode)
            label.isAccessibilityElement = true
            label.accessibilityIdentifier = "example-\(title)"
            label.configuration.insets = UIEdgeInsets(top: 10, left: 4, bottom: 10, right: 4)
            label.layer.borderWidth = 0.5
            label.layer.borderColor = UIColor.systemBlue.cgColor
            label.layer.cornerRadius = 6
            stack.addArrangedSubview(label)
        }
    }
}

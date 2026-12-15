//
//  AttachmentViewController.swift
//  KitDemo
//
//  Created by iOSer on 2019/8/26.
//  Copyright © 2019 黄中山. All rights reserved.
//

import UIKit
import PoText

class AttachmentViewController: ExampleBaseViewController {

    var label: PoLabel!
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        let switchSize = UISwitch().sizeThatFits(.zero)
        let images = ["001@2x", "022@2x", "019@2x", "056@2x", "085@2x"].compactMap { name -> UIImage? in
            guard let path = Bundle.main.path(forResource: name, ofType: "gif") else { return nil }
            return UIImage(contentsOfFile: path)
        }
        let text = PoText(style: .init(font: .system(size: 16))) {
            "This is UIImage attachment:"
            if let icon = UIImage(named: "dribbble64_imageio") {
                PoText.attachment(icon, alignment: .top)
            }
            "\nThis is UIView attachment:"
            PoText.attachment(size: switchSize) { UISwitch() }
            "\nThis is Animated Image attachment:"
            for image in images {
                PoText.attachment(size: image.size, alignment: .bottom) { UIImageView(image: image) }
            }
        }
        let more = PoText {
            "… "
            PoText("more").foregroundColor(.systemBlue)
                .onTap { context in
                    let label = context.label
                    label.size.height = label.sizeThatFits(label.bounds.size).height
                }
        }
        label = PoLabel(text, engine: .textKit1).lineLimit(nil).verticalAlignment(.top).truncation(.tail(more))
        label.size = CGSize(width: 300, height: 260)
        label.center = view.center
        view.addSubview(label)
        
        label.layer.borderWidth = 0.5
        label.layer.borderColor = UIColor(red: 0, green: 0.436, blue: 1, alpha: 1).cgColor
        
        let dot = newDotView()
        dot.center = CGPoint(x: label.width, y: label.height)
        dot.autoresizingMask = [.flexibleLeftMargin, .flexibleTopMargin]
        label.addSubview(dot)
        
        let gesture = GestureRecognizer()
        gesture.action = { [weak self] (gesture, state) in
            guard let self = self else { return }
            if state != .moved { return }
            let width = gesture.currentPoint.x
            let height = gesture.currentPoint.y
            self.label.width = width < 30 ? 30 : width
            self.label.height = height < 30 ? 30 : height
        }
        gesture.delegate = self
        label.addGestureRecognizer(gesture)
    }
    
    private func newDotView() -> UIView {
        let view = UIView()
        view.size = CGSize(width: 50, height: 50)
        
        let dot = UIView()
        dot.size = CGSize(width: 10, height: 10)
        dot.backgroundColor = UIColor(red: 0, green: 0.463, blue: 1, alpha: 1)
        dot.clipsToBounds = true
        dot.layer.cornerRadius = dot.width / 2
        dot.center = CGPoint(x: view.width / 2, y: view.height / 2)
        view.addSubview(dot)
        
        return view
    }
    
}

extension AttachmentViewController: UIGestureRecognizerDelegate {
    
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        let p = gestureRecognizer.location(in: label)
        if p.x < label.width - 40 { return false }
        if p.y < label.height - 40 { return false }
        return true
    }
}

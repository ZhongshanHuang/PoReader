//
//  StrokeViewController.swift
//  KitDemo
//
//  Created by 黄山哥 on 2019/8/27.
//  Copyright © 2019 黄中山. All rights reserved.
//

import UIKit
import PoText

class StrokeViewController: ExampleBaseViewController {

    override func viewDidLoad() {
        super.viewDidLoad()

        // Do any additional setup after loading the view.
        version2()
    }
    
    private func version1() {
        let text = makeText()
        
        let label = PoLabel(text, frame: CGRect(x: 0, y: 0, width: view.frame.width - 20, height: 0))
            .lineLimit(nil)
        label.sizeToFit()
        label.center = view.center
        view.addSubview(label)
    }
    
    private func version2() {
        let text = makeText()
        
        let label = PoLabel(text, frame: CGRect(x: 0, y: 0, width: view.frame.width - 20, height: 0))
            .lineLimit(nil)
        label.sizeToFit()
        label.center = view.center
        view.addSubview(label)
    }

    private func makeText() -> PoText {
        PoText(style: PoText.Style(font: .system(size: 30))) {
            PoText("Typography StrokeWidth -4").stroke(width: -4, color: .red)
            padding
            PoText("Typography StrokeWidth 0").stroke(width: 0, color: .orange)
            padding
            PoText("Typography StrokeWidth 4").stroke(width: 4, color: .green)
        }
    }
    
}

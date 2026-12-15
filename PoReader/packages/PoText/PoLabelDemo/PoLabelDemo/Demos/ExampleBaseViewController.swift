//
//  ExampleBaseViewController.swift
//  KitDemo
//
//  Created by iOSer on 2019/8/27.
//  Copyright © 2019 黄中山. All rights reserved.
//

import UIKit
import PoText

class ExampleBaseViewController: UIViewController {
    
    var padding: PoText {
        PoText("\n")
            .font(.systemFont(ofSize: 4))
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
    }
}

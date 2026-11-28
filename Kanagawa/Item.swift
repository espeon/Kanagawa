//
//  Item.swift
//  Kanagawa
//
//  Created by Natalie on 11/28/26.
//

import Foundation
import SwiftData

@Model
final class Item {
    var timestamp: Date
    
    init(timestamp: Date) {
        self.timestamp = timestamp
    }
}

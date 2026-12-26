import Cocoa
import SwiftUI

extension KeyboardConfig {
    var textColor: Color? {
        get {
            if let hex = textColorHex {
                return Color(hex: hex)
            } else {
                return nil
            }
        }

        set {
            let hex = newValue?.hexWithAlpha
            guard self.textColor?.hexWithAlpha != hex else { return }
            textColorHex = hex
        }
    }

    var bgColor: Color? {
        get {
            if let hex = bgColorHex {
                return Color(hex: hex)
            } else {
                return nil
            }
        }

        set {
            let hex = newValue?.hexWithAlpha
            guard self.bgColor?.hexWithAlpha != hex else { return }
            bgColorHex = hex
        }
    }
}

#if canImport(SwiftUI) && canImport(UIKit)
import AppLanguage
import SwiftUI
import UIKit

extension View {
    /// Names and titles: capitalises each word; the return key says Done.
    func nameKeyboard() -> some View {
        textInputAutocapitalization(.words).submitLabel(.done)
    }

    /// Boxes that search or filter: no autocorrect; the return key says Search.
    func searchKeyboard() -> some View {
        textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search)
    }

    /// Latitude and longitude. The decimal pad has no minus sign, which Ghana's longitudes need.
    func coordinateKeyboard() -> some View {
        keyboardType(.numbersAndPunctuation).autocorrectionDisabled().submitLabel(.done)
    }

    /// Number pads have no return key, so this adds a Done button above the keyboard.
    func keyboardDoneButton() -> some View {
        toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button(tr("Done")) {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
            }
        }
    }
}
#endif

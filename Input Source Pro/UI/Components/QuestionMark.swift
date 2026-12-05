import SwiftUI

struct QuestionMark<Content: View>: View {
    @State var isPresented: Bool = false

    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        Button(action: { isPresented.toggle() }) {
            SwiftUI.Image(systemName: "questionmark")
                .font(.system(size: 11, weight: .bold))
        }
        .buttonStyle(QuestionButtonStyle())
        .popover(isPresented: $isPresented, arrowEdge: .top) {
            content
        }
    }
}

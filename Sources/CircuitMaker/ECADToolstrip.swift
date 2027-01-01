import SwiftUI

/// Shared compact controls for the ECAD editors.
struct ECADToolstrip<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) { content() }.padding(.horizontal,12).padding(.vertical,8)
        }.scrollIndicators(.hidden).background(.bar)
    }
}
struct ECADToolGroup<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading,spacing: 3) {
            HStack(spacing: 3) { content() }
            Text(title.uppercased()).font(.system(size: 8,weight: .semibold)).foregroundStyle(.secondary)
                .padding(.leading,3)
        }
    }
}
struct ECADToolButton: View {
    let title: String
    let icon: String
    var selected = false
    var enabled = true
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: icon).font(.system(size: 15,weight: .medium)).frame(width: 25,height: 19)
                Text(title).font(.system(size: 10)).lineLimit(1)
            }.padding(.horizontal,5).padding(.vertical,4)
                .background(selected ? Color.accentColor.opacity(0.20) : .clear,in: RoundedRectangle(cornerRadius: 5))
        }.buttonStyle(.plain).disabled(!enabled).help(title)
    }
}
struct ECADToolDivider: View {
    var body: some View { Divider().frame(height: 42) }
}

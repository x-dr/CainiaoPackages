import SwiftUI

struct ParcelFilterView: View {
    let parcels: [ParcelItem]
    @State var draft: ParcelFilter
    let onApply: (ParcelFilter) -> Void
    @Environment(\.dismiss) private var dismiss

    private var matchingCount: Int { parcels.filter { draft.matches($0) }.count }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    ForEach(ParcelFilterGroup.allCases) { group in
                        let options = group.options(in: parcels)
                        if !options.isEmpty {
                            VStack(alignment: .leading, spacing: 12) {
                                Text(group.rawValue).font(.headline)
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: group == .recipient ? 140 : 78), spacing: 8)], spacing: 8) {
                                    ForEach(options, id: \.self) { option in
                                        let selected = draft.selected(group, option)
                                        Button {
                                            draft.toggle(group, option)
                                        } label: {
                                            Text(option)
                                                .font(.subheadline)
                                                .multilineTextAlignment(.center)
                                                .fixedSize(horizontal: false, vertical: true)
                                                .frame(maxWidth: .infinity, minHeight: 44)
                                                .padding(.horizontal, 5)
                                                .foregroundStyle(selected ? Color.accentColor : Color.primary)
                                                .background(selected ? Color.accentColor.opacity(0.10) : Color.clear, in: RoundedRectangle(cornerRadius: 10))
                                                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? Color.accentColor : Color.secondary.opacity(0.25), lineWidth: 1))
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityAddTraits(selected ? .isSelected : [])
                                    }
                                }
                                if group == .trade {
                                    Text("仅适用于淘宝、天猫、闲鱼订单。需有明确交易状态，物流签收不等于确认收货。")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                .padding(16)
            }
            .navigationTitle("筛选包裹")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    Text("符合条件 \(matchingCount) 件")
                        .font(.caption).foregroundStyle(.secondary)
                        .accessibilityAddTraits(.updatesFrequently)
                    HStack(spacing: 12) {
                        Button {
                            draft = ParcelFilter()
                        } label: {
                            Text("重置").frame(maxWidth: .infinity).frame(minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        Button {
                            onApply(draft)
                            dismiss()
                        } label: {
                            Text("确定").frame(maxWidth: .infinity).frame(minHeight: 44)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.bar)
            }
        }
        .presentationDragIndicator(.visible)
    }
}

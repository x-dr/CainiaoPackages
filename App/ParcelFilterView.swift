import SwiftUI
import UIKit

struct ParcelFilterView: View {
    let parcels: [ParcelItem]
    @State var draft: ParcelFilter
    let onApply: (ParcelFilter) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var matchingCount: Int { parcels.filter { draft.matches($0) }.count }

    private func groupSymbol(_ group: ParcelFilterGroup) -> String {
        switch group {
        case .kind: return "shippingbox"
        case .owner: return "person.2"
        case .logistics: return "location"
        case .trade: return "bag"
        case .carrier: return "paperplane"
        case .source: return "storefront"
        case .recipient: return "person.crop.circle"
        }
    }

    private func selectedCount(in group: ParcelFilterGroup, options: [String]) -> Int {
        options.filter { draft.selected(group, $0) }.count
    }

    private func clearGroup(_ group: ParcelFilterGroup, options: [String]) {
        for option in options where draft.selected(group, option) {
            draft.toggle(group, option)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(ParcelFilterGroup.allCases) { group in
                        let options = group.options(in: parcels)
                        if !options.isEmpty {
                            let activeCount = selectedCount(in: group, options: options)
                            VStack(alignment: .leading, spacing: 12) {
                                HStack(spacing: 7) {
                                    Image(systemName: groupSymbol(group))
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(activeCount > 0 ? ParcelAppearance.brand : Color.secondary)
                                        .accessibilityHidden(true)
                                    Text(group.rawValue)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    if activeCount > 0 {
                                        Text("已选 \(activeCount)")
                                            .font(.caption2.weight(.semibold).monospacedDigit())
                                            .foregroundStyle(ParcelAppearance.brand)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(ParcelAppearance.brandSoft, in: Capsule())
                                    }
                                    Spacer(minLength: 4)
                                    if activeCount > 0 {
                                        Button("清除") {
                                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                                                clearGroup(group, options: options)
                                            }
                                            UISelectionFeedbackGenerator().selectionChanged()
                                        }
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.secondary)
                                        .frame(minHeight: 32)
                                    }
                                }

                                ParcelFlowLayout(spacing: 8, lineSpacing: 8) {
                                    ForEach(options, id: \.self) { option in
                                        let selected = draft.selected(group, option)
                                        Button {
                                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                                                draft.toggle(group, option)
                                            }
                                            UISelectionFeedbackGenerator().selectionChanged()
                                        } label: {
                                            HStack(spacing: 5) {
                                                if selected {
                                                    Image(systemName: "checkmark")
                                                        .font(.caption2.weight(.bold))
                                                        .accessibilityHidden(true)
                                                }
                                                Text(option)
                                                    .font(.subheadline.weight(selected ? .semibold : .regular))
                                                    .lineLimit(2)
                                                    .multilineTextAlignment(.leading)
                                                    .fixedSize(horizontal: false, vertical: true)
                                            }
                                            .foregroundStyle(selected ? ParcelAppearance.brand : Color.primary)
                                            .padding(.horizontal, 13)
                                            .padding(.vertical, 10)
                                            .frame(minHeight: 44)
                                            .background(
                                                selected ? ParcelAppearance.brandSoft : ParcelAppearance.subtleInset,
                                                in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            )
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                                    .strokeBorder(
                                                        selected ? ParcelAppearance.brand : ParcelAppearance.cardBorder,
                                                        lineWidth: selected ? 1.2 : 0.75
                                                    )
                                            )
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(ParcelPressButtonStyle(scale: 0.97))
                                        .accessibilityAddTraits(selected ? .isSelected : [])
                                    }
                                }

                                if group == .trade {
                                    Text("仅适用于淘宝、天猫、闲鱼订单。需有明确交易状态，物流签收不等于确认收货。")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .padding(16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .parcelCard()
                        }
                    }
                }
                .padding(ParcelAppearance.screenPadding)
            }
            .background(ParcelAppearance.canvas.ignoresSafeArea())
            .navigationTitle("筛选包裹")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    Divider().overlay(ParcelAppearance.divider)
                    HStack(spacing: 12) {
                        Button {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                                draft = ParcelFilter()
                            }
                            UISelectionFeedbackGenerator().selectionChanged()
                        } label: {
                            Text(draft.isEmpty ? "重置" : "重置 (\(draft.count))")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(draft.isEmpty ? Color.secondary : Color.primary)
                                .frame(minWidth: 96, minHeight: 48)
                                .padding(.horizontal, 10)
                                .background(ParcelAppearance.muted, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        }
                        .buttonStyle(ParcelPressButtonStyle(scale: 0.97))
                        .disabled(draft.isEmpty)

                        Button {
                            onApply(draft)
                            dismiss()
                        } label: {
                            Text("查看 \(matchingCount) 件包裹")
                                .monospacedDigit()
                        }
                        .buttonStyle(ParcelPrimaryButtonStyle())
                        .accessibilityAddTraits(.updatesFrequently)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(.bar)
                }
            }
        }
        .presentationDragIndicator(.visible)
    }
}

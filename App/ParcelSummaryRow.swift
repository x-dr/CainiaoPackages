import SwiftUI
import UIKit

struct ParcelSummaryRow: View {
    let parcel: ParcelItem

    private var statusColor: Color {
        parcel.isSigned ? .secondary : (parcel.isArrived ? .green : .blue)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Text(parcel.statusText.isEmpty ? (parcel.isArrived ? "待取件" : "运输中") : parcel.statusText)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(statusColor)
                Spacer(minLength: 4)
                if parcel.isFriend { badge("亲友件", color: .purple) }
                if !parcel.sourceDesc.isEmpty {
                    badge(parcel.sourceDesc == "末端非淘包裹" ? "非淘包裹" : parcel.sourceDesc, color: .blue)
                }
                if let source = parcel.carrierSource, source.contains("+") {
                    badge(source, color: .teal)
                }
                if parcel.isSentParcel == true {
                    badge("寄件", color: .orange)
                }
            }
            HStack(alignment: .top, spacing: 10) {
                let thumb = parcel.imageURL.isEmpty ? parcel.logoURL : parcel.imageURL
                AsyncImage(url: URL(string: thumb)) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFit()
                    } else {
                        Image(systemName: "shippingbox").foregroundStyle(.secondary)
                    }
                }
                .frame(width: 52, height: 52)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(parcel.title.isEmpty ? (parcel.company.isEmpty ? "快递包裹" : parcel.company + "包裹") : parcel.title)
                        .font(.headline).foregroundStyle(.primary)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    if let sender = parcel.senderName, !sender.isEmpty {
                        Label("寄件方："+sender, systemImage: "shippingbox")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    if let shop = parcel.shopName, !shop.isEmpty {
                        Label(shop, systemImage: "storefront")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            if !parcel.company.isEmpty {
                Text(parcel.company).font(.caption).foregroundStyle(.secondary)
            }
            Text(parcel.mailNo).font(.subheadline.monospaced()).foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            if !parcel.receiverDisplay.isEmpty {
                Label(parcel.receiverDisplay, systemImage: "person")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !parcel.station.isEmpty {
                Label(parcel.station, systemImage: "mappin.and.ellipse")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !parcel.route.isEmpty {
                Text(parcel.route).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if parcel.isSigned, !parcel.signedDate.isEmpty {
                Text("签收 · " + String(parcel.signedDate.prefix(16)))
                    .font(.caption).foregroundStyle(.secondary)
            } else if !parcel.time.isEmpty {
                Text("更新 · " + String(parcel.time.prefix(16)))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !parcel.isSigned, !parcel.pickupCode.isEmpty {
                Text("取件码  " + parcel.pickupCode)
                    .font(.title3.bold().monospaced()).foregroundStyle(.green)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !parcel.isSigned, parcel.codeHidden {
                Text("取件码见短信 / 菜鸟 App").font(.subheadline).foregroundStyle(.orange)
            }
            if !parcel.latest.isEmpty && !parcel.isSigned {
                Text(parcel.latest).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func badge(_ label: String, color: Color) -> some View {
        Text(label).font(.caption.weight(.medium)).foregroundStyle(color)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(color.opacity(0.12), in: Capsule())
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct ParcelCopyButton: View {
    let title: String
    let value: String
    var body: some View {
        if !value.isEmpty {
            Button {
                UIPasteboard.general.string = value
                UISelectionFeedbackGenerator().selectionChanged()
            } label: {
                Label(title, systemImage: "doc.on.doc")
            }
        }
    }
}

struct ParcelCopyMenu: View {
    let parcel: ParcelItem
    var body: some View {
        ParcelCopyButton(title: "复制运单号", value: parcel.mailNo)
        if !parcel.isSigned {
            ParcelCopyButton(title: "复制取件码", value: parcel.pickupCode)
        }
        ParcelCopyButton(title: "复制商品名称", value: parcel.title)
        ParcelCopyButton(title: "复制店铺名称", value: parcel.shopName ?? "")
        Menu("复制其他信息") {
            ParcelCopyButton(title: "复制快递公司", value: parcel.company)
            ParcelCopyButton(title: "复制收件人", value: parcel.receiver)
            ParcelCopyButton(title: "复制收件号码", value: parcel.receiverPhone ?? "")
            ParcelCopyButton(title: "复制绑定备注", value: parcel.bindingRemark ?? "")
            ParcelCopyButton(title: "复制收件地址", value: parcel.detailAddress)
            ParcelCopyButton(title: "复制驿站地址", value: parcel.stationAddress ?? "")
            ParcelCopyButton(title: "复制快递员电话", value: parcel.postmanMobile)
            ParcelCopyButton(title: "复制驿站电话", value: parcel.stationPhone)
            ParcelCopyButton(title: "复制物流信息", value: parcel.latest)
        }
        ParcelCopyButton(title: "复制包裹摘要", value: summary)
    }

    private var summary: String {
        var fields: [(String, String)] = [
            ("运单号", parcel.mailNo), ("快递公司", parcel.company), ("状态", parcel.statusText),
            ("商品", parcel.title), ("店铺", parcel.shopName ?? ""), ("寄件方", parcel.senderName ?? ""), ("来源", parcel.sourceDesc),
            ("收件人", parcel.receiver), ("收件号码", parcel.receiverPhone ?? ""),
            ("绑定备注", parcel.bindingRemark ?? ""), ("线路", parcel.route),
            ("收件地址", parcel.detailAddress), ("驿站", parcel.station),
            ("驿站地址", parcel.stationAddress ?? ""), ("快递员电话", parcel.postmanMobile),
            ("驿站电话", parcel.stationPhone), ("最新物流", parcel.latest)
        ]
        if !parcel.isSigned { fields.append(("取件码", parcel.pickupCode)) }
        return fields.filter { !$0.1.isEmpty }.map { "\($0.0)：\($0.1)" }.joined(separator: "\n")
    }
}

struct CopyableParcelField: View {
    let title: String
    let value: String
    var monospaced: Bool

    init(_ title: String, value: String, monospaced: Bool = false) {
        self.title = title
        self.value = value
        self.monospaced = monospaced
    }

    var body: some View {
        if !value.isEmpty {
            LabeledContent(title) {
                Text(value)
                    .font(monospaced ? .body.monospaced() : .body)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .contentShape(Rectangle())
            .contextMenu { ParcelCopyButton(title: "复制" + title, value: value) }
            .accessibilityAction(named: Text("复制" + title)) {
                UIPasteboard.general.string = value
            }
        }
    }
}

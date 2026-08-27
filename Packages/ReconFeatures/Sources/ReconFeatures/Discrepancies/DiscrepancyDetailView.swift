import SwiftUI
import ReconDomain

/// Карточка расхождения: обе стороны рядом, различия выделены.
@MainActor
public struct DiscrepancyDetailView: View {
    private let model: DiscrepancyDetailViewModel

    public init(model: DiscrepancyDetailViewModel) {
        self.model = model
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(model.title)
                        .font(.title2.weight(.semibold))
                    Text(model.externalId)
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                }

                if let missing = model.missingSideText {
                    FailureBanner(message: missing)
                }

                comparison

                if let difference = model.amountDifferenceText {
                    callout(title: "Разница сумм", text: difference)
                }
                if let note = model.amountDifferenceNote {
                    callout(title: "Валюты", text: note)
                }
                if let time = model.timeDifferenceText {
                    callout(title: "Разница во времени", text: time)
                }
                if let note = model.note {
                    callout(title: "Пояснение", text: note)
                }

                Text(model.untrustedFieldNotice)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Расхождение")
    }

    private var comparison: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Поле").frame(maxWidth: .infinity, alignment: .leading)
                Text(Side.gateway.title).frame(maxWidth: .infinity, alignment: .leading)
                Text(Side.bank.title).frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.vertical, 8)
            Divider()
            ForEach(model.rows) { row in
                HStack(alignment: .top) {
                    Text(row.field)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(row.gateway)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(row.bank)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.callout)
                .padding(.vertical, 8)
                .background(row.differs ? Color.orange.opacity(0.14) : Color.clear)
                Divider()
            }
        }
        .textSelection(.enabled)
    }

    private func callout(title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(text)
                .font(.callout)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
    }
}

#Preview("Разошлись суммы") {
    NavigationStack {
        DiscrepancyDetailView(
            model: DiscrepancyDetailViewModel(discrepancy: SampleData.result.discrepancies[1])
        )
    }
}

#Preview("Нет в банке") {
    NavigationStack {
        DiscrepancyDetailView(
            model: DiscrepancyDetailViewModel(discrepancy: SampleData.result.discrepancies[2])
        )
    }
}

import SwiftUI
import ReconDomain

/// Список расхождений с фильтром по классу и двумя пустыми состояниями.
@MainActor
public struct DiscrepancyListView: View {
    /// Именно `@State`, а не просто `let`: экран создаётся заново при каждом
    /// перерисовывании стека навигации, и с обычным свойством выбранный
    /// пользователем фильтр сбрасывался бы на «Все».
    @State private var model: DiscrepancyListViewModel
    private let onSelect: (Discrepancy) -> Void

    public init(model: DiscrepancyListViewModel, onSelect: @escaping (Discrepancy) -> Void) {
        _model = State(initialValue: model)
        self.onSelect = onSelect
    }

    public var body: some View {
        VStack(spacing: 0) {
            filterStrip
            Divider()
            content
        }
        .navigationTitle("Расхождения")
        .searchable(text: $model.searchQuery, prompt: "Идентификатор или сумма")
    }

    private var filterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(model.filters) { filter in
                    Button {
                        model.selectedKind = filter.kind
                    } label: {
                        Text("\(filter.title) · \(filter.count)")
                            .font(.callout)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                    }
                    .buttonStyle(.plain)
                    .background(
                        model.selectedKind == filter.kind
                            ? Color.accentColor.opacity(0.22)
                            : Color.secondary.opacity(0.12),
                        in: Capsule()
                    )
                    // Выбранность чипа передана только цветом фона —
                    // VoiceOver его не видит. Метку при этом не трогаем:
                    // на текст «Дубль», «Разошлись суммы» и прочие опираются
                    // UI-тесты и сценарии Maestro.
                    .accessibilityAddTraits(
                        model.selectedKind == filter.kind ? [.isButton, .isSelected] : .isButton
                    )
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    @ViewBuilder
    private var content: some View {
        if model.isEmpty {
            ContentUnavailableView {
                // Галочка означает «сошлось» и на пустом поиске была бы
                // ложью: там ничего не сошлось, там просто не нашлось.
                Label(model.emptyTitle, systemImage: model.emptySymbol)
            } description: {
                if let hint = model.emptyHint { Text(hint) }
            }
        } else {
            List(model.visible) { discrepancy in
                Button {
                    onSelect(discrepancy)
                } label: {
                    DiscrepancyRowView(row: model.row(for: discrepancy))
                }
                .buttonStyle(.plain)
            }
            .listStyle(.plain)
        }
    }
}

/// Одна строка списка.
struct DiscrepancyRowView: View {
    let row: DiscrepancyRow

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(row.kind.title)
                        .font(.subheadline.weight(.semibold))
                    Spacer(minLength: 8)
                    if let amount = row.amountText {
                        Text(amount)
                            .font(.subheadline.monospacedDigit())
                    }
                }
                HStack(alignment: .firstTextBaseline) {
                    Text(row.externalId)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    if let date = row.dateText {
                        Text(date)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            // Строка открывает карточку, но выглядела как обычный текст:
            // это `Button` со стилем `.plain` внутри `List`, а он никакого
            // признака нажимаемости не рисует.
            Image(systemName: "chevron.forward")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}

#Preview("Есть расхождения") {
    NavigationStack {
        DiscrepancyListView(
            model: DiscrepancyListViewModel(discrepancies: SampleData.result.discrepancies),
            onSelect: { _ in }
        )
    }
}

#Preview("Расхождений нет") {
    NavigationStack {
        DiscrepancyListView(
            model: DiscrepancyListViewModel(discrepancies: []),
            onSelect: { _ in }
        )
    }
}

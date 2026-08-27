import Foundation
import ReconDomain

/// Вариант фильтра в списке расхождений.
public struct DiscrepancyFilter: Identifiable, Hashable, Sendable {
    /// `nil` — «Все».
    public let kind: DiscrepancyKind?
    public let count: Int

    public var id: String { kind?.rawValue ?? "all" }
    public var title: String { kind?.title ?? "Все" }

    public init(kind: DiscrepancyKind?, count: Int) {
        self.kind = kind
        self.count = count
    }
}

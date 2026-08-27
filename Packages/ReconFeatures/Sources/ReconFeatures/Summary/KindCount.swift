import Foundation
import ReconDomain

/// Сколько расхождений найдено в одном классе.
///
/// Отдельный тип, а не кортеж: в кортеж нельзя проложить `KeyPath`,
/// а `ForEach` без него не работает.
public struct KindCount: Identifiable, Hashable, Sendable {
    public var id: DiscrepancyKind { kind }
    public let kind: DiscrepancyKind
    public let count: Int

    public init(kind: DiscrepancyKind, count: Int) {
        self.kind = kind
        self.count = count
    }
}

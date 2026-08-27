import Foundation
import ReconDomain

/// Шаги навигации после импорта.
public enum ReconRoute: Hashable, Sendable {
    case summary
    case discrepancies
    case detail(Discrepancy)
    case export
}

import Foundation

/// Одна крупная цифра на экране сводки.
public struct SummaryMetric: Identifiable, Hashable, Sendable {
    public var id: String { title }
    public let title: String
    public let value: String

    public init(title: String, value: String) {
        self.title = title
        self.value = value
    }
}

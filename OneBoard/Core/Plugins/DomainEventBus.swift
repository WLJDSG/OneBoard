import Foundation

/// 跨上下文领域事件标记协议：所有跨模块传递的事件必须是不可变且线程安全的 `Sendable` 值。
public protocol OneBoardDomainEvent: Sendable {}

/// 剪贴板捕获到纯文本条目时发布的领域事件。
public struct ClipboardEntryCapturedEvent: OneBoardDomainEvent, Equatable {
    public let text: String
    public let sourceAppBundleID: String?
    public let createdAt: Date

    public init(text: String, sourceAppBundleID: String?, createdAt: Date) {
        self.text = text
        self.sourceAppBundleID = sourceAppBundleID
        self.createdAt = createdAt
    }
}

/// 剪贴板图片完成 OCR 识别后发布的领域事件。
public struct ClipboardImageOCRCompletedEvent: OneBoardDomainEvent, Equatable {
    public let ocrText: String
    public let sourceAppBundleID: String?

    public init(ocrText: String, sourceAppBundleID: String?) {
        self.ocrText = ocrText
        self.sourceAppBundleID = sourceAppBundleID
    }
}

/// 轻量级进程内领域事件总线：用于切断业务模块之间的双向直接依赖。
public final class DomainEventBus: @unchecked Sendable {
    public static let shared = DomainEventBus()

    public struct SubscriptionToken: Hashable, Sendable {
        fileprivate let id: UUID
        fileprivate let eventKey: ObjectIdentifier
    }

    private struct HandlerBox {
        let id: UUID
        let invoke: @Sendable (any OneBoardDomainEvent) -> Void
    }

    private let lock = NSLock()
    private var handlers: [ObjectIdentifier: [HandlerBox]] = [:]

    public init() {}

    @discardableResult
    public func subscribe<Event: OneBoardDomainEvent>(
        _ eventType: Event.Type = Event.self,
        handler: @escaping @Sendable (Event) -> Void
    ) -> SubscriptionToken {
        let key = ObjectIdentifier(eventType)
        let id = UUID()
        let box = HandlerBox(id: id) { event in
            if let typed = event as? Event {
                handler(typed)
            }
        }
        lock.lock()
        handlers[key, default: []].append(box)
        lock.unlock()
        return SubscriptionToken(id: id, eventKey: key)
    }

    public func unsubscribe(_ token: SubscriptionToken) {
        lock.lock()
        handlers[token.eventKey]?.removeAll { $0.id == token.id }
        if handlers[token.eventKey]?.isEmpty == true {
            handlers.removeValue(forKey: token.eventKey)
        }
        lock.unlock()
    }

    public func publish<Event: OneBoardDomainEvent>(_ event: Event) {
        let key = ObjectIdentifier(Event.self)
        lock.lock()
        let snapshot = handlers[key] ?? []
        lock.unlock()
        for box in snapshot {
            box.invoke(event)
        }
    }
}

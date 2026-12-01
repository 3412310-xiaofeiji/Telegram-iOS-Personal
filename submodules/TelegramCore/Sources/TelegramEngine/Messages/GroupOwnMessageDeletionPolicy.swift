// Copyright (c) 2026. GPL-2.0-or-later; see repository LICENSE.
import Foundation

/// Foundation-only policy used by the production wire adapter. No server author filter
/// or administrator privilege can widen this predicate.
public struct GroupOwnMessageDeletionPolicy {
    public struct Record {
        public let id: Int32
        public let peer: Int64
        public let author: Int64?
        public let cloud: Bool
        public let channelPeer: Bool
        public let userAuthor: Bool
        public let outgoing: Bool
        public let regular: Bool
        public init(id: Int32, peer: Int64, author: Int64?, cloud: Bool = true, channelPeer: Bool = true, userAuthor: Bool = true, outgoing: Bool = true, regular: Bool = true) {
            self.id = id; self.peer = peer; self.author = author; self.cloud = cloud
            self.channelPeer = channelPeer; self.userAuthor = userAuthor
            self.outgoing = outgoing; self.regular = regular
        }
    }
    public enum Failure: Error { case invalidPage, limitReached, invalidTransition }
    public let account: Int64
    public let peer: Int64
    public private(set) var offset: Int32 = 0
    public private(set) var pages = 0
    public private(set) var examined = 0
    public private(set) var complete = false
    public let pageLimit: Int
    public let channelPeer: Bool
    public init(account: Int64, peer: Int64, pageLimit: Int = 10000, channelPeer: Bool = true) {
        self.account = account; self.peer = peer; self.pageLimit = pageLimit; self.channelPeer = channelPeer
    }
    // Finite, mutually exclusive exclusion reasons; no IDs or text enter diagnostics.
    public enum Exclusion { case author, incoming, special }
    public private(set) var excludedAuthor = 0
    public private(set) var excludedIncoming = 0
    public private(set) var excludedSpecial = 0
    public func exclusion(_ r: Record) -> Exclusion? {
        if !r.userAuthor || r.author != account { return .author }
        if !r.outgoing { return .incoming }
        if !r.regular { return .special }
        return nil
    }
    public func accepts(_ r: Record) -> Bool {
        r.id > 0 && r.peer == peer && r.channelPeer == channelPeer && r.cloud && exclusion(r) == nil
    }
    /// Empty server page only. Short pages, count estimates and placeholders are NOT proof.
    public mutating func consume(_ records: [Record]) throws -> [Int32] {
        guard !complete, pages < pageLimit else { throw Failure.limitReached }
        guard records.count <= 100 else { throw Failure.invalidPage }
        var previous = offset == 0 ? Int64(Int32.max) + 1 : Int64(offset)
        for r in records {
            guard r.peer == peer, r.channelPeer == channelPeer, r.cloud, r.id > 0, Int64(r.id) < previous else { throw Failure.invalidPage }
            previous = Int64(r.id)
        }
        for r in records {
            switch exclusion(r) {
            case .author?: excludedAuthor += 1
            case .incoming?: excludedIncoming += 1
            case .special?: excludedSpecial += 1
            case nil: break
            }
        }
        pages += 1; examined += records.count
        if records.isEmpty { complete = true } else { offset = records.last!.id }
        return records.filter(accepts).map { $0.id }
    }
    /// Missing records are skipped; any injected, duplicate or wrong-peer response fails closed.
    public func revalidated(_ records: [Record], requested: [Int32]) throws -> [Int32] {
        let requestedSet = Set(requested)
        guard !requested.isEmpty, requested.count <= 100, requested.allSatisfy({ $0 > 0 }), requestedSet.count == requested.count else { throw Failure.invalidPage }
        var seen = Set<Int32>()
        for r in records {
            guard requestedSet.contains(r.id), r.peer == peer, r.channelPeer == channelPeer, r.cloud, seen.insert(r.id).inserted else { throw Failure.invalidPage }
        }
        return records.filter(accepts).map { $0.id }
    }
    public static func supportedChannel(flags: Int32, flags2: Int32) -> Bool {
        flags & (1 << 8) != 0 && flags & (1 << 5) == 0
            && flags & (1 << 2) == 0 && flags & (1 << 12) == 0 && flags2 & (1 << 17) == 0
    }
    public static func ordinaryWireMessage(flags: Int32, botMediated: Bool, signed: Bool, special: Bool) -> Bool {
        flags & (1 << 18) == 0 && flags & (1 << 14) == 0 && !botMediated && !signed && !special
    }
    public static func floodSeconds(_ text: String) -> Int? {
        for prefix in ["FLOOD_WAIT_", "FLOOD_PREMIUM_WAIT_"] where text.hasPrefix(prefix) {
            if let value = Int(text.dropFirst(prefix.count)), value > 0 { return value }
        }
        return nil
    }
}

/// Production ACK/cancellation accounting. Counts submitted IDs covered by successful
/// AffectedMessages, never a claim about newly removed messages. Failure keeps uncertainty.
public struct GroupOwnDeletionProgress {
    public private(set) var acknowledged = 0
    public private(set) var possiblyInFlight = 0
    public private(set) var stopped = false
    public init() {}
    public mutating func begin(_ ids: [Int32]) throws {
        guard !stopped, possiblyInFlight == 0, !ids.isEmpty, ids.count <= 100,
              ids.allSatisfy({ $0 > 0 }), Set(ids).count == ids.count else {
            throw GroupOwnMessageDeletionPolicy.Failure.invalidTransition
        }
        possiblyInFlight = ids.count
    }
    public mutating func acknowledge() throws {
        guard !stopped, possiblyInFlight > 0 else { throw GroupOwnMessageDeletionPolicy.Failure.invalidTransition }
        acknowledged += possiblyInFlight; possiblyInFlight = 0
    }
    public mutating func stop() { stopped = true }
}

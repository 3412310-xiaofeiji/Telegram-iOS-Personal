// Copyright (c) 2026. GPL-2.0-or-later; see repository LICENSE.
import XCTest
#if canImport(TelegramCore)
@testable import TelegramCore
#else
@testable import GroupOwnDeletePolicy
#endif

final class GroupOwnMessageDeletionPolicyTests: XCTestCase {
    typealias Policy = GroupOwnMessageDeletionPolicy
    private func r(_ id: Int32, peer: Int64 = 20, author: Int64? = 10, cloud: Bool = true, channel: Bool = true, user: Bool = true, out: Bool = true, regular: Bool = true) -> Policy.Record {
        .init(id: id, peer: peer, author: author, cloud: cloud, channelPeer: channel, userAuthor: user, outgoing: out, regular: regular)
    }
    func testExactAccountPeerNamespacesOutgoingAndOrdinaryRequired() {
        let p = Policy(account: 10, peer: 20)
        XCTAssertTrue(p.accepts(r(1)))
        for record in [r(1, author: 99), r(1, author: nil), r(1, peer: 21),
                       r(1, cloud: false), r(1, channel: false), r(1, user: false),
                       r(1, out: false), r(1, regular: false), r(0), r(-1)] {
            XCTAssertFalse(p.accepts(record))
        }
    }
    func testMixedSupergroupHistorySelectsOnlyOwnRegular() throws {
        var p = Policy(account: 10, peer: 20)
        XCTAssertEqual(try p.consume([r(100), r(99, author: 90), r(98, author: nil),
            r(97, user: false), r(96, out: false), r(95, regular: false), r(94)]), [100, 94])
        XCTAssertFalse(p.complete)
        XCTAssertEqual(p.examined, 7)
        XCTAssertEqual(try p.consume([]), [])
        XCTAssertTrue(p.complete)
    }
    func testRawSupergroupMustHaveMegagroupNotBroadcastNotLeftNotMonoforum() {
        XCTAssertTrue(Policy.supportedChannel(flags: 1 << 8, flags2: 0))
        XCTAssertFalse(Policy.supportedChannel(flags: 0, flags2: 0))
        for flags in [(1 << 8) | (1 << 5), (1 << 8) | (1 << 2), (1 << 8) | (1 << 12), 1 << 5] as [Int32] {
            XCTAssertFalse(Policy.supportedChannel(flags: flags, flags2: 0))
        }
        XCTAssertFalse(Policy.supportedChannel(flags: 1 << 8, flags2: 1 << 17))
    }
    func testWireBotScheduledSignaturePostAndSpecialExclusions() {
        XCTAssertTrue(Policy.ordinaryWireMessage(flags: 2, botMediated: false, signed: false, special: false))
        XCTAssertFalse(Policy.ordinaryWireMessage(flags: 2 | (1 << 18), botMediated: false, signed: false, special: false))
        XCTAssertFalse(Policy.ordinaryWireMessage(flags: 2 | (1 << 14), botMediated: false, signed: false, special: false))
        XCTAssertFalse(Policy.ordinaryWireMessage(flags: 2, botMediated: true, signed: false, special: false))
        XCTAssertFalse(Policy.ordinaryWireMessage(flags: 2, botMediated: false, signed: true, special: false))
        XCTAssertFalse(Policy.ordinaryWireMessage(flags: 2, botMediated: false, signed: false, special: true))
    }
    func testShortPageNeverProvesCompletionOrSkipsLaterHistory() throws {
        var p = Policy(account: 10, peer: 20)
        XCTAssertEqual(try p.consume([r(100)]), [100])
        XCTAssertFalse(p.complete)
        XCTAssertEqual(p.offset, 100)
        XCTAssertEqual(try p.consume([r(50)]), [50])
        XCTAssertFalse(p.complete)
        _ = try p.consume([])
        XCTAssertTrue(p.complete)
        XCTAssertThrowsError(try p.consume([]))
    }
    func testDuplicateInclusiveRepeatedAscendingAndNoProgressFailClosed() throws {
        for page in [[r(9), r(9)], [r(8), r(9)], [r(0)]] {
            var p = Policy(account: 10, peer: 20)
            XCTAssertThrowsError(try p.consume(page))
            XCTAssertFalse(p.complete)
            XCTAssertEqual(p.pages, 0)
        }
        var p = Policy(account: 10, peer: 20)
        _ = try p.consume([r(100), r(90)])
        XCTAssertThrowsError(try p.consume([r(90), r(80)]))
        XCTAssertThrowsError(try p.consume([r(100), r(90)]))
        XCTAssertEqual(p.offset, 90)
        XCTAssertFalse(p.complete)
    }
    func testWrongPeerWrongCloudNamespaceAndNonChannelPageAreErrors() {
        for record in [r(5, peer: 21), r(5, cloud: false), r(5, channel: false)] {
            var p = Policy(account: 10, peer: 20)
            XCTAssertThrowsError(try p.consume([record]))
            XCTAssertFalse(p.complete)
        }
    }
    func testPageCapEvenAfterShortPageDoesNotAuthorizeConfirmation() throws {
        var p = Policy(account: 10, peer: 20, pageLimit: 2)
        _ = try p.consume([r(5)]); _ = try p.consume([r(4)])
        XCTAssertThrowsError(try p.consume([]))
        XCTAssertFalse(p.complete)
        var zero = Policy(account: 10, peer: 20, pageLimit: 0)
        XCTAssertThrowsError(try zero.consume([]))
    }
    func testOversizedPagesFail() {
        var p = Policy(account: 10, peer: 20)
        XCTAssertThrowsError(try p.consume((1...101).reversed().map { r(Int32($0)) }))
        XCTAssertFalse(p.complete)
    }
    func testRevalidationMissingChangedAnonymousIncomingOrServiceAreSkipped() throws {
        let p = Policy(account: 10, peer: 20)
        let records = [r(10), r(9, author: 99), r(8, author: nil), r(7, out: false), r(6, regular: false), r(5, user: false)]
        XCTAssertEqual(try p.revalidated(records, requested: [10,9,8,7,6,5,4]), [10])
        XCTAssertEqual(try p.revalidated([], requested: [1]), [])
    }
    func testRevalidationInjectedIDsDuplicateAndWrongPeerFailClosed() {
        let p = Policy(account: 10, peer: 20)
        XCTAssertThrowsError(try p.revalidated([r(99)], requested: [1]))
        XCTAssertThrowsError(try p.revalidated([r(1), r(1)], requested: [1]))
        XCTAssertThrowsError(try p.revalidated([r(1, peer: 21)], requested: [1]))
        XCTAssertThrowsError(try p.revalidated([r(1, channel: false)], requested: [1]))
        XCTAssertThrowsError(try p.revalidated([r(1, cloud: false)], requested: [1]))
        XCTAssertThrowsError(try p.revalidated([], requested: [1,1]))
        XCTAssertThrowsError(try p.revalidated([], requested: [0]))
        XCTAssertThrowsError(try p.revalidated([], requested: []))
    }
    func testAckCountRequiresRealAckAndNeverCountsAsNewlyDeleted() throws {
        var progress = GroupOwnDeletionProgress()
        XCTAssertThrowsError(try progress.acknowledge())
        try progress.begin([7,6])
        XCTAssertEqual(progress.acknowledged, 0)
        XCTAssertEqual(progress.possiblyInFlight, 2)
        XCTAssertThrowsError(try progress.begin([5]))
        try progress.acknowledge()
        XCTAssertEqual(progress.acknowledged, 2)
        XCTAssertEqual(progress.possiblyInFlight, 0)
        try progress.begin([5]); try progress.acknowledge()
        XCTAssertEqual(progress.acknowledged, 3) // submitted IDs covered by ACK only
        XCTAssertThrowsError(try progress.acknowledge())
    }
    func testRPCErrorKeepsUnknownBatchAndStopsFutureBatches() throws {
        var progress = GroupOwnDeletionProgress()
        try progress.begin([9,8])
        progress.stop() // production fail() path, no ACK
        XCTAssertEqual(progress.acknowledged, 0)
        XCTAssertEqual(progress.possiblyInFlight, 2)
        XCTAssertThrowsError(try progress.begin([7]))
        XCTAssertThrowsError(try progress.acknowledge())
    }
    func testCancelBeforeDispatchAndInFlightCancellationCannotUndo() throws {
        var before = GroupOwnDeletionProgress(); before.stop()
        XCTAssertThrowsError(try before.begin([1]))
        XCTAssertEqual(before.possiblyInFlight, 0)
        var during = GroupOwnDeletionProgress()
        try during.begin([4]); try during.acknowledge()
        try during.begin([3,2]); during.stop()
        XCTAssertEqual(during.acknowledged, 1)
        XCTAssertEqual(during.possiblyInFlight, 2)
        XCTAssertThrowsError(try during.begin([1]))
    }
    func testMalformedDeleteBatchIsNeverDispatched() {
        let batches: [[Int32]] = [[], [0], [-1], [2,2], Array(1...101)]
        for ids in batches {
            var progress = GroupOwnDeletionProgress()
            XCTAssertThrowsError(try progress.begin(ids))
            XCTAssertEqual(progress.possiblyInFlight, 0)
        }
    }
    func testFloodSecondsAreActualNotSyntheticAndNoBusyRetryModel() {
        XCTAssertEqual(Policy.floodSeconds("FLOOD_WAIT_319"), 319)
        XCTAssertEqual(Policy.floodSeconds("FLOOD_PREMIUM_WAIT_75"), 75)
        XCTAssertNil(Policy.floodSeconds("FLOOD_WAIT_0"))
        XCTAssertNil(Policy.floodSeconds("FLOOD_WAIT_-1"))
        XCTAssertNil(Policy.floodSeconds("FLOOD_WAIT_bad"))
        XCTAssertNil(Policy.floodSeconds("MESSAGE_DELETE_FORBIDDEN"))
    }
    func testGlobalMessageIDSpaceRequiresExactPeerAndOwnAuthor() throws {
        var p = Policy(account: 10, peer: 20, channelPeer: false)
        let own = Policy.Record(id: 100, peer: 20, author: 10, channelPeer: false)
        let other = Policy.Record(id: 99, peer: 20, author: 90, channelPeer: false)
        XCTAssertEqual(try p.consume([own, other]), [100])
        XCTAssertFalse(p.accepts(Policy.Record(id: 98, peer: 20, author: nil, channelPeer: false)))
        XCTAssertFalse(p.accepts(Policy.Record(id: 98, peer: 20, author: 10, channelPeer: false, outgoing: false)))
        XCTAssertThrowsError(try p.consume([Policy.Record(id: 98, peer: 30, author: 10, channelPeer: false)]))
        XCTAssertThrowsError(try p.revalidated([Policy.Record(id: 100, peer: 30, author: 10, channelPeer: false)], requested: [100]))
    }
    func testChannelAndGlobalIDSpacesCannotBeMixed() throws {
        let channel = Policy(account: 10, peer: 20)
        let global = Policy(account: 10, peer: 20, channelPeer: false)
        XCTAssertFalse(channel.accepts(Policy.Record(id: 10, peer: 20, author: 10, channelPeer: false)))
        XCTAssertFalse(global.accepts(Policy.Record(id: 10, peer: 20, author: 10, channelPeer: true)))
        XCTAssertThrowsError(try global.revalidated([Policy.Record(id: 10, peer: 20, author: 10)], requested: [10]))
    }
    func testHundredThousandMixedHistoryRecordsBoundedPagesAndStableIDs() throws {
        var p = Policy(account: 10, peer: 20)
        var selected = 0
        for page in 0..<1000 {
            let high = 100000 - page * 100
            let records = (0..<100).map { offset -> Policy.Record in
                let id = Int32(high - offset)
                return r(id, author: id % 3 == 0 ? 10 : 99)
            }
            selected += try p.consume(records).count
            XCTAssertFalse(p.complete)
        }
        _ = try p.consume([])
        XCTAssertEqual(p.examined, 100000)
        XCTAssertEqual(p.pages, 1001)
        XCTAssertEqual(selected, 33333)
        XCTAssertTrue(p.complete)
    }
    func testFiniteExclusionCountsExplainLowCandidateCountAndStayOnCancel() throws {
        var p = Policy(account: 10, peer: 20)
        XCTAssertEqual(try p.consume([r(9), r(8, author: 99), r(7, author: nil), r(6, out: false), r(5, regular: false)]), [9])
        XCTAssertEqual(p.examined, 5); XCTAssertEqual(p.excludedAuthor, 2)
        XCTAssertEqual(p.excludedIncoming, 1); XCTAssertEqual(p.excludedSpecial, 1)
        XCTAssertFalse(p.complete)
        // Session cancellation stops requests, never resets the policy statistics.
        XCTAssertEqual(p.examined - p.excludedAuthor - p.excludedIncoming - p.excludedSpecial, 1)
    }
    func testServerFilteredSearchStillRejectsInjectedAuthorsAndPeerAndRequiresEmptyPage() throws {
        for channel in [true, false] {
            var p = Policy(account: 10, peer: 20, channelPeer: channel)
            let own = Policy.Record(id: 900, peer: 20, author: 10, channelPeer: channel)
            let injected = Policy.Record(id: 800, peer: 20, author: 99, channelPeer: channel)
            XCTAssertEqual(try p.consume([own, injected]), [900])
            XCTAssertEqual(p.offset, 800); XCTAssertFalse(p.complete)
            XCTAssertThrowsError(try p.consume([Policy.Record(id: 700, peer: 21, author: 10, channelPeer: channel)]))
            XCTAssertFalse(p.complete)
            _ = try p.consume([]); XCTAssertTrue(p.complete)
        }
    }

}

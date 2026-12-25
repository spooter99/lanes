import Foundation
import Testing
@testable import LanesCore

@Suite struct PaneLayoutTests {
    let size = CGSize(width: 1136, height: 860)

    @Test func panesFillTheirRowsWithAGapAroundAndBetween() {
        let layout = PaneLayout(count: 4, size: size)
        #expect(layout.rows == [2, 2])
        #expect(layout.frames[0].origin == CGPoint(x: 8, y: 8))
        #expect(layout.frames[1].minX - layout.frames[0].maxX == 8)
        #expect(layout.frames[2].minY - layout.frames[0].maxY == 8)
        #expect(layout.frames[3].maxX == size.width - 8)
        #expect(layout.frames[3].maxY == size.height - 8)
    }

    @Test func aRowTakesOnlyAsManyAsFit() {
        #expect(PaneLayout.rows(count: 1, width: 200) == [1])
        #expect(PaneLayout.rows(count: 2, width: 640) == [2])
        #expect(PaneLayout.rows(count: 2, width: 500) == [1, 1])
        #expect(PaneLayout.rows(count: 3, width: 1136) == [3])
        #expect(PaneLayout.rows(count: 3, width: 800) == [2, 1])
        #expect(PaneLayout.rows(count: 8, width: 1700) == [4, 4])
        #expect(PaneLayout.rows(count: 7, width: 1000) == [3, 3, 1])
        #expect(PaneLayout.rows(count: 0, width: 1000) == [])
    }

    @Test func draggingAnEdgeChangesOnlyThePairBesideIt() throws {
        let layout = PaneLayout(count: 3, size: size)
        let edge = try #require(layout.dividers.first { $0.isVertical && $0.index == 0 })
        let shares = layout.moving(edge, by: 60, from: [:])
        let after = PaneLayout(count: 3, size: size, shares: shares)
        #expect(abs(after.frames[0].width - layout.frames[0].width - 60) <= 1)
        #expect(abs(after.frames[1].width - layout.frames[1].width + 60) <= 1)
        #expect(abs(after.frames[2].width - layout.frames[2].width) <= 1)
        #expect(after.frames[2].maxX == size.width - 8)
    }

    @Test func anEdgeStopsBeforeAPaneGetsTooSmall() throws {
        let layout = PaneLayout(count: 2, size: size)
        let edge = try #require(layout.dividers.first)
        let after = PaneLayout(count: 2, size: size, shares: layout.moving(edge, by: -5000, from: [:]))
        #expect(after.frames[0].width >= PaneLayout.minWidth * 0.8 - 1)
        #expect(after.frames[1].width > after.frames[0].width)
    }

    @Test func rowsRememberTheirHeightsApartFromTheirColumns() throws {
        let layout = PaneLayout(count: 4, size: size)
        let between = try #require(layout.dividers.first { !$0.isVertical })
        let after = PaneLayout(count: 4, size: size, shares: layout.moving(between, by: 100, from: [:]))
        #expect(after.frames[0].height > layout.frames[0].height)
        #expect(after.frames[0].width == layout.frames[0].width)
        // Another arrangement isn't touched by it.
        #expect(PaneLayout(count: 2, size: size, shares: layout.moving(between, by: 100, from: [:])).frames == PaneLayout(count: 2, size: size).frames)
    }

    @Test func sharesThatMakeNoSenseCountAsEven() {
        let bad: PaneLayout.Shares = ["2 columns of 2": [0, .nan], "rows of 2 in 1": [1, 2, 3]]
        #expect(PaneLayout(count: 2, size: size, shares: bad).frames == PaneLayout(count: 2, size: size).frames)
    }
}

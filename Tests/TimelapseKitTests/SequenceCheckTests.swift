import Foundation
import Testing
@testable import TimelapseKit

@Suite struct SequenceCheckTests {
    @Test func aSteadyFadeIsNotAJump() {
        let fade = (0..<200).map { 0.5 * pow(2, -Double($0) * 0.08) as Double? }
        #expect(SequenceCheck.jumps(fade.map { $0.map(log2) }, over: 0.06).isEmpty)
    }
    @Test func findsAStepAndAFlash() {
        var v = [Double?](repeating: 0, count: 100)
        for i in 40..<100 { v[i] = 0.3 }
        v[70] = 0.8
        let found = SequenceCheck.jumps(v, over: 0.06)
        #expect(found.map(\.index) == [40, 70, 71])
        #expect(abs(found[0].size - 0.3) < 1e-9 && abs(found[1].size - 0.5) < 1e-9 && found[2].size < 0)
    }
    @Test func unmeasuredFramesAreSkipped() {
        #expect(SequenceCheck.jumps([0, nil, 0, 0, nil, 0.5], over: 0.06).map(\.index) == [5])
        #expect(SequenceCheck.jumps([], over: 0.06).isEmpty && SequenceCheck.jumps([1], over: 0.06).isEmpty)
    }
}

import Testing
@testable import ReLang

@Suite("DoubleTapDetector")
struct DoubleTapDetectorTests {
    @Test func singleTapDoesNotTrigger() {
        var detector = DoubleTapDetector(threshold: 0.35, cooldown: 0.35)
        #expect(detector.recordTap(at: 1.0) == false)
    }

    @Test func twoTapsWithinThresholdTrigger() {
        var detector = DoubleTapDetector(threshold: 0.35, cooldown: 0.35)
        #expect(detector.recordTap(at: 1.0) == false)
        #expect(detector.recordTap(at: 1.25) == true)
    }

    @Test func twoTapsAtExactThresholdTrigger() {
        var detector = DoubleTapDetector(threshold: 0.25, cooldown: 0.25)
        #expect(detector.recordTap(at: 1.0) == false)
        #expect(detector.recordTap(at: 1.25) == true)
    }

    @Test func twoTapsOutsideThresholdDoNotTrigger() {
        var detector = DoubleTapDetector(threshold: 0.35, cooldown: 0.35)
        #expect(detector.recordTap(at: 1.0) == false)
        #expect(detector.recordTap(at: 1.50) == false)
        // Third tap within threshold of second tap triggers
        #expect(detector.recordTap(at: 1.70) == true)
    }

    @Test func thirdTapDuringCooldownIsIgnored() {
        var detector = DoubleTapDetector(threshold: 0.35, cooldown: 0.35)
        #expect(detector.recordTap(at: 1.0) == false)
        #expect(detector.recordTap(at: 1.2) == true)
        // Within cooldown (1.2 + 0.35 = 1.55)
        #expect(detector.recordTap(at: 1.35) == false)
        #expect(detector.recordTap(at: 1.50) == false)
        // After cooldown, needs two fresh taps
        #expect(detector.recordTap(at: 1.60) == false)
        #expect(detector.recordTap(at: 1.80) == true)
    }

    @Test func resetClearsPendingTapAndCooldown() {
        var detector = DoubleTapDetector(threshold: 0.35, cooldown: 0.35)
        #expect(detector.recordTap(at: 1.0) == false)
        detector.reset()
        #expect(detector.recordTap(at: 1.1) == false)
        #expect(detector.recordTap(at: 1.2) == true)
        detector.reset()
        #expect(detector.recordTap(at: 1.25) == false)
        #expect(detector.recordTap(at: 1.30) == true)
    }

    @Test func defaultTimingIs250msThresholdAndZeroCooldown() {
        var detector = DoubleTapDetector()
        #expect(detector.threshold == 0.25)
        #expect(detector.cooldown == 0.0)

        // 300ms apart is outside 250ms threshold
        #expect(detector.recordTap(at: 1.0) == false)
        #expect(detector.recordTap(at: 1.30) == false)

        // 200ms apart triggers
        #expect(detector.recordTap(at: 1.50) == true)

        // Immediate consecutive double-tap with zero cooldown
        #expect(detector.recordTap(at: 1.51) == false)
        #expect(detector.recordTap(at: 1.70) == true)
    }
}

@Suite("CapsLockTapFilter")
struct CapsLockTapFilterTests {
    @Test func statelessModeTriggersOnReleaseOnly() {
        var filter = CapsLockTapFilter()
        var detector = DoubleTapDetector()

        // Tap 1: press does not register, release registers tap 1
        #expect(filter.registerFlagsChanged(rawFlags: CapsLockTapFilter.statelessMask, at: 1.00) == false)
        #expect(filter.isPhysicallyDown == true)
        #expect(filter.registerFlagsChanged(rawFlags: 0, at: 1.05) == true)
        #expect(filter.isPhysicallyDown == false)
        #expect(detector.recordTap(at: 1.05) == false)

        // Tap 2: press does not trigger, release within 250ms of tap 1 release triggers double-tap
        #expect(filter.registerFlagsChanged(rawFlags: CapsLockTapFilter.statelessMask, at: 1.15) == false)
        #expect(filter.isPhysicallyDown == true)
        #expect(filter.registerFlagsChanged(rawFlags: 0, at: 1.20) == true)
        #expect(filter.isPhysicallyDown == false)
        #expect(detector.recordTap(at: 1.20) == true)
    }

    @Test func systemDefinedModeTriggersOnReleaseOnly() {
        var filter = CapsLockTapFilter()

        #expect(filter.registerSystemDefined(isKeyDown: true, at: 2.00) == false)
        #expect(filter.isPhysicallyDown == true)
        #expect(filter.registerSystemDefined(isKeyDown: false, at: 2.05) == true)
        #expect(filter.isPhysicallyDown == false)
    }

    @Test func deduplicatesSimultaneousReleaseSignals() {
        var filter = CapsLockTapFilter()

        #expect(filter.registerSystemDefined(isKeyDown: true, at: 3.00) == false)
        #expect(filter.registerFlagsChanged(rawFlags: CapsLockTapFilter.statelessMask, at: 3.005) == false)

        // Both report release within 30ms: only the first counts
        #expect(filter.registerSystemDefined(isKeyDown: false, at: 3.05) == true)
        #expect(filter.registerFlagsChanged(rawFlags: 0, at: 3.06) == false)
    }

    @Test func ignoresUnpairedReleaseWithoutPress() {
        var filter = CapsLockTapFilter()

        #expect(filter.registerFlagsChanged(rawFlags: 0, at: 4.00) == false)
        #expect(filter.registerSystemDefined(isKeyDown: false, at: 4.01) == false)
    }
}

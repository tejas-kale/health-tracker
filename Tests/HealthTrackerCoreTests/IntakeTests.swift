import Foundation
import HealthTrackerCore
import Testing

@Test func intakeSlipsOnlyApplyToActiveHabits() {
    let snack = Intake(kind: .snack, wholeFood: false)
    #expect(snack.slipHabits(activePhase: 1) == [])
    #expect(snack.slipHabits(activePhase: 2) == [.overnightFast])
    #expect(snack.slipHabits(activePhase: 3) == [.overnightFast, .wholeFoods])

    let beverage = Intake(kind: .beverage, liquidSugar: true)
    #expect(beverage.slipHabits(activePhase: 1) == [.liquidSugar])

    let plainTea = Intake(kind: .beverage, breaksFast: false)
    #expect(plainTea.slipHabits(activePhase: 5).isEmpty)
    #expect(Intake(kind: .meal, wholeFood: true).slipHabits(activePhase: 3).isEmpty)
}

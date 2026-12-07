import Engine
import Testing
import TouchInput

@Suite struct PalmFilterTests {
    @Test func fingertipsPass() {
        var f = PalmFilter()
        let tips = [Touch(id: 1, x: 0.2, y: 0.5, majorAxis: 9.5, minorAxis: 6.6),
                    Touch(id: 2, x: 0.4, y: 0.5, majorAxis: 6.0, minorAxis: 5.3)]
        #expect(f.filter(tips) == tips)
    }

    @Test func palmAndHandEdgeAreRemoved() {
        var f = PalmFilter()
        let frame = [Touch(id: 1, x: 0.2, y: 0.6),                                   // fingertip
                     Touch(id: 2, x: 0.5, y: 0.1, majorAxis: 12.6, minorAxis: 9.7),  // palm heel
                     Touch(id: 3, x: 0.9, y: 0.6, majorAxis: 12.3, minorAxis: 7.0)]  // hand edge
        #expect(f.filter(frame).map(\.id) == [1])
    }

    @Test func palmStaysPalmEvenIfItShrinks() {
        var f = PalmFilter()
        _ = f.filter([Touch(id: 5, x: 0.5, y: 0.1, majorAxis: 14, minorAxis: 10)])
        #expect(f.filter([Touch(id: 5, x: 0.5, y: 0.1, majorAxis: 8, minorAxis: 6)]).isEmpty)
    }

    @Test func idIsForgottenAfterLift() {
        var f = PalmFilter()
        _ = f.filter([Touch(id: 5, x: 0.5, y: 0.1, majorAxis: 14, minorAxis: 10)])
        _ = f.filter([])
        let tip = Touch(id: 5, x: 0.5, y: 0.5)        // device reuses the id for a fingertip
        #expect(f.filter([tip]) == [tip])
    }

    @Test func noteIsReleasedWhenContactTurnsIntoPalm() {
        var f = PalmFilter()
        var engine = Engine(layout: grid)
        let landing = Touch(id: 4, x: 0.05, y: 0.1, majorAxis: 8, minorAxis: 6)
        #expect(engine.process(f.filter([landing])) == [.noteOn(channel: 0, note: 48, velocity: 100)])
        let spread = Touch(id: 4, x: 0.05, y: 0.1, majorAxis: 13, minorAxis: 9)
        #expect(engine.process(f.filter([spread])) == [.noteOff(channel: 0, note: 48)])
    }
}

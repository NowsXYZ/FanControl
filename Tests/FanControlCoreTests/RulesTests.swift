import XCTest
@testable import FanControlCore

final class RulesTests: XCTestCase {
    func decode(_ json: String) throws -> Config {
        try JSONDecoder().decode(Config.self, from: Data(json.utf8))
    }

    func testHysteresis() throws {
        let c = try decode(#"{"rules":[{"name":"hot","when":{"sensor":"cpu","above":80,"until":65},"fan":{"rpm":3000}}]}"#)
        let e = RuleEngine(rules: c.rules)
        XCTAssertTrue(e.step(["cpu": 79]).isEmpty, "below trigger stays off")
        XCTAssertEqual(e.step(["cpu": 81]).map(\.name), ["hot"], "crossing above turns on")
        XCTAssertEqual(e.step(["cpu": 70]).map(\.name), ["hot"], "between until and above stays on")
        XCTAssertTrue(e.step(["cpu": 65]).isEmpty, "at until turns off")
        XCTAssertTrue(e.step(["cpu": 75]).isEmpty, "between thresholds while off stays off")
    }

    func testAnyAll() throws {
        let c = try decode(#"""
        {"rules":[{"name":"r","fan":{"percent":50},"when":{"any":[
          {"sensor":"cpu","above":90},
          {"all":[{"sensor":"gpu","above":70,"until":60},{"sensor":"ssd","above":50,"until":45}]}
        ]}}]}
        """#)
        let w = c.rules[0].when
        XCTAssertTrue(w.evaluate(["cpu": 91, "gpu": 0, "ssd": 0], holding: false))
        XCTAssertFalse(w.evaluate(["cpu": 50, "gpu": 75, "ssd": 40], holding: false), "AND needs both")
        XCTAssertTrue(w.evaluate(["cpu": 50, "gpu": 75, "ssd": 55], holding: false))
        XCTAssertTrue(w.evaluate(["cpu": 50, "gpu": 65, "ssd": 47], holding: true), "holding uses until")
        XCTAssertFalse(w.evaluate(["cpu": 50, "gpu": 65, "ssd": 47], holding: false))
        XCTAssertFalse(w.evaluate(["gpu": 99], holding: false), "missing sensor is false")
        XCTAssertEqual(w.sensors, ["cpu", "gpu", "ssd"])
    }

    func testHighestTargetWins() {
        let a = Rule(name: "a", when: .leaf(sensor: "cpu", above: 0, until: 0), fan: .rpm(2000))
        let b = Rule(name: "b", when: .leaf(sensor: "cpu", above: 0, until: 0), fan: .percent(50), fans: [1])
        let t = RuleEngine.targets(for: [a, b], fanCount: 2) { t, _ in
            switch t { case let .rpm(r): return r; case let .percent(p): return 1000 + 40 * p }
        }
        XCTAssertEqual(t, [0: 2000, 1: 3000])
    }

    func testValidation() {
        XCTAssertThrowsError(try decode(#"{"rules":[{"name":"x","when":{"sensor":"cpu","above":60,"until":70},"fan":{"rpm":1}}]}"#))
        XCTAssertThrowsError(try decode(#"{"rules":[{"name":"x","when":{"any":[]},"fan":{"rpm":1}}]}"#))
        XCTAssertThrowsError(try decode(#"{"rules":[{"name":"x","when":{"sensor":"cpu","above":60},"fan":{"percent":120}}]}"#))
        XCTAssertThrowsError(try decode(#"{"rules":[{"name":"x","when":{"sensor":"cpu","above":60},"fan":{"rpm":1}},{"name":"x","when":{"sensor":"cpu","above":60},"fan":{"rpm":1}}]}"#))
        XCTAssertNoThrow(try decode(#"{"idle":{"rpm":1200}}"#))
    }

    func testFixedModeRoundTrip() throws {
        var c = Config()
        c.fixed = .percent(60)
        let back = try Config.decode(try c.encoded())
        XCTAssertEqual(back.fixed, .percent(60))
        c.fixed = nil
        XCTAssertNil(try Config.decode(try c.encoded()).fixed)
    }

    func testExampleConfigParses() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../config/config.example.json")
        let c = try Config.load(url.path)
        XCTAssertEqual(c.rules.count, 4)
        XCTAssertNil(c.idle)
    }

    func testDisabledRuleAndReload() throws {
        let r1 = Rule(name: "a", when: .leaf(sensor: "cpu", above: 50, until: 40), fan: .rpm(2000))
        let e = RuleEngine(rules: [r1])
        e.step(["cpu": 60])
        XCTAssertEqual(e.active, ["a"])
        var off = r1; off.enabled = false
        e.update(rules: [off])
        XCTAssertTrue(e.active.isEmpty)
    }
}

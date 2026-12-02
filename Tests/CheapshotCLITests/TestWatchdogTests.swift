// Swift. Tests for TestWatchdog, the bound PipelineParityTests puts on each run (CHE-135).
import XCTest

final class TestWatchdogTests: XCTestCase {
    /// A run that outlives its deadline fires the action once, with the label that names the run.
    func testFiresWhenTheRunOutlivesItsDeadline() {
        let fired = expectation(description: "fired")
        var labels: [String] = []
        let lock = NSLock()
        let dog = TestWatchdog(seconds: 0.05, label: "slow run") { label in
            lock.lock(); labels.append(label); lock.unlock()
            fired.fulfill()
        }
        wait(for: [fired], timeout: 5)
        dog.cancel()
        lock.lock(); defer { lock.unlock() }
        XCTAssertEqual(labels, ["slow run"])
    }

    /// A run that ends first cancels the watchdog, and the action never fires.
    func testDoesNotFireOnceCancelled() {
        let fired = expectation(description: "fired")
        fired.isInverted = true
        let dog = TestWatchdog(seconds: 0.25, label: "fast run") { _ in fired.fulfill() }
        dog.cancel()
        wait(for: [fired], timeout: 0.6)
    }

    /// The parity bound sits above the product's own read bound (so a slow but bounded read is not
    /// called a hang) and well inside the CI job's 60 minutes (so the job still names the test).
    func testParityBoundSitsBetweenTheReadBudgetAndTheCIJobLimit() {
        XCTAssertGreaterThan(TestWatchdog.parityRunSeconds, 300)
        XCTAssertLessThanOrEqual(TestWatchdog.parityRunSeconds, 20 * 60)
    }
}

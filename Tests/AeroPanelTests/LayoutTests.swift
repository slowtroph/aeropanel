import XCTest
@testable import AeroPanel

final class LayoutTests: XCTestCase {
    private func win(_ id: Int, _ app: String, _ ws: String = "6", _ layout: String = "h_tiles") -> WindowInfo {
        WindowInfo(id: id, workspace: ws, bundleId: app, appName: app, layout: layout)
    }
    private func key(_ c: Int, _ s: Int = 0, _ ws: String = "6") -> SlotKey { SlotKey(workspace: ws, column: c, slot: s) }
    private func slot(_ app: String?) -> LayoutSlot { LayoutSlot(app: app, name: app) }

    /// rex | github stacked | empty
    private var layout: WorkspaceLayout {
        WorkspaceLayout(workspace: "6", columns: [
            LayoutColumn(slots: [slot("rex")]),
            LayoutColumn(stacked: true, slots: [slot("github")]),
            LayoutColumn(slots: [slot(nil)]),
        ])
    }

    private func arrange(_ plan: LayoutPlan, _ windows: [WindowInfo]) -> [[Int]] {
        plan.arrangement(tiled: Set(windows.filter(\.tiled).map(\.id))) { 900 + $0.column }.map(\.windows)
    }

    func testMissingAppsGetPlaceholders() {
        let plan = LayoutPlan(layout, windows: [])
        XCTAssertEqual(plan.signature.placeholders, [key(0), key(1), key(2)])
        XCTAssertEqual(arrange(plan, []), [[900], [901], [902]])
        XCTAssertEqual(arrange(LayoutPlan(layout, windows: [], placeholders: false), []), [])
    }

    func testStackTakesAllWindowsAndEmptyPlaceTakesTheRest() {
        let w = [win(3, "github"), win(1, "github"), win(2, "rex"), win(4, "slack"), win(5, "mail"), win(6, "x", "1")]
        let plan = LayoutPlan(layout, windows: w)
        XCTAssertEqual(arrange(plan, w), [[2], [1, 3], [4], [5]])
        XCTAssertEqual(plan.extras, [5])
        XCTAssertTrue(plan.signature.placeholders.isEmpty)
    }

    func testWindowsKeepTheirPlace() {
        let l = WorkspaceLayout(workspace: "6", columns: [LayoutColumn(slots: [slot("a")]), LayoutColumn(slots: [slot("a")])])
        let plan = LayoutPlan(l, windows: [win(1, "a"), win(2, "a")], preferred: [key(0): 2])
        XCTAssertEqual(plan.assigned, [key(0): 2, key(1): 1])
        // The one on the left closed: the other stays on the right.
        let after = LayoutPlan(l, windows: [win(1, "a")], preferred: plan.assigned)
        XCTAssertEqual(after.assigned, [key(1): 1])
        XCTAssertEqual(after.signature.placeholders, [key(0)])
    }

    func testMinimizedWindowOwnsItsPlaceButIsNotArranged() {
        let w = [win(1, "rex", "6", "macos_native_minimized"), win(2, "github")]
        let plan = LayoutPlan(layout, windows: w)
        XCTAssertEqual(plan.signature.placeholders, [key(2)])
        XCTAssertEqual(arrange(plan, w), [[2], [902]])
    }

    func testFloatingWindowsDoNotCount() {
        let plan = LayoutPlan(layout, windows: [win(1, "rex", "6", "floating")])
        XCTAssertTrue(plan.signature.placeholders.contains(key(0)))
        XCTAssertTrue(plan.signature.windows.isEmpty)
    }

    func testClosedPlaceholderStaysClosed() {
        XCTAssertEqual(LayoutPlan(layout, windows: [], dismissed: [key(2)]).signature.placeholders, [key(0), key(1)])
    }

    func testPlaceholderGoesBelowTheWindowsOfAStack() {
        let l = WorkspaceLayout(workspace: "6", columns: [LayoutColumn(stacked: true, slots: [slot("a"), slot("b")])])
        let w = [win(1, "a")]
        XCTAssertEqual(arrange(LayoutPlan(l, windows: w), w), [[900, 1]])
    }

    func testPullsOnlyNewWindowsToTheirPlace() {
        let w = [win(1, "rex", "1"), win(2, "github", "2"), win(3, "github", "2"), win(4, "slack", "3"), win(5, "rex", "3")]
        XCTAssertEqual(LayoutPlan.pulls(new: [1, 2, 3, 4, 5], windows: w, layouts: [layout], preferred: [:]),
                       [1: "6", 2: "6", 3: "6"])
        XCTAssertEqual(LayoutPlan.pulls(new: [3], windows: w, layouts: [layout], preferred: [:]), [3: "6"])
        XCTAssertEqual(LayoutPlan.pulls(new: [], windows: w, layouts: [layout], preferred: [:]), [:])
    }

    func testWindowStaysOnAKeptWorkspaceThatHasItsApp() {
        let other = WorkspaceLayout(workspace: "1", columns: [LayoutColumn(slots: [slot("rex")])])
        XCTAssertEqual(LayoutPlan.pulls(new: [1], windows: [win(1, "rex", "1")], layouts: [layout, other], preferred: [:]), [:])
    }

    func testColumnsFromTheScreen() {
        let w = [win(1, "a"), win(2, "b", "6", "v_accordion"), win(3, "b", "6", "v_accordion"), win(4, "c", "6", "v_tiles"), win(5, "d", "6", "v_tiles")]
        let read = ColumnReader.columns(w, frames: [
            4: CGRect(x: 2000, y: 0, width: 990, height: 500), 5: CGRect(x: 2000, y: 510, width: 990, height: 500),
            2: CGRect(x: 1000, y: 0, width: 990, height: 970), 3: CGRect(x: 1000, y: 30, width: 990, height: 970),
            1: CGRect(x: 0, y: 0, width: 990, height: 1000),
        ])
        XCTAssertEqual(read.map { $0.windows.map(\.id) }, [[1], [2, 3], [4, 5]])
        XCTAssertEqual(read.map(\.stacked), [false, true, false])
    }

    func testListLine() {
        XCTAssertEqual(WindowInfo(line: "12|6|com.a|h_tiles|A | B"), WindowInfo(id: 12, workspace: "6", bundleId: "com.a", appName: "A | B", layout: "h_tiles"))
        XCTAssertNil(WindowInfo(line: "x|6"))
    }

    func testEditorResult() {
        let e = EditorModel(name: "6", keep: true, columns: [.init(), .init(stacked: true, slots: [.init(), .init()])], isNew: true,
                            existing: ["1"], windows: [win(1, "a", "1"), win(2, "b", "1"), win(3, "b", "1")])
        XCTAssertTrue(e.drop(["window:1"], on: e.columns[0].slots[0].id))
        XCTAssertTrue(e.drop(["window:2"], on: e.columns[1].slots[0].id))
        XCTAssertTrue(e.drop(["window:3"], on: e.columns[1].slots[1].id))
        XCTAssertFalse(e.drop(["nonsense"], on: e.columns[0].slots[0].id))
        let r = e.result()
        XCTAssertEqual(r.layout.columns.map { $0.slots.map(\.app) }, [["a"], ["b"]])
        XCTAssertEqual(r.chosen, [key(0): 1, key(1): 2])
        XCTAssertNil(e.problem)
        XCTAssertTrue(e.drop(["place:\(e.columns[0].slots[0].id)"], on: e.columns[1].slots[0].id))
        XCTAssertEqual(e.columns[0].slots[0].window, 2)
        e.name = "1"
        XCTAssertNotNil(e.problem)
    }

    func testWorkspaceNames() {
        for bad in ["", "a b", "a,b", "-x", "_x", "next"] { XCTAssertNotNil(WorkspaceLayout.problem(withName: bad), bad) }
        for good in ["6", "web", "ü"] { XCTAssertNil(WorkspaceLayout.problem(withName: good), good) }
    }
}

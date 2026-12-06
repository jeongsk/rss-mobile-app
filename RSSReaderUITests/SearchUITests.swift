import XCTest

/// 검색 흐름: 띄어쓰기·대소문자를 무시한 검색 → 결과에서 글 열기 → 결과 없음 → 사이드바 구독 찾기
final class SearchUITests: XCTestCase {
    let shots = ProcessInfo.processInfo.environment["SHOT_DIR"]

    func save(_ name: String) {
        let png = XCUIScreen.main.screenshot().pngRepresentation
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = shots { try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")) }
    }

    func testSearchIgnoresSpacingAndOpensResult() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-fixtureArticle"]
        app.launch()

        let title = app.staticTexts["UI 테스트용 글"]
        XCTAssertTrue(title.waitForExistence(timeout: 30), "고정 글이 목록에 없음")
        let field = app.searchFields["제목·본문·피드 이름 검색"]
        if !field.exists { app.swipeDown() }  // 검색창이 접혀 있으면 펼친다
        XCTAssertTrue(field.waitForExistence(timeout: 5), "검색창이 없음")
        field.tap()

        // 본문은 "crossed river number 11" — 띄어쓰기와 대소문자가 달라도 찾는다
        field.typeText("RiverNumber 11")
        XCTAssertTrue(app.staticTexts["글 1개"].waitForExistence(timeout: 10), "결과 개수가 없음")
        XCTAssertTrue(title.exists)
        save("search-results")

        // 여러 단어는 순서와 상관없이 모두 들어 있는 글을 찾는다
        field.buttons.firstMatch.tap()  // 지우기
        field.typeText("DAWN 11 river")
        XCTAssertTrue(app.staticTexts["글 1개"].waitForExistence(timeout: 10), "여러 단어 검색 결과가 없음")
        field.buttons.firstMatch.tap()
        field.typeText("dawn 11 없는단어")
        let none = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "없는단어")).firstMatch
        XCTAssertTrue(none.waitForExistence(timeout: 10), "한 단어라도 없으면 결과가 없어야 함")

        // 피드 이름("UI 테스트")을 붙여 써도 찾는다
        field.buttons.firstMatch.tap()  // 지우기
        field.typeText("ui테스트")
        XCTAssertTrue(app.staticTexts["글 1개"].waitForExistence(timeout: 10), "피드 이름으로 찾지 못함")

        // 결과에서 글을 연다
        title.tap()
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 20), "리더가 열리지 않음")
        sleep(2)
        save("search-opened")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // 결과 없음
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.buttons.firstMatch.tap()
        field.typeText("없는검색어zz")
        let empty = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "없는검색어zz")).firstMatch
        XCTAssertTrue(empty.waitForExistence(timeout: 10), "결과 없음 화면이 없음")
        save("search-empty")
    }

    /// 아이폰에서 사이드바로 돌아갔다가 화면을 다시 고르면 새 목록이 나타나자마자 사라졌다고 알려진다(onDisappear).
    /// 그 뒤에도 검색어를 치면 결과가 바뀌어야 한다.
    func testSearchWorksAfterReselectingFromSidebar() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-fixtureArticle"]
        app.launch()

        let title = app.staticTexts["UI 테스트용 글"]
        XCTAssertTrue(title.waitForExistence(timeout: 30), "고정 글이 목록에 없음")
        app.navigationBars.buttons.element(boundBy: 0).tap()  // 사이드바로
        let all = app.buttons["전체"].exists ? app.buttons["전체"] : app.staticTexts["전체"]
        XCTAssertTrue(all.waitForExistence(timeout: 5), "사이드바에 전체가 없음")
        all.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 10))

        let field = app.searchFields["제목·본문·피드 이름 검색"]
        if !field.exists { app.swipeDown() }
        XCTAssertTrue(field.waitForExistence(timeout: 5), "검색창이 없음")
        field.tap()
        field.typeText("테스트용")
        XCTAssertTrue(app.staticTexts["글 1개"].waitForExistence(timeout: 10), "다시 고른 화면에서 검색이 반영되지 않음")
        save("search-after-reselect")
    }

    func testSidebarFiltersSubscriptions() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-fixtureArticle", "-sidebar"]
        app.launch()

        let field = app.searchFields["구독 찾기"]
        if !field.waitForExistence(timeout: 15) { app.swipeDown() }
        XCTAssertTrue(field.waitForExistence(timeout: 5), "구독 찾기 칸이 없음")
        field.tap()
        field.typeText("ui 테스")
        XCTAssertTrue(app.staticTexts["구독 1개"].waitForExistence(timeout: 5) || app.staticTexts["구독 1개".uppercased()].exists,
                      "걸러진 구독 수가 없음")
        XCTAssertTrue(app.staticTexts["UI 테스트"].exists)
        save("sidebar-filter")
    }
}

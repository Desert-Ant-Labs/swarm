import CoreGraphics
import Testing
@testable import Swarm

struct FileSheetTests {
    @Test func aFileNearlyFillsTheWindow() {
        #expect(FileSheetSize.over(CGSize(width: 1800, height: 1100), maxWidth: .infinity) == CGSize(width: 1720, height: 972))
        #expect(FileSheetSize.over(CGSize(width: 1800, height: 1100), maxWidth: 1200) == CGSize(width: 1200, height: 972))
        #expect(FileSheetSize.over(CGSize(width: 500, height: 400), maxWidth: 1200) == FileSheetSize.min)
    }
}

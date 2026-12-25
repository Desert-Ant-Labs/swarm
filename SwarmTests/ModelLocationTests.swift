import Foundation
import Testing
@testable import Swarm

/// Where Desert Ant keeps its models on a machine, and what changing it says.
struct ModelLocationTests {
    private func output(_ source: String, path: String, drives: String = "") -> String {
        """
        {
          "freeDiskBytes" : 21854482432,
          "path" : "\(path)",
          "sizeBytes" : 27489757643,
          "source" : "\(source)"
        }
        @@drives
        @H 6791356
        \(drives)
        """
    }

    @Test func theStandardPlaceIsTheMainDrive() throws {
        let found = try #require(DesertAntStorage.parse(output("default", path: "/Users/me/Library/Caches/desert-ant-models")))
        #expect(found.folder == nil)
        #expect(found.name(of: found.folder) == "Main Drive")
        // da's own number, which counts space the system would clear.
        #expect(found.mainFree == 21_854_482_432)
        #expect(found.used == 27_489_757_643)
        #expect(found.room == "\(ModelLocation.size(21_854_482_432)) free")
        #expect(ModelLocation().room == nil)
    }

    @Test func aDriveIsKnownByItsName() throws {
        let found = try #require(DesertAntStorage.parse(output("saved", path: "/Volumes/PV SSD/desert-ant-models",
                                                               drives: "@V 237921492 /Volumes/PV SSD\n@V 1188413552 /Volumes/Data")))
        #expect(found.folder == "/Volumes/PV SSD")
        #expect(found.name(of: found.folder) == "PV SSD")
        #expect(found.drives.map(\.name) == ["PV SSD", "Data"])
        #expect(found.drives[1].free == 1_188_413_552 * 1024)
        #expect(found.mainFree == Int64(6_791_356 * 1024))
        #expect(found.name(of: "/Users/me/models") == "~/models")
        #expect(try #require(DesertAntStorage.parse(output("environment", path: "/x/desert-ant-models"))).isFixed)
    }

    @Test func aCLIThatCantSayGivesNothing() {
        #expect(DesertAntStorage.parse("@@drives\n@H 12\n") == nil)
    }

    @Test func changingSaysWhyItCouldnt() {
        #expect(DesertAntStorage.problem("{\n  \"path\" : \"/Volumes/Data/desert-ant-models\"\n}") == nil)
        #expect(DesertAntStorage.problem("Error: /etc/hosts is a file, not a folder. Choose a folder path instead.\n")
            == "/etc/hosts is a file, not a folder. Choose a folder path instead.")
        #expect(DesertAntStorage.problem("") == "The Desert Ant CLI didn't answer.")
    }

    @Test func aFolderIsAFullPathOrFromHome() {
        #expect(ModelLocation.typed(" /Volumes/Data/models/ ") == "/Volumes/Data/models")
        #expect(ModelLocation.typed("~/models") == "~/models")
        #expect(ModelLocation.typed("--default") == nil)
        #expect(ModelLocation.typed("models") == nil)
    }
}

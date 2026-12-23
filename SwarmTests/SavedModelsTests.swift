import Foundation
import Testing
@testable import Swarm

/// The model list New Session shows while it asks the machine again.
@MainActor
struct SavedModelsTests {
    private func saved(_ models: [AgentModel]) throws -> [AgentModel]? {
        let host = UUID().uuidString, key = DefaultsKey.newSessionModels(host: host, agent: "desert-ant")
        defer { UserDefaults.standard.removeObject(forKey: key) }
        UserDefaults.standard.set(try JSONEncoder().encode(models), forKey: key)
        return AgentInstalls.savedModels(agent: "desert-ant", host: host)
    }

    @Test func aListShowsAgainOnlyWhenEverythingFit() throws {
        let fits = AgentModel(id: "a", name: "A", detail: "2GB", onMachine: false, blocked: nil)
        let blocked = AgentModel(id: "b", name: "B", detail: nil, onMachine: false, blocked: "Needs 25GB of free space, has 10GB")
        #expect(try saved([fits]) == [fits])
        #expect(try saved([fits, blocked]) == nil)
    }
}

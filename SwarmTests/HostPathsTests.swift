import Testing
@testable import Swarm

/// What lives where on a host, and how a missing kit is noticed.
struct HostPathsTests {
    @Test func aScanNoticesTheKitIsGone() {
        #expect(HostScan.Snapshot(parsing: "@K~|~missing\n", host: "h", readLog: false).kitMissing)
        #expect(HostScan.Snapshot(parsing: "@P~|~~|~%1~|~a~|~1~|~11\n@K~|~missing", host: "h", readLog: false).kitMissing)
        #expect(!HostScan.Snapshot(parsing: "@P~|~~|~%1~|~a~|~1~|~11\n", host: "h", readLog: false).kitMissing)
    }

    @Test func theScanChecksForTheKit() {
        #expect(HostScan.script(sockets: [""]).contains(#"[ -x "$HOME/.cache/swarm/bin/swarm" ]"#))
    }

    @Test func whatCantBeRebuiltMovesOutOfTheCache() {
        for file in HostPaths.moved { #expect(HostPaths.migrate.contains(file)) }
        #expect(HostPaths.migrate.contains(#"ln -s "$s/$f" "$c/$f""#))
    }
}

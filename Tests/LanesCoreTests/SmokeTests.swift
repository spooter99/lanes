import Testing
@testable import LanesCore
@Test func versionIsSet() { #expect(!LanesCore.version.isEmpty) }

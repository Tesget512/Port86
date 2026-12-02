import Testing
@testable import Port86Kit

@Suite struct WineActivatorTests {
    @Test func parsesWinePrefixAndProgramTail() throws {
        let command = try WineActivatorCommand.parse([
            "--wine", "/Applications/Wine/bin/wine",
            "--prefix", "/tmp/Prefixes/Steam",
            "--",
            #"C:\Program Files (x86)\Steam\steam.exe"#,
            "-silent",
        ])
        #expect(command.wine == "/Applications/Wine/bin/wine")
        #expect(command.prefix == "/tmp/Prefixes/Steam")
        #expect(
            command.program
                == [#"C:\Program Files (x86)\Steam\steam.exe"#, "-silent"]
        )
    }

    @Test func rejectsMissingProgram() {
        #expect(throws: WineActivatorError.self) {
            try WineActivatorCommand.parse(["--wine", "/tmp/wine", "--"])
        }
    }
}

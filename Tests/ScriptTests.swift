import Foundation

// MARK: - Script Model Tests

func testScriptNoteDefaultsToEmpty() {
    print("  testScriptNoteDefaultsToEmpty")
    let script = Script(name: "build", command: "make")

    assertEqual(script.note, "", "new scripts start with an empty note")
    assert(!script.hasNote, "blank note should not count as having a note")
}

func testScriptNoteSurvivesCodableRoundTrip() {
    print("  testScriptNoteSurvivesCodableRoundTrip")
    let script = Script(
        name: "deploy",
        command: "./deploy.sh",
        note: "Runs the staging deploy.\nRequires VPN."
    )

    let data = try! JSONEncoder().encode([script])
    let decoded = try! JSONDecoder().decode([Script].self, from: data)

    assertEqual(decoded.count, 1, "round trip must keep the single script")
    assertEqual(decoded[0].note, script.note, "note must survive the round trip")
    assert(decoded[0].hasNote, "decoded script should keep a non-empty note")
}

func testScriptDecodesLegacyJSONWithoutNote() {
    print("  testScriptDecodesLegacyJSONWithoutNote")
    // A payload written by a build before the note field existed: it must
    // still decode, with the note falling back to empty. Synthesized decoding
    // would fail the whole payload here and silently drop every script.
    let legacyJSON = """
    [{
        "id": "DC674C67-83EC-4E28-88F7-3B5B7A3F5A21",
        "name": "legacy",
        "command": "echo hi",
        "workingDirectory": "",
        "isAutoStart": false,
        "killCommand": "",
        "createdAt": 700000000.0,
        "updatedAt": 700000000.0
    }]
    """
    let data = legacyJSON.data(using: .utf8)!

    do {
        let decoded = try JSONDecoder().decode([Script].self, from: data)
        assertEqual(decoded.count, 1, "round trip must keep the single script")
        assertEqual(decoded[0].name, "legacy", "legacy fields must decode unchanged")
        assertEqual(decoded[0].note, "", "missing note key must fall back to empty")
        assert(!decoded[0].hasNote, "legacy scripts must decode with an empty note")
    } catch {
        assert(false, "legacy JSON should decode without note key: \(error)")
    }
}

func testScriptCodableRoundTripKeepsOtherFields() {
    print("  testScriptCodableRoundTripKeepsOtherFields")
    var script = Script(
        name: "server",
        command: "npm run dev",
        workingDirectory: "~/dev/server",
        isAutoStart: true,
        killCommand: "killall node",
        note: "dev server"
    )
    script.id = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!

    let data = try! JSONEncoder().encode([script])
    let decoded = try! JSONDecoder().decode([Script].self, from: data)

    assertEqual(decoded[0].id, script.id, "id must survive the round trip")
    assertEqual(decoded[0].name, "server", "name must survive the round trip")
    assertEqual(decoded[0].workingDirectory, "~/dev/server", "working directory must survive the round trip")
    assert(decoded[0].isAutoStart, "isAutoStart should survive the round trip")
    assertEqual(decoded[0].killCommand, "killall node", "kill command must survive the round trip")
    assertEqual(decoded[0].schedule, script.schedule, "schedule must survive the round trip")
}

func runScriptTests() {
    print("--- Script tests ---")
    testScriptNoteDefaultsToEmpty()
    testScriptNoteSurvivesCodableRoundTrip()
    testScriptDecodesLegacyJSONWithoutNote()
    testScriptCodableRoundTripKeepsOtherFields()
}

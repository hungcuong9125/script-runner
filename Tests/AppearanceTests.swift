import AppKit

// MARK: - Appearance Tests

func testAppearanceResolveDefaultsToSystem() {
    print("  testAppearanceResolveDefaultsToSystem")
    assertEqual(AppAppearance.resolve(rawValue: nil), .system, "missing preference must follow the system")
    assertEqual(AppAppearance.resolve(rawValue: ""), .system, "empty stored value must fall back to system")
    assertEqual(AppAppearance.resolve(rawValue: "midnight"), .system, "unknown stored value must fall back to system")
}

func testAppearanceRoundTripsRawValues() {
    print("  testAppearanceRoundTripsRawValues")
    for mode in AppAppearance.allCases {
        assertEqual(AppAppearance.resolve(rawValue: mode.rawValue), mode, "\(mode.rawValue) must round-trip")
    }
}

func testAppearanceMapping() {
    print("  testAppearanceMapping")
    assertNil(AppAppearance.system.nsAppearance, "system must not override NSApplication.appearance")
    assertEqual(AppAppearance.light.nsAppearance?.name, .aqua, "light maps to aqua")
    assertEqual(AppAppearance.dark.nsAppearance?.name, .darkAqua, "dark maps to darkAqua")
}

func runAppearanceTests() {
    print("--- Appearance tests ---")
    testAppearanceResolveDefaultsToSystem()
    testAppearanceRoundTripsRawValues()
    testAppearanceMapping()
}

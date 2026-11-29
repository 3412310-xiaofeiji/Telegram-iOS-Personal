import Foundation
import XCTest
import TelegramCore
import TelegramUIPreferences

final class HorizonAppearanceTests: XCTestCase {
    func testBuiltinPaletteAndNightModeAreDeterministic() {
        var original = PresentationThemeSettings.defaultSettings
        original.theme = .builtin(.night)
        original.automaticThemeSwitchSetting = AutomaticThemeSwitchSetting(force: true, trigger: .system, theme: .builtin(.night))
        original.chatBubbleSettings.bubbleMode = false
        original.fontSize = .extraLarge
        original.reduceMotion = true
        let preset = horizonAppearancePreset(original)
        XCTAssertEqual(preset.theme, .builtin(.dayClassic))
        XCTAssertEqual(preset.themeSpecificAccentColors[preset.theme.index]?.accentColor, 0x168544)
        XCTAssertEqual(preset.themeSpecificAccentColors[preset.theme.index]?.bubbleColors, [0x95EC69])
        XCTAssertEqual(preset.themeSpecificChatWallpapers[preset.theme.index], .color(0xEDEDED))
        XCTAssertEqual(preset.automaticThemeSwitchSetting.trigger, .explicitNone)
        XCTAssertFalse(preset.automaticThemeSwitchSetting.force)
        XCTAssertTrue(preset.chatBubbleSettings.bubbleMode)
        XCTAssertEqual(preset.fontSize, original.fontSize)
        XCTAssertEqual(preset.reduceMotion, original.reduceMotion)
        XCTAssertEqual(horizonAppearancePreset(preset), preset)
    }

    func testActualNativeBackupAndPresetRoundTrip() throws {
        // Even the builtin theme has RawObjectData in `t`: JSONEncoder is NOT valid.
        // Run through the same native codec the account-manager transaction stores.
        let themes: [PresentationThemeReference] = [.builtin(.dayClassic), .builtin(.night), .builtin(.day)]
        for theme in themes {
            var original = PresentationThemeSettings.defaultSettings
            original.theme = theme
            original.themeSpecificAccentColors[theme.index] = PresentationThemeAccentColor(baseColor: .purple)
            original.themeSpecificChatWallpapers[theme.index] = .color(0x123456)
            let entry = try XCTUnwrap(EnginePreferencesEntry(HorizonAppearanceState(previous: original)))
            let backup = try XCTUnwrap(entry.get(HorizonAppearanceState.self))
            XCTAssertEqual(backup.version, 1)
            XCTAssertEqual(backup.previous, original)
            let preset = horizonAppearancePreset(original)
            let stored = try XCTUnwrap(EnginePreferencesEntry(preset))
            XCTAssertEqual(stored.get(PresentationThemeSettings.self), preset)
        }
    }

    func testOtherThemeSlotsAndAccessibilitySurvive() {
        var original = PresentationThemeSettings.defaultSettings
        let night: PresentationThemeReference = .builtin(.night)
        let accent = PresentationThemeAccentColor(baseColor: .purple)
        original.themeSpecificAccentColors[night.index] = accent
        original.themeSpecificChatWallpapers[night.index] = .color(0x123456)
        original.listsFontSize = .large
        original.largeEmoji = false
        let preset = horizonAppearancePreset(original)
        XCTAssertEqual(preset.themeSpecificAccentColors[night.index], accent)
        XCTAssertEqual(preset.themeSpecificChatWallpapers[night.index], .color(0x123456))
        XCTAssertEqual(preset.listsFontSize, .large)
        XCTAssertFalse(preset.largeEmoji)
    }
}

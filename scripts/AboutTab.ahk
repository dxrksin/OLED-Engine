; ==============================================================================
; AboutTab.ahk - The Help / About tab of the Settings window
; ------------------------------------------------------------------------------
;   BuildAboutTab            lays out the tab: About box, "What's New" changelog, help lines, crash / error log buttons,
;                            update check, bug report / feature request / donate buttons.
;   AddChangelogRichEdit     the read-only rich text box used for the changelog (here and in the big release notes window)
;   OpenReleaseNotesWindow   the large, resizable release notes window (opened by clicking the "What's New" title)
; Nothing created here is read by the rest of OpenSettingsGui, so BuildAboutTab returns nothing.
; Logic behind the buttons: Logging.ahk (error log), Updater.ahk (check for updates).
; Included from OLED_Engine.ahk (after the other module includes).
; Globals used: UI_Dark_Mode, APP_VERSION, IniPath, RING_LOG_MAX, DONATE_URL, BUGREPORT_URL, FEATUREREQ_URL
;   (ReleaseNotesGui is still declared in OLED_Engine.ahk, in the settings variables, so it exists before any include code runs)
; ==============================================================================

; Called from OpenSettingsGui AFTER every other tab is built and the "extra room under the tab strip" padding loop has run
; (About is the one tab that must not get that padding). The caller still does tabs.UseTab() afterwards.
; Remembers the "Check at startup" checkbox so Apply / Save & Close can write it (it used to save on click and never marked the window unsaved).
AutoUpdateChkRef(ctl?) {
    static ref := ""
    if IsSet(ctl)
        ref := ctl
    return ref
}

CommitAutoUpdateCheck() {
    global IniPath
    ctl := AutoUpdateChkRef()
    if !IsObject(ctl)
        return
    try IniWrite(ctl.Value ? 1 : 0, IniPath, "Updates", "AutoCheck")
}

BuildAboutTab(g, tabs, lay, aboutTabIdx, tabH) {
    global UI_Dark_Mode, APP_VERSION, IniPath, RING_LOG_MAX, DONATE_URL, BUGREPORT_URL, FEATUREREQ_URL, aboutLegendIcons

    ; GUI -> logic: Help / About tab. Logging.ahk (error log button)
    tabs.UseTab(aboutTabIdx)

    ; Every height on this tab is measured from the real text (AddText without an h), so a line can
    ; never be cut off, whatever the DPI or font size. Sections stack from aboutY downward.
    aboutY := 54
    boxAbout := AddSectionBox(g, lay.bx, aboutY, lay.bw, 110, "About", UI_Dark_Mode)
    txtAboutTitle := g.AddText("x" lay.ix " y" (aboutY + 24) " w" (lay.iw - 340) " h26 +0x100", "Version " APP_VERSION)
    txtAboutTitle.SetFont("s10.5 bold " (UI_Dark_Mode ? "cFFFFFF" : "c000000"), "Segoe UI")
    btnCheckUpd := g.AddButton("x" (lay.ix + lay.iw - 160) " y" (aboutY + 22) " w160 h28", "Check for Updates")
    StyleControlTheme(btnCheckUpd, UI_Dark_Mode)
    RegisterTip(btnCheckUpd, "Looks for a newer OLED Engine on GitHub. Your settings are kept.")
    btnCheckUpd.OnEvent("Click", (*) => CheckForUpdates(false))
    chkAutoUpd := g.AddCheckbox("x" (lay.ix + lay.iw - 160 - 156) " y" (aboutY + 26) " w150 Checked" (IniRead(IniPath, "Updates", "AutoCheck", "0") = "1"), "Check at startup")
    StyleControlTheme(chkAutoUpd, UI_Dark_Mode)
    RegisterTip(chkAutoUpd, "Quietly checks GitHub for a newer version about 30 seconds after OLED Engine starts, and shows a tray notice if one exists. Takes effect with Apply.")
    chkAutoUpd.OnEvent("Click", MarkSettingsDirty)    ; saved with Apply / Save & Close (see CommitAutoUpdateCheck), not instantly
    AutoUpdateChkRef(chkAutoUpd)
    updX := lay.ix + 292
    updW := Max(80, lay.ix + lay.iw - updX)
    txtUpdStatus := g.AddText("x" updX " y" (aboutY + 54) " w" updW " h20 +Right", "")
    StyleControlTheme(txtUpdStatus, UI_Dark_Mode, true)
    SetUpdateStatusCtrl(txtUpdStatus)

    txtAboutAuthor := g.AddText("x" lay.ix " y" (aboutY + 50) " w" (lay.iw - 340) " h24 +0x100", "Created by dxrksin")
    StyleControlTheme(txtAboutAuthor, UI_Dark_Mode)
    txtAboutAuthor.SetFont("s9.5 bold " (UI_Dark_Mode ? "c6EE7B7" : "c1D4ED8"), "Segoe UI")
    txtAboutAuthor.Move(, , 128)
    btnDonate := g.AddButton("x" (lay.ix + 134) " y" (aboutY + 48) " w150 h26", "☕  Support on Ko-fi")
    StyleControlTheme(btnDonate, UI_Dark_Mode)
    RegisterTip(btnDonate, "OLED Engine is free. If it saves your screens and you want to say thanks, you can buy me a coffee on Ko-fi. Totally optional, and it opens in your browser.")
    btnDonate.OnEvent("Click", (*) => RunAsDesktopUser(DONATE_URL))

    txtAboutDesc := g.AddText("x" lay.ix " y" (aboutY + 78) " w" lay.iw " +0x100", "Multi-monitor OLED burn-in protection for Windows: per-category idle dimming and #000000 blackout, smart browser toolbar dimming, HDR/SDR profile switching, pixel refresh tracking, and game automation.")
    StyleControlTheme(txtAboutDesc, UI_Dark_Mode, true)
    txtAboutDesc.GetPos(, , , &aboutDescH)
    aboutBoxH := 78 + aboutDescH + 14
    boxAbout.Move(, , , aboutBoxH)
    aboutY += aboutBoxH + 8

    logEditH := 220
           logTitleText := "What's New (v" APP_VERSION ")  -  click to expand ↗"
    boxLog := AddSectionBox(g, lay.bx, aboutY, lay.bw, 24 + logEditH + 14, logTitleText, UI_Dark_Mode)
    txtLogTitle := boxLog.title
    changelogEntries := [
        ["Version", "2.5.0"],
        ["New", "Command-Line Control: Run OLED_Engine.exe with a command to control an already-running instance (matching tray items and hotkeys) and exit — useful for Stream Deck buttons, Task Scheduler, and scripts."],
        ["New", "Daily Preset Schedules: Added an `"Only between`" time schedule to Presets that works with apps or standalone as a day/night profile, supports overnight"],
        ["New", "HDR / SDR Tracking: The Weekly Report now tracks HDR and SDR time per monitor (or all combined), included in Copy summary and CSV export (`"HDR min`", `"SDR min`")."],
        ["New", "Native Controller Support: Added native Steam Controller (VID_28DE&PID_1304) and PlayStation controller support (including PlayStation Move) to prevent dimming during gameplay."],
        ["New", "Running Process Picker: Choose directly from running processes when adding competitive games, video players, and browsers."],
        ["New", "Editable Zones & Export/Import: Existing mouse-drawn zones can now be edited, and zones can be exported and imported with their window states."],
        ["New", "Live Status Countdown: Added a live countdown bar for dim and blackout."],
        ["New", "Force Close Apps Option: Added a local-only Game Automation setting for users who need tray apps force-closed immediately (does not transfer when importing/exporting settings)."],
        ["Fixes", "Cursor & Desktop Icons on Exit: Fixed cursor and desktop icons failing to restore after quitting normally or force-closing OLED Engine."],
        ["Fixes", "Duplicate Tray Icon & Rapid-Scroll Warning: Fixed the secondary --cursor-watchdog process registering its own tray icon and scroll-wheel hotkeys (triggering the `"71 hotkeys have been received`" warning on free-spin wheels)."],
        ["Fixes", "● G-Sync Automation & App Recovery: Fixed inverted G-Sync status display, repeated `"switch failed`" errors, G-Sync state verification, and closed apps failing to reopen."],
        ["Fixes", "Game Automation Closing (Behavior Change): Requests a normal close by default instead of force-killing apps waiting at a save prompt after 250 ms. Enable Force close apps if you need the previous behavior. (thanks @tofurahie)"],
        ["Fixes", "Game A to B Switching: Repeated Test Game Mode calls keep launch records for already-closed apps. Switching trigger games reopens apps unique to the previous game, keeps shared apps closed, and processes the new game's list. (thanks @tofurahie)"],
        ["Fixes", "Secondary Monitors Waking During Games: Input while a game has focus now counts for the game's monitor instead of waking or resetting secondary monitors when a hidden, unclipped pointer drifts onto them."],
        ["Fixes", "Taskbar Dimmer on Unfocused Fullscreen Video: Fixed the black bar appearing over fullscreen video on the main OLED monitor when clicking onto a second monitor."],
        ["Fixes", "DPI Scaling & Tab-Hover Flicker: Fixed blurry rendering above 100% scaling and flashing/flickering when hovering between tabs."],
        ["Fixes", "Disabled Toggles: Fixed greyed-out toggles rendering cut off, cut in half, or cloned."],
        ["Fixes", "Scroll-Wheel Boxes: Fixed boxes flickering and reverting to the legacy style."],
        ["Fixes", "Browser Playback Detection: Unified both browser scans with the same visible-window and playback checks. Playing Windows media sessions or browser display requests can keep muted, windowed video awake without a known site title; paused sessions alone do not count (signals remain process-wide). (thanks @tofurahie)"],
        ["Fixes", "Held XInput Controls: Count held XInput controls even when the packet number stays constant, keeping existing analog thresholds. (thanks @tofurahie)"],
        ["Fixes", "DDC/CI Settling, Display-Off Stats & Monitor Settings: Kept the DDC/CI settling interval and recognized physical input during it; counted powered-off displays as off in usage history and paused the refresh clock on Windows display-off notifications; separated display index 1 from index 2 when another display is primary; clamped dynamic monitor settings on load. (thanks @tofurahie)"],
        ["Fixes", "Preset Backup & Save Flushing: Kept the working preset backup after recovering from a corrupt main file; flushed queued settings and preset saves on normal exit and cancelled them during import or restore. (thanks @tofurahie)"],
        ["Performance", "Lower CPU Usage During Screen-Share Checks: Reuses a single process snapshot across fullscreen detection and both screen-capture capability lists (including when the fullscreen list is empty, with a ProcessExist fallback if Windows returns an empty snapshot). On the reporter's v2.4.2 setup (71 non-packaged capture entries), 15-second samples averaged 0.38% total CPU vs. 5.33% before; results depend on process count and capture history. (thanks @tofurahie)"],
        ["Performance", "Near-Instant Restore from Tray: Opening OLED Engine while minimized, in the tray, or already running is now near-instant."],
        ["Performance", "Help & About Tab: Fixed slowdown when opening the expanded `"What's New`" section."],
        ["Improvements", "Presets Tab: Revamped into a cleaner three-card layout (Preset / Turns on when / While it's on) with a shorter two-line summary."],
        ["Improvements", "Stats Tab & Weekly Report: Reorganized for a clearer, simpler view."],
        ["Improvements", "Zones, General, Browser & Automation Tabs: Tidied up layouts and fixed cramped or cut-off text for readability."],
        ["Improvements", "Hotkeys Keybinds Guide: Tidied up layout and readability."],
        ["Improvements", "Custom Colors & Eyedropper: Simplified custom color, eyedropper, and accent color controls."],
        ["Improvements", "UI Styling: Revamped tooltips and number fields, anti-aliased tabs with updated hover animation, and unified scroll-wheel boxes to one consistent look."],
        ["Improvements", "General Tab: Re-Organized the layout for a more clearer, simplified view."],
        ["Version", "2.4.2"],
        ["New", "Taskbar sliders (#30): Added configurable Hover delay (0-5000 ms, default 350 ms) and Fade speed (0-2000 ms, default 450 ms) sliders under Settings → OLED Care → Taskbar (thanks to @danielb1000)"],
        ["New", "Verified updates: The built-in updater now checks a signature before installing a new release to make sure the download hasn't been tampered with."],
        ["Fixes", "Audio & Discord detection (#29): Fixed video detection on secondary audio outputs, resolved dim flicker, and keeps displays awake during Discord video and screen sharing (thanks to @tofurahie)"],
        ["Fixes", "Taskbar 0 ms delay (#30): Fixed an edge case where a 0 ms hover delay failed to undim while hovering, and prevented division-by-zero when fade speed is 0 ms (thanks to @danielb1000)"],
        ["Fixes", "Stability audit: Fixed several Windows API / 32-bit and 64-bit compatibility issues, improved multi-monitor layout handling and HDR detection accuracy, and added safety guards to prevent startup crashes (thanks to @Mateo627)"],
        ["Fixes", "Live Status panel: Live streams now show as `"Live stream`" (no underscore) and clearly say when never-dim is keeping the screen awake."],
        ["Improvements", "Automation cleanup: Refined automation reliability and cleanup behavior (thanks to @Mateo627)"],
        ["Improvements", "Settings & layout (#30): Saves HoverDelayMs and FadeInMs under [TaskbarDim] in settings.ini, supports live preview and reset, and reclaims unused vertical space in OLED Care (thanks to @danielb1000)"],
        ["Improvements", "Huge thanks to @Mateo627 for doing a massive code audit and helping make this release way more robust."],
        ["Version", "2.4.1"],
        ["New", "Always-On Browser Toolbar Dimming: Setting the Browser Dimmer idle timer to 0 now keeps the browser toolbar permanently dimmed regardless of mouse hover or interaction."],
        ["New", "G-Sync Status & Countdown in Automation Tab: Added a live G-Sync status badge and restoration timer so you can clearly see when G-Sync is toggled on or off and when it will revert."],
        ["Fixes", "Unresponsive Mouse Clicks: Fixed an issue where mouse clicks could occasionally fail to register in apps (such as Visual Studio and Unity) or on the taskbar while OLED Engine was running."],
        ["Fixes", "Peek (Hold) Hotkey: Fixed Peek briefly flashing and re-dimming instead of holding all monitors undimmed while the key is pressed."],
        ["Fixes", "Cursor Hiding in Competitive Games: Fixed the cursor staying visible when a competitive game is running even while a monitor is dimmed or blacked out (it now stays visible only while the screen is undimmed)."],
        ["Fixes", "Browser Toolbar False Key Wake: Fixed pressing any keyboard key falsely undimming the browser toolbar."],
        ["Fixes", "Browser Toolbar Hover & Typing Behavior: Fixed the browser toolbar staying bright after clicking or hovering a tab and scrolling or right-clicking on a page, ignored tab-hover preview tooltips, and kept the toolbar awake while typing inside the browser."],
        ["Performance", "Lower Idle & UI Overhead: Removed unused background timers and unnecessary control redraws on mouse movement, making desktop icon toggles snappier and reducing idle CPU usage."],
        ["Improvements", "More Accurate Pixel Refresh Timer: Updated the pixel refresh reminder so only full blackout (100%) counts toward screen-off maintenance time, excluding partial dimming."],
        ["Improvements", "Cleaner Automation Tab Layout: Tidied up the Automation tab for clearer visual hierarchy around G-Sync controls and timers."],
        ["Version", "2.4.0"],
        ["New", "Vertical Toolbars & Sidebars in Browser Dimming: Added support for dimming vertical tabs and sidebars in Browser Dimming."],
        ["New", "Keep Taskbar Dimmed on Hover: Added a toggle in OLED Care to disable hover-to-undim and keep the taskbar dimmed continuously."],
        ["New", "Window State Rules for Custom Zones: Added window state filters (Windowed, Maximized, Fullscreen, or All) for custom zones, matching Never Dim rules so zones only appear in your chosen window modes."],
        ["Fixes", "Free-Spin / Rapid Scroll Hotkey Warning: Fixed an AutoHotkey warning (71 hotkeys received within 250 ms) triggered when scrolling rapidly with hyper-fast / free-spin scroll wheels."],
        ["Fixes", "Browser Recognition & Dimming: Fixed Yandex Browser and other newly added browsers failing to be recognized or dimmed properly."],
        ["Fixes", "Instant Custom Zone Registration: Fixed drawn or selected custom zones requiring an extra click on empty space before registering as an active zone."],
        ["Fixes", "Custom Zone Flickering on Window Interaction: Fixed custom zones briefly flickering or flashing when touching the title bar or interacting with a zoned window."],
        ["Fixes", "Taskbar Flash When Closing Start Menu: Fixed the darkened taskbar overlay briefly flashing solid black when opening or closing the Windows Start menu."],
        ["Fixes", "Taskbar Auto-Hide Support for Darken Style: Fixed the darkened taskbar overlay staying visible when the Windows taskbar is auto-hidden; it now fades in and out smoothly as the taskbar shows and hides."],
        ["Performance", "Reduced Media Detection Memory & Thread Usage: Reused a single Windows media session manager, kept at most one request in flight, and capped the audio cache so RAM (~50 MB) and thread usage stay flat over long sessions."],
        ["Improvements", "Hide Custom Zones While Dragging: Custom zones now smoothly fade out and hide while moving a window for an unobstructed view, then return once released."],

        ["Version", "2.3.1"],
        ["Fixes", "Missing Browsers in Browsers Tab: Fixed Yandex Browser and newly added browsers not appearing in the Browsers tab."],
        ["Fixes", "Browsers Tab Selection & Removal: Fixed an issue preventing browsers from being selected or removed properly in the Browsers tab."],
        ["Fixes", "Custom Zone Scaling Across Window Modes: Fixed custom zones not scaling properly when switching between windowed, maximized, and fullscreen modes."],
        ["Version", "2.3.0"],
        ["New", "Per-Monitor Browser Dimming & Custom Zones: Configure Browser Dimming and Custom Zones independently per display. Dragging a zoned window onto an unassigned monitor automatically hides its zones and restores them when moved back."],
        ["New", "Multi-Zone Selection & Per-Zone Controls: Draw or select multiple zones in a single session instead of configuring one app at a time. Each zone now supports its own exclusive Dim Level, Fade speed, Blackout toggle, edge feathering, and customizable re-dim delay after hover-clear."],
        ["New", "Browser Dimming Feathering & Expanded Browser Support: Added smooth edge feathering to Browser Dimming along with support for Yandex Browser, DuckDuckGo, and additional browsers."],
        ["New", "Mouse Scroll Activity & Wake: Scrolling the mouse wheel now resets the idle timer to prevent dimming while reading and wakes dimmed or blacked-out screens."],
        ["New", "Wake All Monitors on Input: Added an option for Move / Click / Scroll wake to wake all connected monitors simultaneously regardless of which display the cursor is on."],
        ["New", "All-Monitors Dim / Blackout Hotkey: Added a single global hotkey to toggle dim or blackout across all monitors at once."],
        ["New", "Hide Tray Icon Mode & Settings Hotkey: Added a Hide tray icon option under General that keeps all background protections running silently, paired with a dedicated hotkey to reopen the Settings window."],
        ["Fixes", "Zone Editing & Toggle Persistence: Fixed custom zone bounds, Invert states, and saved toggle options (such as Hover to Clear) failing to update or display properly until toggling the Zones feature off and back on."],
        ["Fixes", "Text Selection in Zoned Windows: Fixed mouse interaction and text selection being blocked inside zoned application windows, both inside and outside defined zone boundaries."],
        ["Fixes", "Maximized vs. Fullscreen Call & Stream Detection: Fixed communication and streaming apps (such as Microsoft Teams, Google Meet, Discord, and Root) being misidentified when maximized, properly distinguishing windowed, maximized, and fullscreen states so active calls and fullscreen live streams never dim."],
        ["Fixes", "Fullscreen App Dimming: Fixed fullscreen applications failing to auto-dim on schedule or respond to manual dim hotkeys."],
        ["Fixes", "Desktop Icon State on Startup: Fixed OLED Engine forcing desktop icons visible on launch when desktop icons are disabled in Windows."],
        ["Performance", "Zone Rendering & Input Hook Optimizations: Improved custom zone and hover transition smoothness and stability while reducing background tracking overhead."],
        ["Improvements", "Collapsible Zones Table with App Icons: Redesigned the Zones list to group zones under collapsible per-app rows with executable icons and a cleaner structured settings layout."],
        ["Version", "2.2.0"],
        ["New", "Live Tray Icon & Countdown Tooltip: The system tray icon now updates dynamically to reflect Active, Gentle Dim, Dimmed, Paused, and Never Dim states (alongside yellow and red pixel refresh reminders), with a live idle countdown in the hover tooltip."],
        ["New", "Tray Icon Visual Guide: Added a Tray Icon Guide inside Help & About -> Quick Help & Controls."],
        ["New", "Stats Graph View & CSV Export: Added an interactive graph view for visualizing usage trends and one-click CSV export for saving or analyzing stats externally."],
        ["New", "Peek Hotkey: Hold a dedicated hotkey to temporarily undim all screens for a quick glance, then release to return to dimmed immediately without waiting for the idle timer."],
        ["New", "Peek Hotkey: Hold a dedicated hotkey to temporarily undim all screens for a quick glance, then release to return to dimmed immediately without waiting for the idle timer."],
        ["New", "Meeting & Screen-Share Detection: Automatically treats active Microsoft Teams, Zoom, and OBS capture sessions as Never Dim so your display never darkens mid-call or mid-recording."],
        ["New", "Settings Export / Import & Per-Tab Reset: Back up your configuration, transfer it to another PC, or reset individual settings tabs without wiping your entire setup."],
        ["New", "Custom Zones — Invert & Per-Edge Offsets: Added an Invert option to dim the entire window except the configured zone (ideal for padded browser viewports like Zen Browser), plus individual pixel offset controls for each window edge."],
        ["New", "Redesigned Stats Tab: Overhauled the layout to show all 5 monitors at once with per-monitor filtering and multi-interval weekly reports."],
        ["New", "Taskbar Dimming — Darken Mode: Added a new Darken mode for taskbar dimming and renamed the standard dim option to Transparent mode."],
        ["New", "Revamped Live Status: Redesigned the Live Status view with a cleaner layout, clearer diagnostic breakdowns, executable icons next to active process names, and an active Gentle Dim indicator."],
        ["Fixes", "Video Detection Accuracy: Fixed fullscreen MPC-HC and MPC-BE pause detection, and eliminated false `"video playing / paused`" triggers in browsers caused by background apps, leftover states, closed tabs, or the YouTube home page."],
        ["Fixes", "Gentle Dim with Minimized Games: Fixed Gentle Dim skipping its gradual transition and fading immediately when a game is minimized on the desktop."],
        ["Fixes", "Multi-Monitor Manual Dimming: Fixed secondary monitors (Monitor 2+) failing to dim on schedule when Monitor 1 is manually dimmed or mid-Gentle Dim."],
        ["Fixes", "Fullscreen Click Wake Mode: Fixed Click wake mode failing to dismiss dim or blackout overlays during fullscreen games or after Alt+Tabbing."],
        ["Fixes", "In-Game Auto-Dim & Phantom Cursor: Fixed auto-dim wake behavior inside games (such as Rainbow Six Siege) and prevented the hidden cursor from clicking elements behind the screen."],
        ["Fixes", "Minimized Game Overlay & Desktop Icons: Fixed dim and blackout overlays getting stuck while scrolling on a secondary monitor with a game minimized, and fixed desktop icons failing to hide when launching a competitive game."],
        ["Fixes", "App Automation Reopen: Fixed configured applications not reopening properly after closing in App Automation."],
        ["Fixes", "HDR UI Visibility: Fixed invisible UI controls in HDR mode by automatically switching Mica/Acrylic glass backdrops to a solid dark background while HDR is active and restoring your chosen backdrop in SDR."],
        ["Performance", "General Code Optimizations."],
        ["Improvements", "Trigger Games Reset: Added a Reset button to quickly clear all entries in the Trigger Games table."],
        ["Improvements", "Quick Feature Requests: Added a Submit a Feature button inside Help & About."],

        ["Version", "2.1.4"],
        ["New", "Windows 11 24H2+ HDR API: Added support so Auto Color Management (WCG) is no longer misread or toggled as HDR."],
        ["New", "Secondary Monitor Cursor Hiding: Extended idle cursor hiding to dimmed secondary monitors (Monitors 2+) and updated the cursor guard to keep them hidden."],
        ["New", "Game Mode Relaunch Args: Preserved original command-line launch arguments when Game Mode reopens closed apps."],
        ["Fixes", "Idle Timer & Wake Resets: Fixed Monitor 1's idle countdown and wake logic repeatedly resetting on synthetic or background input by switching idle tracking to A_TimeIdlePhysical across IdleEngine.ahk and Wake.ahk."],
        ["Fixes", "Multi-Monitor Backdrop Dragging: Fixed the Settings window disappearing when dragged to another monitor while a backdrop is active by switching the theme in real time across monitors."],
        ["Fixes", "Idle Delays Over 1,000s: Fixed delays of 1,000+ seconds silently resetting to defaults on Apply/Save due to comma formatting."],
        ["Fixes", "Cursor Hide Toggle Timing: Fixed `"Hide cursor on idle`" toggling immediately when clicked instead of waiting for Apply/Save & Close."],
        ["Fixes", "Monitor 2 Primary Display: Fixed extra monitors failing to detect or wake when Monitor 2 is set as the Windows Primary display."],
        ["Fixes", "Browser Media Detection: Fixed false movie_playing detection when a windowed browser is covered on the same monitor or by a window dragged from an adjacent display, and tightened browser name matching."],
        ["Fixes", "Live Status & Labels: Fixed Live Status countdown text overlapping or getting covered by the red seconds counter, and updated status labels to read applied Auto-Dim settings instead of unsubmitted drafts."],
        ["Fixes", "Test Dim & Live HDR: Fixed `"Test Dim (3s)`" overlapping timers on rapid clicks and respected the live HDR toggle on Monitor 1 before Apply."],
        ["Fixes", "Browser Fade Speed: Fixed closing the Browser tab resetting saved browser fade speed back to 350 ms."],
        ["Fixes", "Pinned Presets: Fixed deleting a pinned preset leaving a broken pin reference behind."],
        ["Fixes", "Hotkey Formatting: Fixed hotkey normalization doubling < or > modifiers into invalid syntax and fixed modifier-only hotkey labels (showing Ctrl + Alt instead of Ctrl + !)."],
        ["Fixes", "UI, Tray & Startup Cleanups: Fixed disabled checkbox text swapping red and blue color channels, removed a duplicate `"Check for Updates`" tray entry, and removed a stray GUI call during startup INI loading."],
        ["Fixes", "Code & Anti-Cheat Cleanups: Fixed a syntax brace error in competitive-game polling, removed a duplicate else if block in CheckIdleActivity(), removed a misplaced code snippet in media playback detection, and stripped dead explorer.exe memory-injection calls to avoid false AV/anti-cheat flags."],
        ["Performance", "Faster Game Polling: Reduced competitive-game polling from 1000 ms to 250 ms (and bypassed throttling while extra monitors are dimmed) for faster wake response."],
        ["Performance", "Non-Blocking Browser UIA: Replaced blocking Critical `"On`" locks around browser UIA COM calls with a re-entrancy guard so stalled tabs do not freeze other timers."],
        ["Performance", "Memory & Hook Cleanup: Cleared old tray menu label buffers on rebuilds to prevent memory growth and properly released the desktop icon WinEvent hook on exit."],
        ["Improvements", "Per-Monitor Live Status: Kept Live Status active per monitor whenever at least one monitor has Auto-Dim enabled, rather than disabling it globally if one screen is set to manual."],
        ["Improvements", "DDC/CI Power-Off Settle: Added a 1.5 s settle window after DDC/CI monitor power-off so Windows PnP display events do not immediately wake the screen back up."],
        ["Improvements", "Game Mode Exit & Shutdown: Cancelled the Game Mode exit countdown if a trigger game launches mid-countdown and skipped relaunching apps during Windows shutdown or logoff."],
        ["Improvements", "Audio & DPI Scaling: Scaled built-in notification sounds (Notify and Ding) in memory with the 4-step volume setting and scaled browser toolbar popup thresholds by window DPI."],
        ["Improvements", "Update Guard, Hotkeys & Logs: Added a re-entrancy guard to update checks, persisted utility hotkey rebinds in uncompiled .ahk mode, cleaned up unused wake listeners immediately after single-monitor fades, and removed verbose stack-trace spam from logs."],
        ["Improvements", "Idle Reset Diagnostics: Added a RESET primary timer: debug trace in IdleEngine.ahk to log input, physical idle, click, movement, and cursor coordinates when a timer reset occurs."],
        ["Version", "2.1.3"],
        ["New", "Tray Check for Updates: Added a `"Check for Updates`" option directly to the system tray menu for quick access and so you can update to the latest version even if the Settings GUI is inaccessible."],
        ["New", "Report a Bug Button: Added a `"Report a Bug`" button to the right end of the Silent Crash row in Help / About, opening the GitHub issue template picker directly."],
        ["New", "Safe Launch & Tray Failsafes: Hold Shift at startup (or pass /safe) to launch with the window backdrop disabled, or use the new `"Reset Window Style (Backdrop Off)`" tray item to reopen Settings in the plain style."],
        ["Fixes", "Missing Settings Text with Window Backdrops: Disabled Mica / Mica Alt backdrops by default and marked them experimental to fix invisible GDI text on affected systems. Enabling a backdrop now forces Dark mode and disables Custom Color and Eyedropper to prevent rendering conflicts."],
        ["Performance", "General performance fixes"],
        ["Improvements", "Desktop Icon Hiding Cleanup: Hidden the inactive fade slider and renamed the setting and tray item to `"Hide desktop icons on idle`", keeping icons instant-hide without a cover-window fade to avoid HDR and selection-box issues."],
        ["Improvements", "Theme & Backdrop Layout: Moved the Backdrop dropdown to the right edge of the Theme row and removed the Yes/No experimental confirmation popup."],
        ["Version", "2.1.2"],
        ["New", "Diagnostic Self-Test: Added an automated self-test run inside the Ctrl+Alt+H diagnostic report to verify feature functionality."],
        ["Fixes", "Live Status Process Accuracy: Fixed live status displaying an incorrect line instead of the observed process."],
        ["Fixes", "Theme Color Freeze & Crash: Fixed an issue where changing any theme color could freeze or crash the app."],
        ["Fixes", "Unhandled Variable Errors: Fixed unhandled errors caused by unassigned variables in BoxSubclassProc and GaOnListBoxCommand."],
        ["Fixes", "Desktop Icon Hiding & Fade Logic: Fixed remaining desktop icon hiding and fade behavior issues."],
        ["Performance", "Core Code Optimization: Applied further code optimizations and runtime stability fixes across the codebase."],
        ["Improvements", "Clean Monitor Tab Status Output: Updated monitor tab status lines to display clean, deduplicated process names instead of raw debug entries."],
        ["Improvements", "Desktop Icon Opacity Removal: Removed the desktop icon Opacity setting so visible icons remain fully opaque, as layering breaks the marquee selection box and cannot be worked around under current transparency constraints."],
        ["Version", "2.1.1"],
        ["New", "Diagnostic Self-Test: Added an automated self-test run inside the Ctrl+Alt+H diagnostic report to verify feature functionality."],
        ["Fixes", "Live Status Process Accuracy: Fixed live status displaying an incorrect line instead of the observed process."],
        ["Fixes", "Theme Color Freeze & Crash: Fixed an issue where changing any theme color could freeze or crash the app."],
        ["Fixes", "Unhandled Variable Errors: Fixed unhandled errors caused by unassigned variables in BoxSubclassProc and GaOnListBoxCommand."],
        ["Fixes", "Desktop Icon Hiding & Fade Logic: Fixed remaining desktop icon hiding and fade behavior issues."],
        ["Performance", "Core Code Optimization: Applied further code optimizations and runtime stability fixes across the codebase."],
        ["Improvements", "Clean Monitor Tab Status Output: Updated monitor tab status lines to display clean, deduplicated process names instead of raw debug entries."],
        ["Version", "2.1.0"],
        ["New", "Backdrop Themes: Added Mica, Mica Alt, and Acrylic window backdrop options."],
        ["New", "Frameless Unified UI & Dynamic Controls: Removed the standard title bar for a unified window theme, with dynamic light mode, dark mode, and custom accent color support across boxes and buttons."],
        ["New", "Never-Dim List Reset: Added a reset button to quickly clear all entries from the never-dim apps table."],
        ["New", "Timed Dimming Pause Presets: Replaced the pause automation toggle in the tray menu with timed dimming pause presets."],
        ["New", "Dynamic Multi-Monitor Tray Hotkeys: Updated the tray menu to display the exact connected monitor count alongside their individual hotkeys instead of limiting to two monitors."],
        ["Fixes", "Tray Icon Custom Color Consistency: Fixed an issue where custom colors were not applying evenly across the tray icon."],
        ["Fixes", "Desktop Icon Fade & Dimming Behavior: Fixed an issue causing the background or desktop to fade or dim when desktop icons appeared."],
        ["Performance", "Core Code Optimization: Optimized the codebase for faster feature handling and responsiveness."],
        ["Improvements", "Live Status Countdown Warning: Updated the live status `"dims in`" timer text to turn red once the countdown reaches 3 seconds."],
        ["Version", "2.0.1"],
        ["Fixes", "Cursor-Restore Hotkey Startup Error: Fixed an unassigned local variable error on Util_CursorRestore_Hotkey that caused OLED Engine to crash on launch or immediately after updating to v2.0.0."],
        ["Version", "2.0.0"],
        ["New", "Revamped Settings UI & Animations: Redesigned the Settings interface from the ground up with a cleaner layout, smoother animations, and refined theme controls."],
        ["New", "Custom App Dimming Zones: Added a dedicated Zones tab allowing you to draw custom dim rectangles over static panels, sidebars, or HUD elements in any application with Per-Monitor v2 DPI awareness and automatic hover-clearing."],
        ["New", "Windows Taskbar Dimming: Added a click-through dim overlay for primary and secondary taskbars that smoothly clears on hover or fullscreen apps, working even when Windows taskbar auto-hide is enabled."],
        ["New", "Context-Aware Never Dim Manager: Revamped the app exclusion system with a running-process picker and per-app window state rules (Fullscreen, Maximized, Windowed, Background, or Minimized) where the frontmost window takes priority."],
        ["New", "Per-Monitor Wake Modes: Added options in the monitor settings to wake dimmed displays on mouse movement, mouse click, or both."],
        ["New", "Gentle Pre-Dim Stage: Added a smooth, subtle pre-dim transition right before monitors reach their full dim or blackout level."],
        ["New", "Custom Theme & Accent Color Picker: Added an accent color control to customize text and slider colors using a color picker, screen eyedropper, or your Windows accent color, paired with adaptive dark mode contrast for all inputs, dropdowns, and group boxes."],
        ["New", "Per-Browser Toolbar Heights & Monitor Awareness: Browser toolbar dimming now respects per-monitor dimming toggles and supports custom toolbar height overrides per browser executable."],
        ["New", "Tray HDR/SDR Status Badge: Added a live HDR ON / SDR ON indicator directly next to the display mode toggle in the system tray menu."],
        ["New", "Customizable In-App Hotkeys & Support Link: Added dedicated customizable hotkeys inside the app, including a rebindable cursor-restore hotkey replacing the hardcoded Ctrl + Alt + C shortcut, along with a Ko-fi support button."],
        ["Fixes", "Desktop Drag-Selection Marquee: Fixed an issue where holding left-click and dragging on empty desktop space failed to render the selection box while desktop icons were hidden."],
        ["Fixes", "AltGr / International Keyboard Conflict: Replaced the hardcoded Ctrl + Alt + C shortcut with a configurable hotkey so it no longer blocks Right Alt + C (ć) on Polish and international keyboards."],
        ["Fixes", "Startup & Restart Persistence: Fixed app triggers and G-SYNC automation settings not staying enabled after restarting the app or rebooting Windows."],
        ["Fixes", "Click-Mode Overlay Dismissal: Fixed an issue where opening another window prevented click-to-wake from dismissing an active dim overlay."],
        ["Fixes", "Competitive Gaming Cursor Visibility: Fixed the mouse cursor being hidden while a competitive game is running before the screen actually dims."],
        ["Fixes", "Unfocused Browser Toolbar Dimming: Fixed browser toolbars failing to fade in when the browser window was not focused."],
        ["Fixes", "Browser Slider Rendering Artifact: Fixed faint white artifact boxes appearing when dragging sliders on the Browser tab."],
        ["Fixes", "What's New Text Auto-Highlight: Fixed the What's New section in Help & About automatically highlighting all text when expanded."],
        ["Performance", "Idle Polling Optimization: Disabled Live Status polling when auto-idle toggles are turned off to reduce background CPU usage."],
        ["Performance", "Accelerated Wake Response & Smooth Dragging: Sped up wake fade-out transitions for immediate responsiveness while preserving dim fade times, and eliminated window dragging stutter."],
        ["Improvements", "Settings Layout & Responsiveness: Reorganized control spacing and visual contrast across tabs for easier navigation and readability."],
        ["Version", "1.2.0"],
        ["New", "Browser Toolbar Dimming: Integrated smart auto-dimming and blackout for browser toolbars across all major browsers, supporting fullscreen/maximized windows, any resolution, and both horizontal and vertical monitors."],
        ["New", "Window-Tracked Toolbar Overlays: Browser toolbar overlays now anchor directly to the active browser window and follow its position smoothly as you move or resize it."],
        ["New", "Desktop Icon Opacity & Fade Controls: Added a fade-transition slider for desktop icons along with an opacity slider to control icon visibility levels."],
        ["New", "Cursor Restore Hotkey: Added a global Ctrl + Alt + C hotkey to immediately restore the mouse cursor if it becomes hidden or goes missing."],
        ["New", "Independent Cursor & Icon Toggles: Separated cursor hiding and desktop icon hiding into standalone toggles so each feature operates independently."],
        ["Fixes", "Secondary Monitor Wake Failure: Fixed an issue where secondary displays dimmed properly but failed to wake when the primary display was not indexed as Monitor 1; all monitors now wake reliably at manual-dim speed with a failsafe to clear stuck overlays."],
        ["Fixes", "Settings UI Blur & Scaling: Fixed DPI scaling and rendering issues that caused the Settings GUI to look blurry or pixelated."],
        ["Fixes", "Persistent Hidden Cursor on Launch & Exit: Disabled cursor hiding by default on fresh installs and ensured the system cursor always restores cleanly when exiting the app."],
        ["Fixes", "Mid-Session Cursor Flicker & Icon Hiding: Decoupled cursor and desktop icon hiding into separate feature loops to reduce mid-session flickering and visibility issues."],
        ["Performance", "General Performance & Wake Speed: Applied general runtime optimizations and accelerated secondary monitor wake routines so dimming overlays clear instantaneously."],
        ["Improvements", "Help & About Layout: Resized and reorganized the Help / About tab for a cleaner, less cluttered release notes display."],
        ["Version", "1.1.0"],
        ["New", "Presets in the tray menu let you switch without opening Settings."],
        ["New", "Press Ctrl+Alt+H for a diagnostic report on dimming, automation, presets, games, video, cursor and desktop icons, copied to your clipboard."],
        ["Fixes", "Manually dimmed or blacked-out monitors now wake on mouse movement."],
        ["Fixes", "Resolved cursor flashing and desktop icons not hiding during blackouts."],
        ["Performance", "Reduced background disk and CPU use."],
        ["Version", "1.0.0"],
        ["First Release", "Multi-monitor OLED burn-in protection with idle dimming, HDR/SDR switching, pixel refresh tracking, game automation and in-app updates."]
    ]
    SortChangelogEntries(changelogEntries)    ; [sort-sections] New / Fixes / Performance / Improvements order inside every version
    edtChangelog := AddChangelogRichEdit(g, lay.ix, aboutY + 24, lay.iw, logEditH, changelogEntries, UI_Dark_Mode)
    txtLogTitle.OnEvent("Click", (*) => OpenReleaseNotesWindow(changelogEntries))
    RegisterTip(txtLogTitle, "Click to open the release notes in a large, resizable window.")
    aboutY += 24 + logEditH + 14 + 8

    helpLines := [
        ["0 = Disabled",     "An idle delay (s) or dim level (%) of 0 turns that category off."],
        ["Monitors 2–5",     "Each display is independent; activity wakes only that display."],
        ["Hotkeys",          "None by default. Record one per monitor in the Hotkeys tab."],
        ["Cursor missing?",  "Press Ctrl+Alt+C to bring it back instantly."],
        ["Diagnostics",      "Press Ctrl+Alt+H anytime to open the live state and self-test report."],
        ["Command line",     "Control OLED Engine from a Stream Deck button or Task Scheduler."],
        ["Tray icon",        "The top-right dot shows the dim state and the bottom-right dot shows pixel refresh. Hover the icon for a live countdown."]
    ]
    legendGroups := [
        ["Dim state",     [["Active", 0, 0], ["Gentle", 0, 1], ["Dimmed", 0, 2], ["Paused", 0, 3], ["Never dim", 0, 4]]],
        ["Pixel refresh", [["Up to date", 0, 0], ["Due soon", 1, 0], ["Overdue", 2, 0]]]
    ]

    aboutLater := []
    boxHelp := AddSectionBox(g, lay.bx, aboutY, lay.bw, 100, "Quick Help && Controls", UI_Dark_Mode)
    aboutLater.Push(boxHelp)

    ; Bold titles in a left column, the description beside them. The same column holds the legend row titles,
    ; so the bold titles, the descriptions and the legend icons all line up.
    helpTitleFont := "s9 bold " (UI_Dark_Mode ? "cFFFFFF" : "c000000")
    helpTitleCtls := []
    helpTitleW := 0
    allTitles := []
    for row in helpLines {
        allTitles.Push(row[1])
    }
    for grp in legendGroups {
        allTitles.Push(grp[1])
    }
    for titleText in allTitles {
        titleCtl := g.AddText("x" lay.ix " y" (aboutY + 24) " +0x100", titleText)
        StyleControlTheme(titleCtl, UI_Dark_Mode)
        titleCtl.SetFont(helpTitleFont, "Segoe UI")
        helpTitleCtls.Push(titleCtl)
        helpTitleW := Max(helpTitleW, HelpMeasureTextW(titleCtl, titleText))
    }
    helpTitleW += 14

    helpY := aboutY + 24
    for i, row in helpLines {
        isCliRow := (row[1] = "Command line")    ; [cli-guide] this row also holds the button that opens the command line guide (CliIpc.ahk)
        helpBody := g.AddText("x" (lay.ix + helpTitleW) " y" helpY " w" (lay.iw - helpTitleW - (isCliRow ? 140 : 0)) " +0x100", row[2])
        StyleControlTheme(helpBody, UI_Dark_Mode)
        helpBody.GetPos(, , , &helpLineH)
        helpTitleCtls[i].Move(lay.ix, helpY, helpTitleW)
        aboutLater.Push(helpTitleCtls[i])
        aboutLater.Push(helpBody)
        if isCliRow {
            btnCliGuide := g.AddButton("x" (lay.ix + lay.iw - 130) " y" (helpY - 4) " w130 h26", "Read the Guide")
            StyleControlTheme(btnCliGuide, UI_Dark_Mode)
            aboutLater.Push(btnCliGuide)
            RegisterTip(btnCliGuide, "Opens a short guide in plain words: how to control OLED Engine from a Stream Deck button, Task Scheduler or a shortcut (for example OLED_Engine.exe --blackout on).")
            btnCliGuide.OnEvent("Click", (*) => OpenCliGuideWindow())
            helpLineH := Max(helpLineH, 22)
        }
        helpY += helpLineH + 4
    }

    ; Tray icon legend: the real icons (same function the tray uses), one row per group
    legendIconSize := 22
    legendRowH := 28
    legendCellW := (lay.iw - helpTitleW) // 5
    legendY := helpY + 4
    for gi, grp in legendGroups {
        grpTitle := helpTitleCtls[helpLines.Length + gi]
        grpTitle.Move(lay.ix, legendY + 3, helpTitleW)
        aboutLater.Push(grpTitle)
        for idx, item in grp[2] {
            hIc := GetCachedStateIcon(item[2], item[3])
            if !hIc {
                continue
            }
            cx := lay.ix + helpTitleW + (idx - 1) * legendCellW
            legendPic := g.AddPicture("x" cx " y" legendY " w" legendIconSize " h" legendIconSize, "HICON:*" hIc)
            legendLbl := g.AddText("x" (cx + legendIconSize + 6) " y" (legendY + 3) " w" (legendCellW - legendIconSize - 10) " +0x100", item[1])
            StyleControlTheme(legendLbl, UI_Dark_Mode)
            aboutLater.Push(legendPic)
            aboutLater.Push(legendLbl)
        }
        legendY += legendRowH
    }
    helpY := legendY
    helpBoxH := helpY - aboutY + 4
    boxHelp.Move(, , , helpBoxH)
    aboutY += helpBoxH + 8

    boxCrash := AddSectionBox(g, lay.bx, aboutY, lay.bw, 100, "Error Log", UI_Dark_Mode)
    aboutLater.Push(boxCrash)
    txtErrInfo := g.AddText("x" lay.ix " y" (aboutY + 24) " w" lay.iw " +0x100", "Unexpected errors are captured quietly in logs\errors.log, with a short note of what happened just before each one, and never interrupt you with popups. Newest entries are always at the top.")
    StyleControlTheme(txtErrInfo, UI_Dark_Mode, true)
    txtErrInfo.GetPos(, , , &errInfoH)
    aboutLater.Push(txtErrInfo)

    crashBtnY := aboutY + 24 + errInfoH + 8
    btnOpenErrLog := g.AddButton("x" lay.ix " y" crashBtnY " w150 h26", "Open Error Log")
    btnOpenLogsDir := g.AddButton("x" (lay.ix + 158) " y" crashBtnY " w150 h26", "Open Logs Folder")
    StyleControlTheme(btnOpenErrLog, UI_Dark_Mode)
    StyleControlTheme(btnOpenLogsDir, UI_Dark_Mode)
    aboutLater.Push(btnOpenErrLog)
    aboutLater.Push(btnOpenLogsDir)
    btnOpenErrLog.OnEvent("Click", (*) => OpenErrorLogFile())
    btnOpenLogsDir.OnEvent("Click", (*) => OpenLogsFolder())
    btnBugReport := g.AddButton("x" (lay.ir - 150) " y" crashBtnY " w150 h26", "🐞  Report a Bug")
    StyleControlTheme(btnBugReport, UI_Dark_Mode)
    aboutLater.Push(btnBugReport)
    RegisterTip(btnBugReport, "Opens the OLED Engine GitHub issues page in your browser so you can report a bug. Please include your version (v" APP_VERSION ") and your Windows build.")
    btnBugReport.OnEvent("Click", (*) => LogViewer.Export())
    btnFeatureReq := g.AddButton("x" (lay.ir - 150 - 8 - 160) " y" crashBtnY " w160 h26", "💡  Submit a Feature")
    StyleControlTheme(btnFeatureReq, UI_Dark_Mode)
    aboutLater.Push(btnFeatureReq)
    RegisterTip(btnFeatureReq, "Opens the OLED Engine GitHub issues page in your browser: click New issue, then choose the feature request option to suggest an idea. Please include your version (v" APP_VERSION ").")
    btnFeatureReq.OnEvent("Click", (*) => LogViewer.Feature())

    crashBoxH := crashBtnY - aboutY + 26 + 14
    boxCrash.Move(, , , crashBoxH)
    aboutY += crashBoxH

           ; Fit the What's New box to the room the other sections leave: grows when there is space, shrinks when tight.
    aboutOverflow := aboutY - (14 + tabH - 12)
    newLogH := Max(60, logEditH - aboutOverflow)
    aboutShift := newLogH - logEditH
    if (aboutShift != 0) {
        edtChangelog.Move(, , , newLogH)
        boxLog.Move(, , , 24 + newLogH + 14)
        for aboutCtl in aboutLater {
            aboutCtl.GetPos(, &aboutCy)
            aboutCtl.Move(, aboutCy + aboutShift)
        }
    }
}


; Width in pixels of text drawn with the control's current font (used to size the bold title column in Quick Help).
HelpMeasureTextW(ctl, text) {
    w := 0
    try {
        hdc := DllCall("GetDC", "Ptr", ctl.Hwnd, "Ptr")
        hf := SendMessage(0x31, 0, 0, ctl.Hwnd)    ; WM_GETFONT
        old := DllCall("SelectObject", "Ptr", hdc, "Ptr", hf, "Ptr")
        sz := Buffer(8, 0)
        DllCall("GetTextExtentPoint32W", "Ptr", hdc, "Str", text, "Int", StrLen(text), "Ptr", sz)
        w := NumGet(sz, 0, "Int")
        DllCall("SelectObject", "Ptr", hdc, "Ptr", old)
        DllCall("ReleaseDC", "Ptr", ctl.Hwnd, "Ptr", hdc)
    }
    return (w > 0) ? w : StrLen(text) * 8
}

; Read-only rich text box for the changelog: a centered version number, then one heading per section
; with its items as bullets underneath. An entry ["Version", "x.y.z"] starts a new version block.
AddChangelogRichEdit(g, x, y, w, h, entries, dark) {
    global ThemeSurfaceRgb
    static hLib := DllCall("LoadLibrary", "Str", "Msftedit.dll", "Ptr")
       re := g.AddCustom("ClassRICHEDIT50W x" x " y" y " w" w " h" h " +0x4 +0x40 +0x800 +0x200000 +E0x200 +Tabstop")
    hwnd := re.Hwnd
    try DllCall("uxtheme\SetWindowTheme", "Ptr", hwnd, "Str", dark ? "DarkMode_Explorer" : "Explorer", "Ptr", 0)

    ; Group the entries by version, then by section (in the order each section first appears)
    blocks := []
    for e in entries {
        if (e[1] = "Version") {
            blocks.Push({ver: e[2], names: [], items: Map()})
            continue
        }
        if !blocks.Length {
            blocks.Push({ver: "", names: [], items: Map()})
        }
        cur := blocks[blocks.Length]
        if !cur.items.Has(e[1]) {
            cur.names.Push(e[1])
            cur.items[e[1]] := []
        }
        cur.items[e[1]].Push(e[2])
    }

    rows := []
    for blk in blocks {
        if (A_Index > 1) {
            rows.Push(["gap", ""])
        }
        if (blk.ver != "") {
            rows.Push(["ver", "Version " blk.ver])
        }
        for secName in blk.names {
            if (A_Index > 1) {
                rows.Push(["gap", ""])
            }
            rows.Push(["head", secName])
            for item in blk.items[secName] {
                rows.Push(["item", "• " item])
            }
        }
    }

    ; [fast-notes] The whole list is built as ONE RTF document and sent in a single EM_SETTEXTEX message. (Formatting line by line with
    ; EM_SETSEL + charformat + paraformat re-flowed the whole box hundreds of times, which is what made the window take seconds to open.)
    plain := dark ? 0xFFFFFF : 0x000000
    accent := dark ? 0x6EE7B7 : 0x1D4ED8
    rtfCol(rgb) => "\red" ((rgb >> 16) & 255) "\green" ((rgb >> 8) & 255) "\blue" (rgb & 255) ";"
    rtfEsc(t) {
        o := ""
        for ch in StrSplit(t) {
            c := Ord(ch)
            if (ch = "\" || ch = "{" || ch = "}") {
                o .= "\" ch
            } else if (c > 126) {
                o .= "\u" (c > 32767 ? c - 65536 : c) "?"
            } else if (c >= 32) {
                o .= ch
            }
        }
        return o
    }
    rtf := "{\rtf1\ansi\deff0{\fonttbl{\f0\fnil Segoe UI;}}{\colortbl;" rtfCol(plain) rtfCol(accent) "}\f0\fs19\cf1 "
    for row in rows {
        endPar := (A_Index < rows.Length) ? "\par " : " "
        kind := row[1]
        if (kind = "gap") {
            rtf .= "\pard\ql\fs19" endPar
        } else if (kind = "ver") {
            rtf .= "\pard\qc\b\fs23\cf1 " rtfEsc(row[2]) "\b0\fs19" endPar                      ; bold, larger, centred
        } else if (kind = "head") {
            rtf .= "\pard\ql\b\fs20\cf2 " rtfEsc(row[2]) "\b0\cf1\fs19" endPar                  ; bold, accent colour
        } else {
            itemTxt := row[2]
            colonPos := InStr(itemTxt, ":")
            if (colonPos > 3 && colonPos <= 70) {    ; bold lead-in label, e.g. "Added toolbar dimming:" (skips the "• " bullet)
                body := rtfEsc(SubStr(itemTxt, 1, 2)) "\b " rtfEsc(SubStr(itemTxt, 3, colonPos - 2)) "\b0 " rtfEsc(SubStr(itemTxt, colonPos + 1))
            } else {
                body := rtfEsc(itemTxt)
            }
            rtf .= "\pard\ql\li310\fi-150\fs19\cf1 " body endPar                               ; wrapped lines line up under the text
        }
    }
    rtf .= "}"
    rtfBuf := Buffer(StrPut(rtf, "UTF-8"), 0)
    StrPut(rtf, rtfBuf, "UTF-8")
    stx := Buffer(8, 0)    ; SETTEXTEX: flags ST_DEFAULT, codepage 0
    DllCall("SendMessageW", "Ptr", hwnd, "UInt", 0x0CF, "Ptr", 0, "Ptr", 0)                       ; EM_SETREADONLY off while the text goes in
    DllCall("SendMessageW", "Ptr", hwnd, "UInt", 0x461, "Ptr", stx.Ptr, "Ptr", rtfBuf.Ptr)         ; EM_SETTEXTEX
    DllCall("SendMessageW", "Ptr", hwnd, "UInt", 0x0CF, "Ptr", 1, "Ptr", 0)                       ; EM_SETREADONLY on
    DllCall("SendMessageW", "Ptr", hwnd, "UInt", 0x443, "Ptr", 0, "Int", RgbToBgr(ThemeSurfaceRgb))  ; EM_SETBKGNDCOLOR
    DllCall("SendMessageW", "Ptr", hwnd, "UInt", 0x0B1, "Ptr", 0, "Ptr", 0)   ; caret to top
    DllCall("SendMessageW", "Ptr", hwnd, "UInt", 0x0B7, "Ptr", 0, "Ptr", 0)   ; EM_SCROLLCARET
    return re
}

; Large, resizable release notes window (reuses the same RichEdit builder, so bolding and colors match)
OpenReleaseNotesWindow(entries) {
    global UI_Dark_Mode, ReleaseNotesGui
    static builtDark := -1
    if IsObject(ReleaseNotesGui) {    ; [fast-notes] the window is only hidden when closed, so reopening is instant (rebuilt only if the theme changed)
        if (builtDark = !!UI_Dark_Mode) {
            try {
                ReleaseNotesGui.Show()
                return
            }
        }
        try ReleaseNotesGui.Destroy()
        ReleaseNotesGui := ""
    }
    builtDark := !!UI_Dark_Mode
    rg := Gui("+Resize +MinSize480x320 +DPIScale", "OLED Engine - Release Notes")
    ApplyGuiTheme(rg, UI_Dark_Mode)
    rg.MarginX := 0
    rg.MarginY := 0
    rg.AddButton("x-60 y-60 w1 h1", "")      ; invisible focus holder: Windows gives it the first focus instead of selecting the notes
    bigRe := AddChangelogRichEdit(rg, 12, 12, 760, 560, entries, UI_Dark_Mode)
    rg.OnEvent("Size", (gObj, minMax, w, h) => (minMax = -1) ? 0 : bigRe.Move(12, 12, w - 24, h - 24))
    CloseReleaseNotes(*) {
        global ReleaseNotesGui
        try ReleaseNotesGui.Hide()
    }
    rg.OnEvent("Close", CloseReleaseNotes)
    rg.OnEvent("Escape", CloseReleaseNotes)
    ReleaseNotesGui := rg
        ; Hide the selection highlight while the window fades in (Windows selects everything when it gives the box focus)
    DllCall("SendMessageW", "Ptr", bigRe.Hwnd, "UInt", 0x43F, "Ptr", 1, "Ptr", 0)       ; EM_HIDESELECTION: hide
    rg.Show("w784 h584 Center")    ; [fast-notes] plain show: ShowWithFade repainted the whole RichEdit on every fade step
    ClearNotesSel() {
        try {
            DllCall("SendMessageW", "Ptr", bigRe.Hwnd, "UInt", 0xB1, "Ptr", 0, "Ptr", 0)    ; EM_SETSEL 0,0: nothing selected
            DllCall("SendMessageW", "Ptr", bigRe.Hwnd, "UInt", 0x43F, "Ptr", 0, "Ptr", 0)   ; EM_HIDESELECTION: show again
        }
    }
    ClearNotesSel()
}

OpenLogsFolder() {
    logDir := A_ScriptDir "\logs"
    if !DirExist(logDir) {
        try DirCreate(logDir)
    }
    RunAsDesktopUser(logDir)
}

; [sort-sections] Orders the entries of every version block as New, Fixes, Performance, Improvements, Removed, First Release (stable inside a
; section), so the in-app What's New list always reads in the same order Auto-Builder writes it. Version rows stay where they are.
SortChangelogEntries(entries) {
    static rank := Map("New", 1, "Fixes", 2, "Performance", 3, "Improvements", 4, "Removed", 5, "First Release", 6)
    out := []
    block := []
    flush() {
        loop block.Length {    ; stable insertion sort by section rank
            i := A_Index
            while (i > 1 && rank.Get(block[i][1], 9) < rank.Get(block[i - 1][1], 9)) {
                tmp := block[i]
                block[i] := block[i - 1]
                block[i - 1] := tmp
                i--
            }
        }
        for it in block {    ; own loop variable: a nested function shares the outer variables, and the outer loop still needs its "e"
            out.Push(it)
        }
        block := []
    }
    for e in entries {
        if (e[1] = "Version") {
            flush()
            out.Push(e)
        } else {
            block.Push(e)
        }
    }
    flush()
    entries.Length := 0
    for e in out {
        entries.Push(e)
    }
}
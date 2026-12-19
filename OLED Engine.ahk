#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon

; --- Cursor & desktop icon watchdog mode (runs when launched by StartCursorWatchdog) ---
if (A_Args.Length >= 2 && A_Args[1] = "--cursor-watchdog") {
    targetPid := IsInteger(A_Args[2]) ? Integer(A_Args[2]) : 0
    if (targetPid > 0) {
        ProcessWaitClose(targetPid)
        DllCall("SystemParametersInfo", "UInt", 0x0057, "UInt", 0, "Ptr", 0, "UInt", 0) ; restore cursors
        dv := DllCall("FindWindowEx", "Ptr", DllCall("FindWindow", "Str", "Progman", "Ptr", 0, "Ptr"), "Ptr", 0, "Str", "SHELLDLL_DefView", "Ptr", 0, "Ptr")
        w := 0
        while (!dv) {
            w := DllCall("FindWindowEx", "Ptr", 0, "Ptr", w, "Str", "WorkerW", "Ptr", 0, "Ptr")
            if (!w)
                break
            dv := DllCall("FindWindowEx", "Ptr", w, "Ptr", 0, "Str", "SHELLDLL_DefView", "Ptr", 0, "Ptr")
        }
        if (dv) {
            lv := DllCall("FindWindowEx", "Ptr", dv, "Ptr", 0, "Str", "SysListView32", "Ptr", 0, "Ptr")
            if (lv) {
                DllCall("SetLayeredWindowAttributes", "Ptr", lv, "UInt", 0, "UChar", 255, "UInt", 2)
                hideIcons := RegRead("HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced", "HideIcons", 0)
                if (hideIcons != 1)
                    DllCall("ShowWindow", "Ptr", lv, "Int", 8) ; SW_SHOWNA
            }
        }
    }
    ExitApp()
}

; --- Enforce single instance for normal launches (with clean handoff for updates, elevation & reload) ---
gSingleInstanceMutex := 0
waitHandoffPid := GetWaitPidArg()
if (waitHandoffPid > 0) {
    try ProcessWaitClose(waitHandoffPid, 5)
}
if !AcquireSingleInstanceMutex(waitHandoffPid > 0) {
    ExitApp()
}
; Load DLLs from System32 only, so a planted DLL next to the app is never picked up. Must stay first.
DllCall("kernel32\SetDefaultDllDirectories", "UInt", 0x00000800)
; Free-spin mouse wheels (e.g. Logitech Hyper-Fast) and scrolling during startup send many wheel events per second, which
; trips AutoHotkey's runaway-hotkey warning ("71 hotkeys have been received"). Raise the limit before any hotkeys exist.
A_MaxHotkeysPerInterval := 100000
A_HotkeyInterval := 1000
; Enable Per-Monitor v2 DPI awareness before any GUI or tray icon is created
dpiAwareOk := false
try dpiAwareOk := !!DllCall("SetProcessDpiAwarenessContext", "Ptr", -4, "Int")
if !dpiAwareOk {
    try DllCall("SetProcessDPIAware")
}
;@Ahk2Exe-SetMainIcon assets\OLED Engine.ico
Persistent
ListLines False
ProcessSetPriority("BelowNormal")
; Idle detection (A_TimeIdlePhysical) only sees keyboard input if the keyboard hook is installed. Wake.ahk always installs the
; mouse hook, so without this line keyboard activity would be ignored whenever no hotkey happens to need the keyboard hook.
InstallKeybdHook()
; Opt out of Windows power throttling (EcoQoS) and timer coalescing so the 40-120 ms timers stay on time with Settings closed
try {
    oledThrottleCfg := Buffer(12, 0)
    NumPut("UInt", 1, oledThrottleCfg, 0)     ; Version
    NumPut("UInt", 0x5, oledThrottleCfg, 4)   ; ControlMask: EXECUTION_SPEED (0x1) | IGNORE_TIMER_RESOLUTION (0x4)
    NumPut("UInt", 0, oledThrottleCfg, 8)     ; StateMask 0 = throttling OFF for both
    DllCall("kernel32\SetProcessInformation", "Ptr", DllCall("kernel32\GetCurrentProcess", "Ptr"), "Int", 4, "Ptr", oledThrottleCfg.Ptr, "UInt", 12)
    DllCall("winmm\timeBeginPeriod", "UInt", 1)
}
SetWinDelay(-1)
SetControlDelay(-1)
; [live-fast] Live Status text refresh rate. Fast only while the Settings window is visible AND on a tab with a Live Status box.
LIVE_STATUS_FAST_MS                := 100       ; visible, on a Monitor tab (was 500)
LIVE_STATUS_TAB_MS                 := 250       ; visible, but on a tab without a Live Status box (just watches for a tab switch)
LIVE_STATUS_IDLE_MS                := 1000      ; minimized / hidden: only a cheap visibility check, no updates
LIVE_STATUS_BG_MS                  := 300       ; visible on a Monitor tab but Settings is not the active window (you are working elsewhere)
TAB_ANIM_FPS_OVERLAY             := false      ; [test] true = after each tab glide, show a small tooltip with the real fps (set false once you are happy)
STATS_TEST_FAKE_MONITORS            := 0         ; [test] set to 2..5 to PREVIEW the Stats tab as if that many monitors were connected (layout test only, long sample numbers; 0 = off)
LIVE_FADE_MS                       := 170       ; [live-fade] length of the soft fade-in when a Live Status text changes (0 = no fade)
LIVE_FADE_START                    := 0.25      ; [live-fade] how visible the new text starts (0 = invisible, 1 = full)
LiveStatusPeriodMs                 := 0         ; period the Live Status timer is currently armed with
LiveStatusFast                     := false     ; true while the Live Status is on screen: the detection caches also shorten (see WindowContext.ahk)
#Include %A_ScriptDir%\scripts\App Automation.ahk
#Include %A_ScriptDir%\scripts\Updater.ahk
#Include scripts\TaskbarDimming.ahk
#Include scripts\NeverDim.ahk
#Include %A_ScriptDir%\scripts\SelfTest.ahk
#Include scripts\Zone Dimming.ahk
#Include scripts\PanelZones.ahk
#Include scripts\UsageStats.ahk
Browser_Dim_Fade_Ms := 350
BrowserPreviewFadeMs := 350

; ##############################################################################
; ##  @CHANGELOG  -  DEV LOG OF WHAT'S NEW / CHANGED / FIXED                   ##
; ##  (search this file for "@CHANGELOG" to jump here)                         ##
; ##############################################################################
; ------------------------------------------------------------------------------
; RELEASE (next)  -  APP_VERSION below says 2.4.1 until this is released
;   FIX   fixes-2: Settings fits high-DPI screens (scroll bar), popups follow DPI scaling, one debug-log watcher, full blank-cursor check,
;         browser fallback height migration, full paths in Never Dim, UTF-16 ini files, Reset This Tab, tray drag capture loss,
;         Max / Kick title matching, re-entrancy guards, G-Sync badge cache limit, long-idle respects live streams.   (2026-12-17)
;   FIX   Review round (fixes-1, 2026-12-17): HDR detection (24H2 uses the active mode only; pre-24H2 no longer treats 4:2:0 as HDR), DDC/CI handles always released,
;         PDH query closed on exit + 32-bit safe layout, tray drag below the last row, taskbar query skipped while Explorer hangs, DPI call guarded,
;         Peek cancelled on lock / unplug / primary change (no stale dims, no half-faded alpha saved), primary-monitor change and per-monitor HDR changes rebuild Settings,
;         import no longer lets the exit handler overwrite imported care stats, updater clean-up timer cancelled during an install, stale focus-app cleared,
;         daily stats streak reset at midnight, sound volume clamped, manual-dim wake grace enforced, Automation draft discarded on Cancel, game never swept as a helper,
;         status badge placement at high DPI, light-mode process picker, new trigger game auto-selected, list columns fit at >100% scaling, changelog box focusable.
;   NEW   Presets section in the tray menu: switch presets quickly without opening Settings.   (separate chat, date not recorded)
;   FIX   Secondary monitors that were dimmed / blacked out MANUALLY now wake on mouse movement.   (separate chat, date not recorded)
;   FIX   Cursor flashing and desktop icons not hiding during / after a blackout - see BUILD hide-fix-4 below.   (2026-11-26)
;   CHANGE Lower background disk / CPU use - see BUILD perf-1 below.   (2026-11-26)
;   FIX   Stutter while dragging / resizing windows - see BUILD smooth-1 and smooth-2 below.   (2026-11-28)
; [tab-anim] Tab switch glide slowed from 180 to 340 ms with ease-in-out and an 8 ms timer for smoother motion.
;   FIX   Typing now wakes dimmed monitors and counts as activity for the monitor holding the active window (kb-wake).   (2026-11-28)
;   FIX   Tab glide repaints only what moved (about 60 fps); Tray Menu Items table starts with nothing selected.   (2026-11-28)
;   NEW   Optional 'Support on Ko-fi' button in Help / About (set DONATE_URL near the top).   (2026-11-28)
;   FIX   Grey / white box flashing behind the Monitor tab sliders when dragged fast (slider-box-fix: system background erase is now skipped).   (2026-11-28)
;   FIX   Monitor 2+ dim / blackout / Gentle dim snapping instantly instead of fading over the Fade Speed (extra-fade-fix: each overlay now fades on its own clock).   (2026-11-28)
;   CHANGE Tray menu: new default order with dividers between groups (Presets / Pause / Auto dim, then the do-it-now actions, then pixel refresh).   (2026-11-28)
;   CHANGE Tray "Pause Automation" is now "Pause Dimming" with a submenu: 5 min / 15 min / 30 min / 1 hour (resumes by itself; "Resume dimming now" while paused).   (2026-11-28)
;   FIX   Tray menu colour now covers the left tick / icon column too (tray-draw: rows are drawn by the script; Tray_Menu_Custom_Draw := false turns it off). Not tested on a live Windows session when written.   (2026-11-28)
;   NEW   Live Status countdown ("Dims in 12 s"): the seconds turn red once 3 s or less are left (live-red-3: the number is its own text control, see ApplyLiveStatusLines).   (2026-11-28)
;   NEW   Self-Test: the Diagnostic Report (Ctrl+Alt+H) is now a window with a "Run Self-Test" button that checks modules, settings, monitors, dim overlays, desktop icons and cursor hiding and shows PASS / FAIL for each (self-test; see scripts\SelfTest.ahk).   (2026-11-29)
;   FIX   Never Dim apps no longer stop the idle desktop-icon / cursor hide (never-dim-hide, IdleEngine.ahk). Live Status now names the app that is keeping the screen awake (e.g. "Never dim: brave.exe (running)") instead of listing every window.   (2026-11-29)
;   FIX   Monitors 2+ never auto-dimmed (or showed the Gentle heads-up) while Monitor 1 was in a manual blackout (blackout-fix, IdleEngine.ahk: RunExtraAutoDim now also runs in the blackout branch).   (2026-11-30)
;   NEW   Live Status shows the icon of the app named in the "Now:" text (live-icon).   (2026-11-30)
;   CHANGE Live Status wording tidied for every monitor: shorter delay / state text, app shown without ".exe" and with its mode in brackets, one shared separator (live-tidy).   (2026-11-30)
;   CHANGE Live Status is now an aligned grid (Now / State on the left, Dims after / Dims in on the right) with muted labels; the countdown shows only while one runs; app paths are cached (live-grid).   (2026-11-30)
;   FIX   Gentle dim now also works while a competitive game is running minimized / on the desktop (gentle-game-fix, IdleEngine.ahk: it was skipped whenever the game process existed). Live Status shows "· gentle" after the delay when it is on, and "Gentle dim" as the state during the heads-up (live-gentle).   (2026-12-01)
;   NEW   Live Status text eases in with a short fade when it changes (live-fade, LIVE_FADE_MS; 0 turns it off); refresh slows to 300 ms while Settings is not the active window (LIVE_STATUS_BG_MS).   (2026-11-30)
;   FIX   Mouse-wheel scrolling now counts as activity: it resets the idle / dim timers and wakes dimmed monitors like a click does (wheel-wake: Wake.ahk wheel hotkeys, IdleEngine.ahk, Wake.ahk FastWakePoll). Browsers no longer dim while you only scroll.   (2026-12-01)
;   NEW   Yandex Browser (browser.exe, Chromium-based) is a recognised browser: the Browser tab / toolbar dimmer and browser detection now cover it (yandex-browser). A saved browser list gets the new built-in browsers added once (SettingsStore.ahk, BrowsersListVer).   (2026-12-01)
;   NEW   More recognised browsers (more-browsers): Chromium, Waterfox, LibreWolf, Zen, Arc, Thorium, Floorp, Pale Moon, SeaMonkey, Whale, DuckDuckGo, Maxthon, QQ Browser, UC Browser, 360 Browser.   (2026-12-01)
;   FIX   Browser tab monitor choice (All monitors / Monitor 2 / ...) now works: the browser toolbar dimmer only covers browsers on the chosen monitor(s) (browser-monitor-fix, BrowserDimmer.ahk: the saved choice was never checked).   (2026-12-01)
;   NEW   Tray icon and tooltip show the dim state: Active, Gentle dim, Dimmed, Paused, Never dim. Hover the icon for the live countdown to the next dim (tray-state; the countdown is only worked out while the pointer is on the icon).   (2026-12-01)
;   NEW   Screen share / live stream detection: while an app is capturing the screen (Discord Go Live, Teams, Zoom, OBS, ...) the screens stay awake. Live Status and the tray tooltip show e.g. "Never dim: Discord (screen share)". Checkbox in Never Dim Apps (share-never-dim; NeverDim.ahk CheckShare, WindowContext.ahk IsExcludedProcessRunning).   (2026-12-01)
; ------------------------------------------------------------------------------
; BUILD smooth-2   (2026-11-28)   Settings window stutters while it is dragged
;   FIX   Dragging the Settings window runs on the script's own thread, so every timer that fired during the drag delayed it.
;         New IsScriptWindowDrag() (this thread's GUI_INMOVESIZE flag) now makes these do nothing mid-drag: DesktopClickDeselectWatch,
;         CheckIdleActivity, CheckLongIdle, LongIdleWakeWatch, FastWakePoll, CursorHideGuard, SyncSettingsLiveRefreshTimer, and the
;         1 s excluded-process re-check in IsExcludedProcessRunning (keeps its last answer).
;   KNOWN-ISSUE  Timers inside scripts\*.ahk (Zone Dimming, TaskbarDimming, PanelZones, NeverDim, App Automation) were not part of
;         this review; if the drag still stutters they need the same one-line guard.
; ------------------------------------------------------------------------------
; BUILD smooth-1   (2026-11-28)   window drag stutter
;   FIX   The all-windows video scan (GetMoviePlayingMonitors: window loop + media-session / audio-session COM calls) could land
;         in the middle of a window drag and block the script thread. It is now skipped while a drag / resize is in progress
;         (new IsWindowDragActive helper) and its cache is 1.5 s (was 0.7 s).   (where: GetMoviePlayingMonitorsCached)
;   FIX   Browser toolbar dimmer: while the browser itself is being dragged / resized its overlay is hidden at once and the
;         50 ms UI Automation + popup scans are skipped; the 500 ms browser scan is paused during any drag.   (where: BrowserChromeTick)
;   FIX   Settings window pollers (hover tooltip 80 ms, status boxes 500 ms, HDR indicators 1.5 s) do nothing during a drag.
;   KNOWN-ISSUE  Not tested on a live Windows session when written. Browser dimmer overlay now un-dims for the length of a drag by design.
; ------------------------------------------------------------------------------
; BUILD perf-1   (2026-11-26)   less background work (disk writes, display-driver queries)
;   CHANGE Settings window no longer polls the display driver (HDR state, every 750 ms) while it is minimized or hidden.
;         That poll also wiped the 5 s HDR cache, so the idle loop re-queried the driver too.   [perf-1] (where: SyncLiveHdrIndicators)
;   CHANGE HDR state is re-read from Windows every 30 s (was 5 s). Display / HDR changes are still picked up at once through
;         the display-change message and through the script's own HDR toggles.   [perf-1] (where: IsPrimaryDisplayHdrEnabled)
;   CHANGE OLED-care stats are saved every 5 minutes (was 30 s) and on exit / reload. A crash can lose at most 5 min of stats.
;         [perf-1] (where: TickOledCare)
;   CHANGE Tray tooltip text is only set when it actually changes (was every second).   [perf-1] (where: UpdateTrayRefreshVisuals)
;   TODO  Not touched on purpose: the window scan that detects playing video (GetMoviePlayingMonitors, every 0.7 s) and the
;         desktop-icon rename check (IsDesktopHoldActive). They drive auto-dim, so they cannot be limited to Settings / tray.
;         Measure first (frametime capture with the script closed vs running), then throttle if needed.
; ------------------------------------------------------------------------------
; BUILD hide-fix-4   (2026-11-26)   cursor flash + desktop icons not hiding
;   FIX   Idle hide of the cursor and desktop icons never ran while Monitor 1 was in a MANUAL
;         blackout: CheckIdleActivity returned early in that branch. It now runs the hide logic there
;         too (unless automation is paused).                      (where: CheckIdleActivity)
;   FIX   CursorHideGuard judged "is the cursor still blank?" by reading bitmap pixels. If Windows keeps
;         the replaced cursor in another format, that test always failed and the guard re-applied the
;         blank cursors again and again (visible flicker). Now it compares cursor handles, logs every
;         re-apply, and after 3 tries backs off to one try per 10 s.   (where: HideSystemCursors, CursorHideGuard)
;   FIX   The Settings colour eyedropper ended with SPI_SETCURSORS, which put the real cursors back even
;         while they were meant to be hidden. It now re-blanks them at once, and the guard stands down
;         while the eyedropper is active.                          (where: SetEyedropperSystemCursor)
;   FIX   Cursor hide/show was only re-checked every 120 ms (every 1 s during competitive games), so the
;         pointer could show on a black screen. The 40 ms wake poll now re-checks too, and a busy flag
;         stops two timers overlapping a hide/restore.             (where: FastWakePoll, UpdateCursorVisibility)
;   CHANGE Hidden desktop icons are re-asserted every 100 ms (was 500 ms) and immediately after the
;         Settings window closes.                                  (where: ICON_ENFORCE_MS, CloseSettingsGui)
;   NEW   BUILD_ID constant, printed in the startup log and in Ctrl+Alt+H; diagnostics also show how
;         often the cursor guard had to re-apply.                  (where: section 1, ShowHideDiagnostics)
;   NEW   This @CHANGELOG block.
;   KNOWN-ISSUE  Not tested on a live Windows session when written. If the flash or the icons come back,
;         turn on Debug_Log_Enabled and press Ctrl+Alt+H WHILE it is happening; send both to the next chat.
;   KNOWN-ISSUE  scripts\App Automation.ahk and scripts\Updater.ahk were not part of this review.
;
; BUILD hide-fix-3   (date not recorded; reconstructed from code comments)
;   NEW   Ctrl+Alt+H hide diagnostics.            NEW  CursorHideGuard (re-blank cursors if Windows restores them).
;   FIX   Stale rename / context-menu "hold" no longer keeps icons visible after 30 s idle.
;   CHANGE Typing no longer brings the hidden cursor back (only real mouse movement / clicks do).
;   FIX   Help cursor (32651) added to the list of cursors that get blanked.
; ------------------------------------------------------------------------------

; ##############################################################################
; ##                                                                          ##
; ##                  PART 1: USER SETTINGS (EDIT HERE)                       ##
; ##                                                                          ##
; ##  - Every adjustable setting is grouped below by monitor and feature.     ##
; ##  - After editing, save this file and click "Reload Script" in the tray.  ##
; ##  - Changes made in the Settings window also update these lines.          ##
; ##                                                                          ##
; ##############################################################################

; ==============================================================================
; [1] MONITOR 1 (PRIMARY DISPLAY) & INTERFACE
; ==============================================================================
Primary_Auto_Enabled          := false        ; [true / false] Enable automatic Monitor 1 idle dim / blackout
OLED_HDR_SDR_Mode_Enabled     := true        ; [true / false] true = Separate HDR & SDR profiles, false = Unified profile
Active_HDR_Mode               := false        ; [true / false] Tracks / sets Monitor 1 HDR vs SDR display output state
Comp_Game_Auto_SDR_Enabled    := false        ; [true / false] Switch Monitor 1 to SDR when a competitive game starts
Primary_Dim_Percent           := 100        ; [Percent 0-100] SDR / Unified dim level (100 = pure #000000 blackout, 0 = off)
Primary_HDR_Dim_Percent       := 100        ; [Percent 0-100] HDR dim level (100 = pure #000000 blackout, 0 = off)
Primary_Fade_Ms               := 757        ; [Milliseconds] Smooth fade speed for Monitor 1 (0 = instant)

; --- Display Care, Sounds, Theme & Debug Log ---
UI_Dark_Mode                  := true        ; [true / false] true = Dark Mode, false = Light Mode
Debug_Log_Enabled             := false        ; [true / false] Default OFF; write live state/context/HDR/dim telemetry to log file
Debug_Log_Path                := ""        ; [File path] Custom log file path (blank = logs\debug.log next to the app)
Sound_Volume_Step             := 1        ; 0, 1, 2, 3 (4 click positions total)
UI_Custom_Color               := ""        ; [Blank or RRGGBB hex] Custom background color for the menu / Settings UI (blank = plain Dark or Light mode)
UI_Accent_Mode                := "custom"        ; ["windows" / "custom"] windows = follow the Windows accent color
UI_Backdrop                   := "none"        ; ["none" / "mica" / "micaalt" / "acrylic"] Windows 11 (22H2+) window material for the menu / Settings UI. While it is on, the window background comes from the material and the custom background color is not used.
UI_Accent_Color               := "00C4C4"        ; [RRGGBB hex] used when UI_Accent_Mode is "custom"
OLED_Refresh_Reminder_Enabled := false        ; [true / false] Optional toggle for manual OSD pixel refresh reminders
OLED_Refresh_Reminder_Days    := 7        ; [Days] Days part of reminder interval
OLED_Refresh_Reminder_Hours   := 0        ; [Hours] Hours part of reminder interval
OLED_Refresh_Reminder_Minutes := 0        ; [Minutes 0-59] Minutes part of reminder interval
OLED_Refresh_Popup_Monitor    := 2        ; [Monitor 1-5] Target monitor for pixel refresh popup (defaults to main monitor)
OLED_Refresh_Alert_Style      := "Popup"        ; ["Popup" / "Notification"] Alert mode for pixel refresh reminder
OLED_Refresh_Popup_Sound      := "Calm Rise"        ; ["None" / "Soft Chime" / "Gentle Bell" / "Glass Drop" / "Calm Rise" / "Calm Fall" / "Windows Default" / "Windows Notify" / "Windows Ding"] Sound for the Popup alert

Dim_Sound_Enabled             := false        ; [true / false] Play a sound when a monitor dims or blacks out
Wake_Sound_Enabled            := false        ; [true / false] Play a sound when a monitor wakes
Dim_Sound_Name                := "Gentle Bell"        ; [Sound name, same list as above] Sound played on dim / blackout
Wake_Sound_Name               := "Calm Rise"        ; [Sound name, same list as above] Sound played on wake
; --- Monitor 1 SDR / Unified Idle Delays ---
Primary_SDR_Desktop_Sec       := 25        ; [Seconds] Monitor 1 idle delay on Desktop
Primary_SDR_Normal_Sec        := 35        ; [Seconds] Monitor 1 idle delay in Standard Games
Primary_SDR_Comp_Sec          := 90        ; [Seconds] Monitor 1 idle delay in Competitive Games
Primary_SDR_Paused_Sec        := 10        ; [Seconds] Monitor 1 idle delay when a Video is PAUSED

; --- Monitor 1 HDR Idle Delays (Used when Separate HDR & SDR Profiles is ON and in HDR) ---
Primary_HDR_Desktop_Sec       := 15        ; [Seconds] Monitor 1 idle delay on Desktop in HDR
Primary_HDR_Normal_Sec        := 23        ; [Seconds] Monitor 1 idle delay in Standard Games in HDR
Primary_HDR_Comp_Sec          := 23        ; [Seconds] Monitor 1 idle delay in Competitive Games in HDR
Primary_HDR_Paused_Sec        := 10        ; [Seconds] Monitor 1 idle delay when a Video is PAUSED in HDR

; ==============================================================================
; [2] ADDITIONAL MONITORS (PER-MONITOR DELAYS, DIM LEVELS & HDR PROFILES)
; ==============================================================================
; --- Monitor 2 ---
Extra_Auto_Enabled            := false        ; [true / false] Enable automatic idle dim / blackout on Monitor 2
Extra_HDR_SDR_Mode_Enabled    := false        ; [true / false] true = Separate HDR & SDR profiles (when HDR supported), false = Unified
Extra_Comp_Game_Auto_SDR      := false        ; [true / false] Switch Monitor 2 to SDR when a competitive game starts
Extra_Dim_Percent             := 73        ; [Percent 0-100] Monitor 2 SDR / Unified dim level (100 = pure #000000 blackout)
Extra_HDR_Dim_Percent         := 73        ; [Percent 0-100] Monitor 2 HDR dim level (100 = pure #000000 blackout)
Extra_Fade_Ms                 := 653        ; [Milliseconds] Smooth fade speed for Monitor 2 (0 = instant)
Extra_SDR_Desktop_Sec         := 20        ; [Seconds] Monitor 2 SDR idle delay on Desktop
Extra_SDR_Normal_Sec          := 15        ; [Seconds] Monitor 2 SDR idle delay in Standard Games
Extra_SDR_Comp_Sec            := 8        ; [Seconds] Monitor 2 SDR idle delay in Competitive Games
Extra_SDR_Paused_Sec          := 10        ; [Seconds] Monitor 2 SDR idle delay when a Video is PAUSED
Extra_HDR_Desktop_Sec         := 15        ; [Seconds] Monitor 2 HDR idle delay on Desktop in HDR
Extra_HDR_Normal_Sec          := 5        ; [Seconds] Monitor 2 HDR idle delay in Standard Games in HDR
Extra_HDR_Comp_Sec            := 5        ; [Seconds] Monitor 2 HDR idle delay in Competitive Games in HDR
Extra_HDR_Paused_Sec          := 10        ; [Seconds] Monitor 2 HDR idle delay when a Video is PAUSED in HDR
Extra_Game_Carryover_Enabled  := true        ; [true / false] true = Monitors 2-5 use their Game delays while a game runs on ANOTHER monitor (their Live Status says so); false = every monitor only uses its own window

; --- Monitor 3 ---
Mon3_Auto_Enabled             := false
Mon3_HDR_SDR_Mode_Enabled     := false
Mon3_Comp_Game_Auto_SDR       := false
Mon3_Dim_Percent              := 73
Mon3_HDR_Dim_Percent          := 73
Mon3_Fade_Ms                  := 300
Mon3_SDR_Desktop_Sec          := 15
Mon3_SDR_Normal_Sec           := 5
Mon3_SDR_Comp_Sec             := 5
Mon3_SDR_Paused_Sec           := 10
Mon3_HDR_Desktop_Sec          := 15
Mon3_HDR_Normal_Sec           := 5
Mon3_HDR_Comp_Sec             := 5
Mon3_HDR_Paused_Sec           := 10

; --- Monitor 4 ---
Mon4_Auto_Enabled             := false
Mon4_HDR_SDR_Mode_Enabled     := false
Mon4_Comp_Game_Auto_SDR       := false
Mon4_Dim_Percent              := 73
Mon4_HDR_Dim_Percent          := 73
Mon4_Fade_Ms                  := 300
Mon4_SDR_Desktop_Sec          := 15
Mon4_SDR_Normal_Sec           := 5
Mon4_SDR_Comp_Sec             := 5
Mon4_SDR_Paused_Sec           := 10
Mon4_HDR_Desktop_Sec          := 15
Mon4_HDR_Normal_Sec           := 5
Mon4_HDR_Comp_Sec             := 5
Mon4_HDR_Paused_Sec           := 10

; --- Monitor 5 ---
Mon5_Auto_Enabled             := false
Mon5_HDR_SDR_Mode_Enabled     := false
Mon5_Comp_Game_Auto_SDR       := false
Mon5_Dim_Percent              := 73
Mon5_HDR_Dim_Percent          := 73
Mon5_Fade_Ms                  := 300
Mon5_SDR_Desktop_Sec          := 15
Mon5_SDR_Normal_Sec           := 5
Mon5_SDR_Comp_Sec             := 5
Mon5_SDR_Paused_Sec           := 10
Mon5_HDR_Desktop_Sec          := 15
Mon5_HDR_Normal_Sec           := 5
Mon5_HDR_Comp_Sec             := 5
Mon5_HDR_Paused_Sec           := 10

; ==============================================================================
; [3] DESKTOP ICONS, CURSOR & STARTUP
; ==============================================================================
Desktop_Hide_Enabled          := false        ; [true / false] Hide desktop icons on idle
Cursor_Hide_Enabled           := false        ; [true / false] Hide the mouse cursor on idle
Desktop_Idle_Sec              := 3        ; [Seconds] Idle delay before hiding cursor & fading desktop icons
Icon_Fade_Ms                  := 892        ; [Milliseconds] Smooth fade speed for desktop icons (0 = instant)
Start_With_Windows            := false        ; [true / false] Launch automatically when signing in to Windows
Start_Minimized               := false        ; [true / false] Start silently in the system tray without opening Settings
Hide_Tray_Icon                := false        ; [true / false] Hide the tray icon. Open Settings with its hotkey (default Left Ctrl+Left Alt+S) instead

; ==============================================================================
; [4] COMPETITIVE GAMES & NEVER-DIM EXCLUSIONS LIST
; ==============================================================================
Comp_Games_List               := "RainbowSix.exe"        ; [Comma-separated .exe names]
Excluded_Processes_List       := ""        ; [Comma-separated .exe names] Pause auto-dim/blackout while any listed process is running

; ==============================================================================
; [5] TRAY MENU ORDER & VISIBILITY (Settings & Exit are fixed; IDs: pause, auto_dim, hdr_toggle, hdr_sdr, refresh, blackout, sec_dim, desk_hide, presets, edit, reload)
; ==============================================================================
Tray_Menu_Config              := "presets:1,pause:1,auto_dim:1,blackout:1,sec_dim:1,desk_hide:1,hdr_toggle:1,hdr_sdr:0,refresh:1"        ; [Ordered comma-separated item:enabled(1/0)]
Tray_Menu_Custom_Draw         := true        ; [true / false] true = the tray menu is drawn by the script so the custom colour also covers the left tick / icon column (only with a custom colour set). Set false if the menu ever looks wrong

; ==============================================================================
; [6] PER-MONITOR HOTKEYS (BLANK = DISABLED; RESPECTS EACH MONITOR'S DIM LEVEL)
; ==============================================================================
Mon1_Hotkey                   := "Insert"        ; [AHK Hotkey] Toggle Dim / Blackout on Monitor 1
Mon2_Hotkey                   := "PgUp"        ; [AHK Hotkey] Toggle Dim / Blackout on Monitor 2
Mon3_Hotkey                   := ""        ; [AHK Hotkey] Toggle Dim / Blackout on Monitor 3
Mon4_Hotkey                   := ""        ; [AHK Hotkey] Toggle Dim / Blackout on Monitor 4
Mon5_Hotkey                   := ""        ; [AHK Hotkey] Toggle Dim / Blackout on Monitor 5
Util_CursorRestore_Hotkey     := ""        ; [AHK Hotkey] Custom Restore Cursor shortcut (blank = Left Ctrl+Left Alt+C)
Util_Diagnostics_Hotkey       := ""        ; [AHK Hotkey] Custom Diagnostic Report shortcut (blank = Left Ctrl+Left Alt+H)
Util_DevReload_Hotkey         := ""        ; [AHK Hotkey] Custom Reload Script shortcut (blank = Left Ctrl+Left Alt+R)
Util_Peek_Hotkey              := ""        ; [AHK Hotkey] Peek: HOLD to undim every screen, release to dim again at once (blank = off)
Util_ToggleAll_Hotkey         := ""        ; [AHK Hotkey] Toggle Dim / Blackout on ALL monitors with one key (blank = off)
Util_OpenSettings_Hotkey      := ""        ; [AHK Hotkey] Custom Open Settings shortcut (blank = Left Ctrl+Left Alt+S). Works while the tray icon is hidden
UtilityHkCtrls                := Map()

; ==============================================================================
; [6b] LONG-IDLE DISPLAY OFF, ADMIN & PRESETS (managed on the Presets tab)
; ==============================================================================
; These are saved by the Presets tab into <script>.presets.ini, which overrides these defaults at startup.
Taskbar_AutoHide_Enabled      := false
LongIdle_Off_Enabled          := false
LongIdle_Off_Min              := 10
LongIdle_Off_Monitors         := "all"        ; "all" or a comma list of monitor numbers (for example 1,3) that the long-idle display-off applies to
longIdleDdcOff                := Map()        ; monitors this script switched off through DDC/CI (monitor number -> failed wake attempts)
longIdleOffTick               := 0
Run_As_Admin                  := false
Presets                       := []
presetActiveIdx               := 0
presetCacheTick               := 0
presetPinned                  := ""        ; preset switched on by hand from the Presets tab (session only)
TrayPresetsMenu               := Menu()    ; Presets submenu of the tray menu
TrayHideMenu                  := Menu()    ; Hide Cursor / Desktop Icons submenu of the tray menu
TrayPauseMenu                 := Menu()    ; Pause Dimming submenu of the tray menu (5 min / 15 min / 30 min / 1 hour)
pauseResumeAtTick             := 0         ; A_TickCount when a timed pause ends itself (0 = no timed pause running)
TrayOdTexts                   := []        ; text / kind of every tray menu row the script draws itself (see TrayOdDraw)
presetFgExe                   := ""        ; last known focused program, used by focus-only presets
originalTaskbarAutoHide       := ""
taskbarChangedByScript        := false
PresetsIniPath                := ""

; ==============================================================================
; [6c] BROWSER TABS & TOOLBAR DIMMER (managed on the Browser tab, saved in the presets ini)
; ==============================================================================
Browser_Dim_Enabled           := false
Browser_Dim_Percent           := 100        ; 0-100 (100 = pure black)
Browser_Dim_Delay_Sec         := 4
Browser_Dim_VideoOnly         := false
Browser_Dim_FallbackH         := 90         ; no longer used: the fallback height box is built and saved by Zone Dimming (shown on the top row of the Browser tab)
BrowserOverlays               := Map()
BrowserPreviewUntil           := 0
BrowserPreviewPct             := 100
BrowserPreviewH               := 90
BrowserScanTick               := 0
Browser_Dim_UseUIA            := false      ; true = ask Windows UI Automation which control has focus. Can lag / freeze the browser - leave OFF
BrowserUi                     := ""         ; controls of the Browser tab while Settings is open

; ==============================================================================
; [7] RECOGNIZED VIDEO PLAYERS & BROWSERS (editable on the General tab; blank = built-in list)
; ==============================================================================
Media_Players_List            := "mpc-hc64.exe, mpc-hc.exe, mpc-be64.exe, mpc-be.exe, stremio.exe, vlc.exe, mpv.exe, potplayermini64.exe, potplayermini.exe, kodi.exe, plex.exe, plexhtpc.exe, ApplicationFrameHost.exe"        ; [Comma-separated .exe names] Video players (blank = built-in list below)
Browsers_List                 := "chrome.exe, msedge.exe, firefox.exe, brave.exe, opera.exe, vivaldi.exe, browser.exe, chromium.exe, waterfox.exe, librewolf.exe, zen.exe, arc.exe, thorium.exe, floorp.exe, palemoon.exe, seamonkey.exe, whale.exe, duckduckgo.exe, maxthon.exe, qqbrowser.exe, ucbrowser.exe, 360chrome.exe"        ; [Comma-separated .exe names] Browsers (blank = built-in list below)

Media_Player_Processes := [
    "mpc-hc64.exe", "mpc-hc.exe", "mpc-be64.exe", "mpc-be.exe",
    "stremio.exe", "vlc.exe", "mpv.exe",
    "potplayermini64.exe", "potplayermini.exe",
    "kodi.exe", "plex.exe", "plexhtpc.exe", "ApplicationFrameHost.exe"
]

Browser_Processes := [
    "chrome.exe", "msedge.exe", "firefox.exe", "brave.exe", "opera.exe", "vivaldi.exe", "browser.exe",    ; browser.exe = Yandex Browser
    "chromium.exe", "waterfox.exe", "librewolf.exe", "zen.exe", "arc.exe", "thorium.exe", "floorp.exe", "palemoon.exe", "seamonkey.exe", "whale.exe", "duckduckgo.exe", "maxthon.exe", "qqbrowser.exe", "ucbrowser.exe", "360chrome.exe"
]

; Built-in lists kept aside so a blank box on the General tab can always fall back to them
Default_Media_Player_Processes := Media_Player_Processes.Clone()
Default_Browser_Processes      := Browser_Processes.Clone()

; ##############################################################################
; ##                                                                          ##
; ##            PART 2: INTERNAL SCRIPT ENGINE (NO NEED TO EDIT)              ##
; ##                                                                          ##
; ##############################################################################

; ==============================================================================
; 1. CONSTANTS & DERIVED RUNTIME VALUES
; ==============================================================================
APP_VERSION           := "2.4.2"
BUILD_ID              := "fixes-2"   ; dev build name, keep in step with the newest @CHANGELOG entry
MAX_MONITORS          := 8
ExtraDynamicMonCfg    := Map()

; ---- Folder layout: everything the app creates lives in one of these folders next to the exe / script ----
;   config\    settings.ini, presets, OLED-care stats
;   logs\      errors.log, debug log
;   backups\   manual backups; backups\auto\ holds the script copies made on every save
;   updates\   temporary staging area used by the updater
ConfigDir             := A_ScriptDir "\config"
LogsDir               := A_ScriptDir "\logs"
BackupsDir            := A_ScriptDir "\backups"
UpdatesDir            := A_ScriptDir "\updates"
IniPath               := ConfigDir "\settings.ini"

InitAppDirectoriesAndAssets()
LoadSettingsFromIni()

TaskbarDimming.Init()

ZoneDimming.Init(
    BrowserLivePreview,
    BrowserChromeApplySettings,
    (monIdx) => (monIdx = MonitorGetPrimary() ? Primary_Auto_Enabled : !!GetExtraMonSetting(monIdx, "Auto"))
)

PanelZones.Init(MarkSettingsDirty)

if !IsSet(RING_LOG_MAX) {
    RING_LOG_MAX := 50
}
if !IsSet(RingLogBuffer) {
    RingLogBuffer := []
}
ScriptBasePath        := ConfigDir "\OLED Engine"
ErrorLogPath          := LogsDir "\errors.log"
CareStateIniPath      := ScriptBasePath . ".oledcare.ini"
DefaultDebugLogPath   := LogsDir "\debug.log"
StartupRegKey         := "HKCU\Software\Microsoft\Windows\CurrentVersion\Run"
StartupRegValueName   := "OLEDEngine"

Primary_Dim_Alpha     := Round(Max(0, Min(100, Primary_Dim_Percent)) * 2.55)
Primary_HDR_Dim_Alpha := Round(Max(0, Min(100, Primary_HDR_Dim_Percent)) * 2.55)
Extra_Dim_Alpha       := Round(Max(0, Min(100, Extra_Dim_Percent)) * 2.55)
Extra_HDR_Dim_Alpha   := Round(Max(0, Min(100, Extra_HDR_Dim_Percent)) * 2.55)
Comp_Game_Processes   := []
Excluded_Processes    := []
Never_Dim_On_Share    := true    ; [share-never-dim] an app that is sharing the screen / live streaming counts as a Never Dim app (checkbox in Never Dim Apps, saved to settings.ini)
try Never_Dim_On_Share := (IniRead(IniPath, "NeverDim", "OnShare", "1") != "0")
Share_Fullscreen_Apps := "discord.exe, discordptb.exe, discordcanary.exe, vesktop.exe, root.exe, teams.exe, ms-teams.exe, zoom.exe, ciscocollabhost.exe, slack.exe, skype.exe, obs64.exe, parsec.exe, anydesk.exe, teamviewer.exe"    ; [share-fullscreen] while one of these is FULLSCREEN the screens stay awake (needs the Never dim during screen share checkbox); add your own .exe names, comma separated
TrayMenuItems         := []
RegisteredHotkeysList := []
MANUAL_WAKE_GRACE_MS  := 750     ; Post-toggle grace window before a manual dim can be woken by activity
MONITOR_HOTKEY_QUIET_MS := 1000  ; After a Monitor dim / wake hotkey, its own key presses must not wake the other monitors
lastMonitorHotkeyTick := 0
MANUAL_WAKE_MOVE_PX   := 8       ; Cursor travel (px) from the toggle anchor that counts as interaction
PRIMARY_POSTDIM_MS    := 150     ; Settle window after Monitor 1 auto-dims before it may wake again
PRIMARY_REDIM_MS      := 1500    ; Minimum time after a wake before Monitor 1 may auto-dim again (stops dim/wake bouncing)
WAKE_FADE_MS          := 120     ; [wake-fast] Waking fades back in at most this long (dimming keeps the slower Fade Speed you set)
DONATE_URL            := "https://ko-fi.com/dxrksin"    ; [donate] Ko-fi page opened by the Support button in Help / About (change to your own page)
BUGREPORT_URL         := "https://github.com/dxrksin/OLED-Engine/issues/new/choose"    ; [bugs] GitHub issues page opened by the Report a Bug button in Help / About
FEATUREREQ_URL        := "https://github.com/dxrksin/OLED-Engine/issues/new/choose"    ; [features] same issue template picker as the bug button; the Submit a Feature button in Help / About opens it (pick "Feature request" there)
GENTLE_LEAD_MS        := 4000    ; [gentle] How long before a full auto-dim the Gentle pre-dim starts (never more than half the idle delay)
GENTLE_LEVEL          := 0.45    ; [gentle] The pre-dim drops to this share of the monitor's dim level
DISPLAY_SETTLE_MS     := 1500    ; Settle window after a display / HDR topology change
ICON_ENFORCE_MS       := 100     ; How often hidden desktop icons get re-asserted if Explorer shows them again [hide-fix-4: was 500]

                                 ; Wake hooks (must exist before anything calls SyncWakeHooks during startup)
wakeHookInitX         := 0
wakeHookInitY         := 0


ParseCompGamesList()
ParseExcludedProcessesList()
ParseMediaBrowserLists()
ParseTrayMenuConfig()
SyncStartupRegistry(Start_With_Windows)
OLED_Refresh_Popup_Sound := NormalizeSoundName(OLED_Refresh_Popup_Sound)    ; old names (Chime, Ding...) map to the new gentle sounds
Dim_Sound_Name           := NormalizeSoundName(Dim_Sound_Name)
Wake_Sound_Name          := NormalizeSoundName(Wake_Sound_Name)

; ==============================================================================
; 2. RUNTIME STATE, CARE, STATS, OVERLAYS & TIMERS
; ==============================================================================
isAutomationPaused                 := false
isPeekActive                       := false    ; [peek] true while the Peek key is held
peekSavedPrimary                   := 0        ; [peek] Monitor 1 overlay target before the peek
peekSavedExtra                     := 0        ; [peek] Monitor 2-5 overlay target before the peek
isSessionLocked                    := false
scriptStartTick                    := A_TickCount
lastDebugStateSig                  := ""

isManualBlackoutOn                 := false
isManualPrimaryDimOn               := false
isAutoPrimaryDimmed                := false
isTestingPrimaryDim                := false
currentPrimaryAlpha                := 0
targetPrimaryAlpha                 := 0
primaryFadeActive                  := false
primaryFadeFrom                    := 0
primaryFadeStartTick               := 0
primaryFadeMs                      := 1
primaryLastWakeTick                := 0
primaryLastWakeWhy                 := ""
primaryDimLogTick                  := 0
primaryPreDimAlpha                 := 0        ; [gentle] alpha of Monitor 1's pre-dim while it is showing (0 = none)

oledActiveMsSinceRefresh           := 0
primaryDimmedMs                    := 0
primaryUndimmedMs                  := 0
secondaryDimmedMs                  := 0
secondaryUndimmedMs                := 0
primaryWakeCount                   := 0
secondaryWakeCount                 := 0
primaryDimBlackoutTriggers         := 0
secondaryDimBlackoutTriggers       := 0
wasPrimaryDimOrBlackoutStat        := false
wasSecondaryDimStat                := false
lastOledCareTick                   := A_TickCount
lastRefreshPromptTick              := 0
pendingRefreshReminder             := false
RefreshPromptGui                   := ""

isCursorIdleHidden                 := false
areCursorsHidden                   := false
blankCursorHandles                 := Map()          ; [hide-fix-4] cursor id -> handle Windows reported right after we blanked it (CursorHideGuard compares against it)
eyedropperCursorActive             := false          ; [hide-fix-4] true while the Settings colour eyedropper owns the system cursors
cursorGuardReapplyCount            := 0
desktopLvHwndCache                 := 0              ; [hide-fix-5] last desktop list view handle found (used by the WinEvent hook)
iconWinEventHook                   := 0              ; [hide-fix-5]
iconWinEventCb                     := 0              ; [hide-fix-5]
lastIconAlphaMismatchTick          := 0              ; [hide-fix-5]              ; [hide-fix-4] how many times CursorHideGuard had to re-blank the cursors (shown in Ctrl+Alt+H)

areDesktopIconsHidden              := false
currentIconAlpha                   := 255
CursorHideChkCtrl                  := ""
targetIconAlpha                    := 255
activeIconFadeStep                 := 15

isAutoExtraDimmed                  := false
isManualExtraDimOn                 := false
isTestingExtraDim                  := false
manualExtraStartTick               := 0
currentExtraAlpha                  := 0
targetExtraAlpha                   := 0
manualExtraMonSet                  := Map()
extraMonDimmedSet                  := Map()
extraMonPreDimSet                  := Map()    ; [gentle] other monitors currently showing their pre-dim
extraMonLastActiveTick             := Map()

manualPrimaryStartTick             := 0
manualExtraMonStartTick            := Map()
manualExtraMonAnchorPt             := Map()
primaryAutoDimTick                 := 0
lastDisplayChangeTick              := 0
lastPrimaryRealInputTick           := 0
lastCursorInputTick                := A_TickCount
lastCursorMoveTick                 := A_TickCount    ; last REAL mouse move / click (drives the cursor-hide timer; typing and background input do not count)
cursorAnchorX                      := -99999
cursorAnchorY                      := -99999
lastIconEnforceTick                := 0
primaryFadeTimerFn                 := StepPrimaryOverlayFade
iconFadeTimerFn                    := StepDesktopIconFade
extraFadeTimerFn                   := ""
extraFadeProgress                  := 1.0
CareTabIdx                         := 0
manualPrimaryAnchorX                    := -99999
manualPrimaryAnchorY                    := -99999

lastPrimaryActiveTick              := A_TickCount
lastDesktopIconActiveTick          := A_TickCount
lastExtraActiveTick                := A_TickCount
wasOnExtraMonitor                  := false
prevTimeIdle                       := A_TimeIdle
prevLButtonDown                    := false
lastWheelTick                      := 0    ; [wheel-wake] A_TickCount of the last physical mouse-wheel tick (set by the wheel hotkeys in Wake.ahk)
prevRButtonDown                    := false
lastMouseX                         := -99999
lastMouseY                         := -99999

cachedDisplayTopo                  := ""
lastDisplayTopoTick                := 0
cachedHdrState                     := QueryWindowsPrimaryHdrState()
Active_HDR_Mode                    := cachedHdrState
lastHdrCheckTick                   := A_TickCount
isTogglingHdr                      := false
switchedToSdrForCompGame           := false
wasCompGameForDebug                := false
DebugLogChkCtrl                    := ""
cachedCompRunning                  := false
lastCompCheckTick                  := 0
cachedExcludedRunning              := false
lastExcludedCheckTick              := 0
lastConnectedMonitorCount          := GetDetectedMonitorCount()
lastPrimaryMonitorIdx              := MonitorGetPrimary()

ExtraDimmerGuis                    := []
SettingsGui                        := ""
SettingsTabsCtrl                   := ""
SectionBoxTitles                   := Map()
SettingsTabDefaultBanner           := Map()
SettingsTabTipMap                  := Map()
SettingsApplyBtn                   := ""
SettingsHintCtrl                   := ""
SettingsLastBannerText             := ""
SettingsActiveTab                  := 1
ReleaseNotesGui                    := ""
HdrSwitchMap                       := Map()
CareUiRefs                         := Map()
StatsPromptGui                     := ""
StatsTimerActive                   := false
StatsTabRefs                        := ""       ; Settings > Stats tab labels refreshed by StatsTabLiveTick (live while that tab is on screen)

HoverTipMap                        := Map()
GroupTitleTips                     := []
LiveStatusRefs                     := []        ; Live Status boxes on the Monitor tabs (refreshed once a second while Settings is open)
LiveFadeMap                         := Map()     ; hwnd of a Live Status text that is fading in -> its current visibility 0..1 (read by OnCtlColor)
LiveFadeStart                       := Map()     ; hwnd -> tick the fade started
LiveMutedMap                        := Map()     ; hwnd of a Live Status label -> true (painted muted by OnCtlColor)
LiveCountdownRedMap                := Map()     ; hwnd of a Live Status countdown ("12 s") -> true while it is 3 s or less (painted red by OnCtlColor)
lastHoveredKey                     := ""
dragTraySourceRow                  := 0
dragTrayHighlightRow               := 0
isDraggingTrayRow                  := false
trayListViewCtrl                   := ""
trayDraftRef                       := []
trayRefreshFn                      := ""

ThemeBgRgb                         := 0
ThemeSurfaceRgb                    := 0
ThemeTextRgb                       := 0xFFFFFF
ThemeMutedRgb                      := 0xB0B0B0
ThemeDisabledRgb                   := 0x777777
ThemeBorderRgb                     := 0x555555
ThemeAccentRgb                     := ""
; --- Look & feel switches for the Settings window (set any to false to go back to the old look) ---
SectionTitleHwnds                  := Map()
UI_Modern_Look                     := true     ; EXPERIMENT: calmer colors, borderless pill tabs, accent headings (false = old look)
UI_Flat_Tabs                       := true     ; true = no square frame around the tab pages (matches the rounded tabs)
UI_Soft_Look                       := true     ; true = softer, thinner outlines on tabs and group boxes
UI_Smooth_Paint                    := false    ; true = double-buffered window painting. Known to hide / flicker the tab contents, keep OFF
ThemeRebuilding                    := false
ColorDialogOpen                    := false
ThemeBackdropActive                := false    ; true while Mica / Mica Alt / Acrylic is applied (window background paints black = see-through)
ThemeReapplyPending                := false
; Safe start: hold Shift while launching, or run with /safe, to force the plain window style (no Mica / Acrylic)
safeStart := GetKeyState("Shift", "P")
for arg in A_Args {
    if (arg = "/safe" || arg = "--safe")
        safeStart := true
}
if safeStart
    UI_Backdrop := "none"
RefreshThemeColors()                ; builds the Dark / Light / custom-color palette used by every window

currentTrayBadgeState              := -1
trayHoverActive                    := false    ; [tray-state] the pointer is on the tray icon (set by the hover message, cleared by TrayStateWatch)
trayHoverTick                      := 0
trayTipStale                       := false    ; [tray-state] the shell shows a hover tooltip that SetTrayTip's cache does not know about
currentTrayDimState                := -1    ; [tray-state] 0 Active, 1 Gentle dim, 2 Dimmed, 3 Paused, 4 Never dim
hActiveTrayIcon                    := 0
hMenuAlertIcon                     := 0
hMinimalMonitorIcon                := CreateMinimalistMonitorIcon(0)

if hMinimalMonitorIcon {
    try TraySetIcon("HICON:*" hMinimalMonitorIcon)
}

LoadOledCareState()
ResetAllIdleTimers()

RestoreDesktopIconsImmediate()
RestoreSystemCursors()

initPt := Buffer(8, 0)
if DllCall("GetCursorPos", "Ptr", initPt.Ptr) {
    lastMouseX        := NumGet(initPt, 0, "Int")
    lastMouseY        := NumGet(initPt, 4, "Int")
    wasOnExtraMonitor := IsPointOnExtraMonitor(lastMouseX, lastMouseY)
}

PrimaryOverlayGui := Gui("-Caption +AlwaysOnTop +ToolWindow -DPIScale +E0x20 +E0x80000 +E0x08000000", "")
PrimaryOverlayGui.BackColor := "000000"

RegisterSessionLockHook()

OnError(OnScriptRuntimeError)
OnMessage(0x007E, OnDisplayOrPowerChange)
OnMessage(0x0218, OnDisplayOrPowerChange)
displaysOff := false
try RegisterDisplayPowerHook()
OnMessage(0x02B1, OnSessionChangeMsg)
OnMessage(DllCall("RegisterWindowMessage", "Str", "TaskbarCreated", "UInt"), OnTaskbarCreated)
OnMessage(0x0138, OnCtlColor)           ; WM_CTLCOLORSTATIC
OnMessage(0x0133, OnCtlColor)           ; WM_CTLCOLOREDIT
OnMessage(0x0134, OnCtlColor)           ; WM_CTLCOLORLISTBOX
OnMessage(0x0135, OnCtlColor)           ; WM_CTLCOLORBTN
OnMessage(0x0200, OnMouseMoveMsg)       ; WM_MOUSEMOVE
OnMessage(0x002C, TrayOdMeasure)           ; WM_MEASUREITEM  (tray menu rows drawn by the script, see "TRAY MENU: CUSTOM DRAWING")
OnMessage(0x002B, TrayOdDraw)              ; WM_DRAWITEM
OnMessage(0x0404, OnTrayIconMsg)        ; tray icon clicks (refreshes the Presets submenu right before the menu opens)
OnMessage(0x0232, OnSettingsExitSizeMove)   ; WM_EXITSIZEMOVE: re-apply the backdrop after the Settings window moved to another monitor
OnMessage(0x0231, OnSettingsEnterSizeMove)  ; WM_ENTERSIZEMOVE: remember the Settings window is being dragged (backdrop swap waits for the drop)
OnMessage(0x02E0, OnSettingsDpiChanged)     ; WM_DPICHANGED: the window landed on a monitor with another scale
OnMessage(0x0047, OnSettingsPosChanged)     ; WM_WINDOWPOSCHANGED: switch the Settings window style mid-drag when it reaches another monitor
OnMessage(0x0202, OnLeftButtonUp)
OnMessage(0x0215, OnTrayCaptureLost)     ; WM_CAPTURECHANGED
OnMessage(0x0115, OnSettingsVScroll)     ; WM_VSCROLL
OnMessage(0x020A, OnSettingsWheel)       ; WM_MOUSEWHEEL
OnMessage(0x002B, OnTabDrawItem)        ; WM_DRAWITEM (rounded pill tabs)
OnMessage(0x001A, OnSettingChangeMsg)   ; [hide-fix-5] WM_SETTINGCHANGE (SPI_SETCURSORS from other programs)
OnMessage(0x031A, OnSettingChangeMsg)   ; [hide-fix-5] WM_THEMECHANGED
StartDesktopIconWinEventHook()          ; [hide-fix-5] re-hide desktop icons the moment Explorer shows them
PresetsIniPath := ScriptBasePath ".presets.ini"
LoadPresetsFromIni()
BrowserChromeApplySettings()
StartGameAutomation()
if (Run_As_Admin && !A_IsAdmin) {
    try {
        startupFlag := HasStartupArg() ? " /startup" : ""
        handoffArgs := " --wait-pid " ProcessExist() startupFlag
        ReleaseSingleInstanceMutex()
        if A_IsCompiled {
            Run('*RunAs "' A_ScriptFullPath '"' handoffArgs)
        } else {
            Run('*RunAs "' A_AhkPath '" "' A_ScriptFullPath '"' handoffArgs)
        }
        ExitApp()
    } catch {
        AcquireSingleInstanceMutex()
    }
}
SyncWindowsTaskbarAutoHide(PresetTaskbarTarget(), true)
SetTimer(CheckLongIdle, 5000)
OnExit(CleanupOnExit)
OnExit((*) => StopCursorWatchdog())    ; after a normal cleanup the watchdog has nothing left to do

InitUpdater()
DebugLogEvent("================ OLED Engine started (build " BUILD_ID ") ================")
DebugLogEvent("Monitors detected: " GetDetectedMonitorCount() " | Monitor 1 is in " (QueryWindowsPrimaryHdrState() ? "HDR" : "SDR") " mode | Auto-dim Monitor 1: " OnOff(Primary_Auto_Enabled) ", other monitors: " OnOff(Extra_Auto_Enabled))
StartGameDebugLogWatcher()    ; [game-debug-off] turns the debug log off once when a game launches (scripts\Logging.ahk)

ApplyMenuTheme(UI_Dark_Mode)
ApplyTrayMenuColor()
UpdateTrayRefreshVisuals(true)
; GUI -> logic: tray menu + its click handlers. They call IdleEngine.ahk, MonitorOverlays.ahk, Wake.ahk, Cursor.ahk, DesktopIcons.ahk, Presets.ahk, Sounds.ahk
SetupTrayMenu()
SetTimer(CheckIdleActivity, 120)
SetTimer(TickOledCare, 1000)
SetTimer(TrayStateWatch, 1000)    ; [tray-state]
SetTimer(CheckStartupOledRefreshReminder, -800)


; ==============================================================================
; FEATURE MODULES  (scripts\*.ahk)
;   The feature code lives in these files; this file keeps the settings, start-up, and all UI.
;   They are included HERE, after the start-up block, so top-level code in them runs in the same
;   order it used to. Keep Hotkeys.ahk last: it ends with the utility-hotkey start-up lines.
; ==============================================================================
;   Logging.ahk                 - Error handler, ring-buffer log, debug log file and the Ctrl+Alt+H hide diagnostics
;   AppLifecycle.ahk            - Start-with-Windows registry entry, session lock / unlock hook, clean-up on exit
;   SettingsStore.ahk           - Loading / saving settings: settings.ini, the Part 1 lines in OLED_Engine.ahk, per-monitor settings, wake modes, gentle dim, list parsing
;   Monitors.ahk                - Monitor count / topology cache, friendly names, refresh rate, point-on-monitor tests, display & power change handling
;   HdrControl.ahk              - Reading and switching the Windows HDR state of each monitor + the settings-window SDR | HDR switch and its live indicators
;   WindowContext.ahk           - What is on each monitor right now: window classification, video / media / game detection, drag detection, exclusions
;   DimLevels.ahk               - Which dim level, overlay alpha and idle timeout applies to each monitor right now
;   Presets.ahk                 - Per-app presets: data model, matching the running / focused app, reading and writing the presets ini
;   OledCare.ahk                - OLED care: active-time stats, saving them, pixel-refresh reminder timing and alerts + the OLED Care tab layout
;   Sounds.ahk                  - Built-in synthesized tones, Windows sounds and the dim / wake sound notifications
;   Wake.ahk                    - Waking dimmed monitors: mouse hook, fast wake poll, instant wake, manual-dim wake, gamepad activity
;   IdleEngine.ahk              - The main idle loop (CheckIdleActivity) that decides when each monitor dims / blacks out, and the idle timer resets
;   MonitorOverlays.ahk         - The black overlay windows: Monitor 1 and Monitors 2-5 dim / blackout, fades, manual blackout
;   DesktopIcons.ahk            - Desktop icon hiding: shell / rename / context-menu detection, smooth fade, icon opacity, re-hide hook
;   Cursor.ahk                  - Hiding the mouse cursor when idle: blank system cursors, guard / watchdog, restore
;   TaskbarAutoHide.ahk         - Turning the Windows taskbar auto-hide on / off from presets (the taskbar dimmer itself is TaskbarDimming.ahk)
;   LongIdle.ahk                - Long-idle display off: picks monitors, DDC power off, wake watch
;   BrowserDimmer.ahk           - Browser tab / toolbar dimmer: one click-through overlay per browser window
;   Hotkeys.ahk                 - Per-monitor hotkeys and the utility hotkeys (restore cursor / diagnostics / dev reload) + the Hotkeys tab layout
;   MonitorTabs.ahk             - The Monitor 2+ tab layout (BuildExtraMonitorTab) and its small helpers
;   AboutTab.ahk                - The Help / About tab layout (BuildAboutTab), the changelog box and the release notes window
;   GeneralTab.ahk              - The General tab layout (BuildGeneralTab): theme, startup, tray menu order, game / never-dim lists, backup, export / import
;   Theme.ahk                   - UI colors (dark / light, custom + accent, eyedropper, palette) + Mica / Acrylic backdrops + control skinning / window drawing helpers
;   TrayMenuTheme.ahk           - The tray popup menu's custom color: owner-draw rows, popup hook, background brush
; ------------------------------------------------------------------------------
#Include %A_ScriptDir%\scripts\Logging.ahk
#Include %A_ScriptDir%\scripts\AppLifecycle.ahk
#Include %A_ScriptDir%\scripts\SettingsStore.ahk
#Include %A_ScriptDir%\scripts\Monitors.ahk
#Include %A_ScriptDir%\scripts\HdrControl.ahk
#Include %A_ScriptDir%\scripts\WindowContext.ahk
#Include %A_ScriptDir%\scripts\DimLevels.ahk
#Include %A_ScriptDir%\scripts\Presets.ahk
#Include %A_ScriptDir%\scripts\OledCare.ahk
#Include %A_ScriptDir%\scripts\Sounds.ahk
#Include %A_ScriptDir%\scripts\Wake.ahk
#Include %A_ScriptDir%\scripts\IdleEngine.ahk
#Include %A_ScriptDir%\scripts\MonitorOverlays.ahk
#Include %A_ScriptDir%\scripts\DesktopIcons.ahk
#Include %A_ScriptDir%\scripts\Cursor.ahk
#Include %A_ScriptDir%\scripts\TaskbarAutoHide.ahk
#Include %A_ScriptDir%\scripts\LongIdle.ahk
#Include %A_ScriptDir%\scripts\BrowserDimmer.ahk
#Include %A_ScriptDir%\scripts\Hotkeys.ahk
#Include %A_ScriptDir%\scripts\MonitorTabs.ahk
#Include %A_ScriptDir%\scripts\AboutTab.ahk
#Include %A_ScriptDir%\scripts\GeneralTab.ahk
#Include %A_ScriptDir%\scripts\Theme.ahk
#Include %A_ScriptDir%\scripts\TrayMenuTheme.ahk
#Include %A_ScriptDir%\scripts\SettingsPortability.ahk

if !(Start_Minimized && HasStartupArg()) {
    OpenSettingsGui(1)
}

; ==============================================================================
; GUI -> SCRIPT MAP   (where to look when you want to change what a tab / tray item DOES)
;   The windows, tabs and menus are built in THIS file, except the Presets, Browser, Monitor 1, Monitor 2+, OLED Care, Stats, Hotkeys, Help / About and General tab layouts
;   (Presets.ahk, BrowserDimmer.ahk, Monitors.ahk, MonitorTabs.ahk, OledCare.ahk, Hotkeys.ahk, AboutTab.ahk, GeneralTab.ahk). The logic behind them is in scripts\.
;   Settings every tab edits are the Part 1 variables above; scripts\SettingsStore.ahk loads and saves them.
;
;   Monitor 1 tab ........ layout: Monitors.ahk (BuildPrimaryMonitorTab) | when / how it dims: IdleEngine.ahk | levels + timeouts: DimLevels.ahk
;                          overlay + fade: MonitorOverlays.ahk | HDR / SDR switch: HdrControl.ahk
;                          what wakes it: Wake.ahk
;   Monitor 2+ tabs ...... same files as Monitor 1 (built by BuildExtraMonitorTab in MonitorTabs.ahk)
;   General tab .......... layout: GeneralTab.ahk | Start with Windows: AppLifecycle.ahk | competitive-game / never-dim / media / browser
;                          lists: parsed in SettingsStore.ahk, used by WindowContext.ahk
;   Presets tab .......... Presets.ahk (BuildPresetsTab and PresetPickRunningApps)
;   Automation tab ....... scripts\App Automation.ahk          (existing script, InitGameAutomation)
;   Hotkeys tab .......... Hotkeys.ahk
;   Browser tab .......... BrowserDimmer.ahk  and  scripts\Zone Dimming.ahk (BuildBrowserTabUI)
;   Zones tab ............ scripts\PanelZones.ahk              (existing script, PanelZones.BuildTab)
;   OLED Care tab ........ pixel-refresh reminder: OledCare.ahk | dim / wake sounds: Sounds.ahk
;                          long-idle display off: LongIdle.ahk | desktop icons: DesktopIcons.ahk
;                          cursor hiding: Cursor.ahk
;   Stats tab ............ OledCare.ahk (stats, resets) | debug log: Logging.ahk
;   Help / About tab ..... AboutTab.ahk (layout, changelog, release notes window) | error log: Logging.ahk | update check: Updater.ahk
;   Tray menu ............ SetupTrayMenu (this file). Its actions call IdleEngine.ahk, MonitorOverlays.ahk,
;                          Wake.ahk, Cursor.ahk, DesktopIcons.ahk, Presets.ahk, Sounds.ahk, DimLevels.ahk
;
; "WHERE IS THE CODE THAT ..."
;   decides a monitor should dim / black out ......... IdleEngine.ahk   (CheckIdleActivity)
;   decides what is on a screen (video, game, ...) ... WindowContext.ahk
;   draws the dim overlay / fades it ................. MonitorOverlays.ahk
;   brings a dimmed monitor back ..................... Wake.ahk
;   hides icons / cursor when idle ................... DesktopIcons.ahk / Cursor.ahk
;   per-app presets (which settings apply to which app) Presets.ahk
;   saves a setting to settings.ini / this file ...... SettingsStore.ahk
;   writes the debug log / error log ................. Logging.ahk
; ==============================================================================


; ==============================================================================
; 3. STARTUP REGISTRY, MONITOR ICON, ACCENT COLOR, DETECTION & HOTKEYS
; ==============================================================================











; [anim] The status line fades out, swaps its text while invisible, then fades back in (~90 ms each way). It only fades while the
; window is on screen; building / rebuilding the window sets the text instantly. The colour comes from OnCtlColor (BannerFadeState().prog).
BannerFadeState() {
    static s := {pending: "", prog: 1.0, dir: 0, last: 0, on: false}
    return s
}

SetStatusBannerText(text) {
    global SettingsHintCtrl, SettingsLastBannerText
    if (text = SettingsLastBannerText) {
        return
    }
    SettingsLastBannerText := text
    if !IsObject(SettingsHintCtrl) {
        return
    }
    s := BannerFadeState()
    shown := false
    try shown := DllCall("IsWindowVisible", "Ptr", SettingsHintCtrl.Hwnd, "Int")
    if !shown {
        s.prog := 1.0
        s.dir := 0
        try {
            SettingsHintCtrl.Visible := (text != "")
            SettingsHintCtrl.Text := text
        }
        return
    }
    s.pending := text
    s.dir := -1
    s.last := A_TickCount
    if !s.on {
        s.on := true
        SetTimer(BannerFadeTick, 15)
    }
}

BannerFadeTick() {
    global SettingsHintCtrl
    s := BannerFadeState()
    now := A_TickCount
    step := Min(60, now - s.last) / 90
    s.last := now
    if !IsObject(SettingsHintCtrl) {
        s.prog := 1.0
        s.dir := 0
        s.on := false
        SetTimer(BannerFadeTick, 0)
        return
    }
    if (s.dir < 0) {
        s.prog := Max(0.0, s.prog - step)
        if (s.prog <= 0) {
            try {
                SettingsHintCtrl.Visible := (s.pending != "")
                SettingsHintCtrl.Text := s.pending
            }
            s.dir := 1
        }
    } else {
        s.prog := Min(1.0, s.prog + step)
        if (s.prog >= 1.0) {
            s.dir := 0
            s.on := false
            SetTimer(BannerFadeTick, 0)
        }
    }
    try {
        DllCall("InvalidateRect", "Ptr", SettingsHintCtrl.Hwnd, "Ptr", 0, "Int", 1)
        DllCall("UpdateWindow", "Ptr", SettingsHintCtrl.Hwnd)
    }
}

GetDefaultBannerForTab(tabIdx) {
    global SettingsTabDefaultBanner
    if SettingsTabDefaultBanner.Has(tabIdx) {
        return SettingsTabDefaultBanner[tabIdx]
    }
    return ""
}

; ---- Tab animation helpers ---------------------------------------------------------------------------------------
; [tab-smooth] High-resolution clock. A_TickCount only moves every ~15.6 ms, so a glide timed with it repeated the same frame
; two or three times and then jumped (looks like ~30 fps even when the timer runs faster). QueryPerformanceCounter is exact.
TabAnimNowMs() {
    static freq := 0
    if (!freq) {
        try DllCall("QueryPerformanceFrequency", "Int64*", &freq)
    }
    if (!freq) {
        return A_TickCount
    }
    c := 0
    DllCall("QueryPerformanceCounter", "Int64*", &c)
    return c * 1000.0 / freq
}

; [tab-smooth] Waits for the desktop compositor's next screen refresh. Painting right after it gives one frame per refresh
; at an even rhythm (instead of frames at random moments, which judders). Only called while a tab animation is moving.
TabAnimVsync() {
    try DllCall("dwmapi\DwmFlush")
}

; [tab-smooth] The engine idles at BelowNormal priority, so while other apps are busy its animation timers get late and the
; motion stutters. While a tab animation is actually moving, run at AboveNormal; drop back to BelowNormal the moment it stops.
TabAnimBoost() {
    static b := {pill: false, hover: false, on: false}
    return b
}

TabAnimBoostSet(kind, val) {
    b := TabAnimBoost()
    b.%kind% := val
    want := (b.pill || b.hover) ? true : false
    if (want != b.on) {
        b.on := want
        try ProcessSetPriority(want ? "AboveNormal" : "BelowNormal")
    }
}

; [tab-smooth] Test read-out (TAB_ANIM_FPS_OVERLAY at the top of the script): shows the real frame rate after each tab glide.
TabAnimShowStats(st) {
    global TAB_ANIM_FPS_OVERLAY
    if (!TAB_ANIM_FPS_OVERLAY) {
        return
    }
    ms := TabAnimNowMs() - st.t0
    if (st.frames < 2 || ms <= 0) {
        return
    }
    fps := (st.frames - 1) * 1000.0 / ms
    try {
        ToolTip(Format("Tab glide: {} frames in {:.0f} ms = {:.1f} fps", st.frames, ms, fps), , , 19)
        SetTimer(TabAnimHideStats, -2500)
    }
}

TabAnimHideStats() {
    try ToolTip(, , , 19)
}

; ---- Tab hover animation -----------------------------------------------------------------------------------------
; The tab under the mouse grows by a couple of pixels and tints toward the accent, then eases back when the mouse leaves.
; One 10 ms timer that only exists while a tab is hovered or still easing back; it stops itself afterwards.
; [tab-smooth] Progress now follows real elapsed time (in ~120 ms, out ~180 ms) instead of a fixed step per tick, so a late
; tick no longer makes it slow down or jump, and each repaint is synced to the screen refresh.
TabHoverState() {
    static st := {prog: Map(), timerOn: false, last: 0}
    return st
}

StartTabHoverAnim() {
    st := TabHoverState()
    if !st.timerOn {
        st.timerOn := true
        st.last := 0
        SetTimer(TabHoverTick, 10)
    }
}

TabHoverTick() {
    global SettingsGui, SettingsTabsCtrl
    st := TabHoverState()
    hover := 0
    tabHwnd := 0
    try {
        if (IsObject(SettingsGui) && IsObject(SettingsTabsCtrl)) {
            tabHwnd := SettingsTabsCtrl.Hwnd
        }
    }
    if (tabHwnd && DllCall("IsWindowVisible", "Ptr", tabHwnd, "Int") && !DllCall("IsIconic", "Ptr", SettingsGui.Hwnd, "Int")) {
        pt := Buffer(8, 0)
        if DllCall("GetCursorPos", "Ptr", pt.Ptr) {
            cx := NumGet(pt, 0, "Int"), cy := NumGet(pt, 4, "Int")
            if (DllCall("WindowFromPoint", "Int64", (cx & 0xFFFFFFFF) | (cy << 32), "Ptr") = tabHwnd) {
                DllCall("ScreenToClient", "Ptr", tabHwnd, "Ptr", pt.Ptr)
                hover := GetTabIndexAtClientPoint(tabHwnd, NumGet(pt, 0, "Int"), NumGet(pt, 4, "Int"))
            }
        }
    }
    if (hover && !st.prog.Has(hover)) {
        st.prog[hover] := 0
    }
    now := TabAnimNowMs()
    dt := st.last ? (now - st.last) : 10
    st.last := now
    if (dt < 0) {
        dt := 0
    } else if (dt > 40) {
        dt := 40
    }
    stepIn := dt / 120
    stepOut := dt / 180
    done := []
    moved := false
    for idx, cur in st.prog {
        target := (idx = hover) ? 1 : 0
        nxt := cur
        if (cur < target) {
            nxt := Min(1, cur + stepIn)
        } else if (cur > target) {
            nxt := Max(0, cur - stepOut)
        }
        if (nxt != cur) {
            st.prog[idx] := nxt
            moved := true
            if tabHwnd {
                rc := Buffer(16, 0)
                if DllCall("SendMessage", "Ptr", tabHwnd, "UInt", 0x130A, "Ptr", idx - 1, "Ptr", rc.Ptr, "Int") {
                    NumPut("Int", NumGet(rc, 0, "Int") - 2, "Int", NumGet(rc, 4, "Int") - 2, "Int", NumGet(rc, 8, "Int") + 2, "Int", NumGet(rc, 12, "Int") + 2, rc)
                    DllCall("InvalidateRect", "Ptr", tabHwnd, "Ptr", rc.Ptr, "Int", 0)
                    DllCall("UpdateWindow", "Ptr", tabHwnd)
                }
            }
        }
        if (nxt <= 0 && target = 0) {
            done.Push(idx)
        }
    }
    for idx in done {
        st.prog.Delete(idx)
    }
    TabAnimBoostSet("hover", moved)
    if (moved) {
        TabAnimVsync()
    }
    if (!hover && st.prog.Count = 0) {
        SetTimer(TabHoverTick, 0)
        st.timerOn := false
        st.last := 0
        TabAnimBoostSet("hover", false)
    }
}

; ---- Sliding tab pill ---------------------------------------------------------------------------------------------
; Picking a tab makes the highlighted pill glide from the old tab to the new one (~290 ms, smootherstep) instead of jumping.
; Only the tab strip is repainted (the tab contents are never touched, so nothing flickers). One timer, only while gliding.
; [tab-smooth] Timed with the high-resolution clock, one repaint per screen refresh, and the engine runs at a higher priority
; while it moves.
TabPillState() {
    static st := {anim: false, t0: 0, fromL: 0, fromR: 0, toL: 0, toR: 0, curL: 0, curR: 0, top: 0, bottom: 0, timerOn: false, first: true, frames: 0, toIdx: 0}
    return st
}

StartTabPill(oldIdx, newIdx) {
    global SettingsTabsCtrl
    st := TabPillState()
    if (oldIdx = newIdx || !IsObject(SettingsTabsCtrl)) {
        return
    }
    if (st.anim && st.toIdx = newIdx) {    ; [tab-smooth] already gliding to this tab (TabSelChanging started it): do not restart
        return
    }
    hTab := SettingsTabsCtrl.Hwnd
    a := Buffer(16, 0)
    b := Buffer(16, 0)
    if (!DllCall("SendMessage", "Ptr", hTab, "UInt", 0x130A, "Ptr", oldIdx - 1, "Ptr", a.Ptr, "Int")
        || !DllCall("SendMessage", "Ptr", hTab, "UInt", 0x130A, "Ptr", newIdx - 1, "Ptr", b.Ptr, "Int")) {
        return
    }
    if (Abs(NumGet(a, 4, "Int") - NumGet(b, 4, "Int")) > 2) {    ; tabs on different rows: no glide
        return
    }
    ; a click mid-glide continues from where the pill is right now; the new tab is already hovered, so the pill lands with its hover size
    hov := TabHoverState().prog.Get(newIdx, 0)
    hov := hov * hov * (3 - 2 * hov)
    grow := Round(2 * hov)
    vgrow := (hov > 0.5) ? 1 : 0
    st.fromL := st.anim ? st.curL : NumGet(a, 0, "Int") + 2
    st.fromR := st.anim ? st.curR : NumGet(a, 8, "Int") - 2
    st.toL := NumGet(b, 0, "Int") + 2 - grow
    st.toR := NumGet(b, 8, "Int") - 2 + grow
    st.top := NumGet(b, 4, "Int") + 2 - vgrow
    st.bottom := NumGet(b, 12, "Int") - 1 + vgrow
    st.curL := st.fromL
    st.curR := st.fromR
    st.toIdx := newIdx
    st.frames := 0
    st.t0 := TabAnimNowMs()
    st.first := true    ; [tab-anim] first and last frames repaint the whole span; the frames between only repaint what moved
    st.anim := true
    TabAnimBoostSet("pill", true)
    if !st.timerOn {
        st.timerOn := true
        SetTimer(TabPillTick, 4)
    }
    TabPillFrame(false)    ; [tab-anim] paint the pill at its start spot right now so the strip never shows a gap (no vsync wait here)
}

; [tab-anim] Windows lights the clicked tab the instant it is selected, BEFORE the Change event fires, so the old code showed a jump
; to the new tab and then the pill glided from the old tab again (the quick left-right flick). TCN_SELCHANGING fires before that
; repaint: the pill starts gliding from the old tab to the tab under the cursor first, so the only motion is old -> new.
TabSelChanging(tabCtrl, lParam) {
    hTab := tabCtrl.Hwnd
    oldIdx := DllCall("SendMessage", "Ptr", hTab, "UInt", 0x130B, "Ptr", 0, "Ptr", 0, "Int") + 1
    pt := Buffer(8, 0)
    DllCall("GetCursorPos", "Ptr", pt.Ptr)
    DllCall("ScreenToClient", "Ptr", hTab, "Ptr", pt.Ptr)
    newIdx := GetTabIndexAtClientPoint(hTab, NumGet(pt, 0, "Int"), NumGet(pt, 4, "Int"))
    if (newIdx > 0 && oldIdx > 0 && newIdx != oldIdx) {
        StartTabPill(oldIdx, newIdx)
    }
    return 0
}

TabPillTick() {
    TabPillFrame(true)
}

TabPillFrame(vsync) {
    global SettingsTabsCtrl
    st := TabPillState()
    hTab := 0
    try hTab := SettingsTabsCtrl.Hwnd
    if (!hTab || !DllCall("IsWindow", "Ptr", hTab, "Int")) {
        st.anim := false
        st.timerOn := false
        SetTimer(TabPillTick, 0)
        TabAnimBoostSet("pill", false)
        return
    }
    p := Min(1.0, (TabAnimNowMs() - st.t0) / 290)    ; glide length in ms
    e := p * p * p * (p * (p * 6 - 15) + 10)    ; smootherstep: the gentlest start and landing
    oldL := st.curL
    oldR := st.curR
    st.curL := Round(st.fromL + (st.toL - st.fromL) * e)
    st.curR := Round(st.fromR + (st.toR - st.fromR) * e)
    st.frames += 1
    fullSpan := (!st.HasProp("first") || st.first || p >= 1.0)
    st.first := false
    finished := false
    if (p >= 1.0) {
        st.anim := false
        st.timerOn := false
        SetTimer(TabPillTick, 0)
        finished := true
    }
    rc := Buffer(16, 0)
    ; [tab-anim] was: the whole strip between the old and new tab on every frame (every tab in the way redrew, ~20 fps).
    ; Now only the strip the pill actually moved over is repainted, which is what makes 60 fps possible.
    if fullSpan {
        NumPut("Int", Min(st.fromL, st.toL, st.curL) - 8, "Int", st.top - 6, "Int", Max(st.fromR, st.toR, st.curR) + 8, "Int", st.bottom + 6, rc)
    } else {
        NumPut("Int", Min(oldL, st.curL) - 4, "Int", st.top - 6, "Int", Max(oldR, st.curR) + 4, "Int", st.bottom + 6, rc)
    }
    DllCall("InvalidateRect", "Ptr", hTab, "Ptr", rc.Ptr, "Int", 0)
    DllCall("UpdateWindow", "Ptr", hTab)
    if (finished) {
        TabAnimBoostSet("pill", false)
        TabAnimShowStats(st)
    } else if (vsync) {
        TabAnimVsync()
    }
}

GetTabIndexAtClientPoint(hTab, cx, cy) {
    hti := Buffer(12, 0)
    NumPut("Int", cx, hti, 0)
    NumPut("Int", cy, hti, 4)
    idx := DllCall("SendMessage", "Ptr", hTab, "UInt", 0x130D, "Ptr", 0, "Ptr", hti.Ptr, "Int")
    return (idx >= 0) ? (idx + 1) : 0
}

PollHoverTooltip() {
    static busy := false
    global ThemeRebuilding, ThemeReapplyPending, ColorDialogOpen
    if (busy || ThemeRebuilding || ThemeReapplyPending || ColorDialogOpen) {
        return
    }
    busy := true
    try {
        PollHoverTooltipInner()
    } catch {
        try ToolTip()
    } finally {
        busy := false
    }
}

PollHoverTooltipInner() {
    if IsWindowDragActive() {    ; [smooth-1]
        return
    }
    global HoverTipMap, GroupTitleTips, lastHoveredKey, SettingsGui, StatsPromptGui, RefreshPromptGui, SettingsTabsCtrl, SettingsTabTipMap
    activeGuiHwnd := 0
    if IsObject(SettingsGui) {
        try activeGuiHwnd := SettingsGui.Hwnd
    }
    if (!activeGuiHwnd && IsObject(StatsPromptGui)) {
        try activeGuiHwnd := StatsPromptGui.gui.Hwnd
    }
    if (!activeGuiHwnd && IsObject(RefreshPromptGui)) {
        try activeGuiHwnd := RefreshPromptGui.Hwnd
    }
    if !activeGuiHwnd {
        if (lastHoveredKey != "") {
            lastHoveredKey := ""
            ToolTip()
        }
        SetTimer(PollHoverTooltip, 0)
        return
    }

    pt := Buffer(8, 0)
    if !DllCall("GetCursorPos", "Ptr", pt.Ptr) {
        return
    }
    cx := NumGet(pt, 0, "Int")
    cy := NumGet(pt, 4, "Int")
    packedPt := (cx & 0xFFFFFFFF) | (cy << 32)
    hUnder := DllCall("WindowFromPoint", "Int64", packedPt, "Ptr")
    if !hUnder {
        if (lastHoveredKey != "") {
            lastHoveredKey := ""
            ToolTip()
        }
        return
    }

    try {
        if (IsObject(SettingsTabsCtrl) && hUnder = SettingsTabsCtrl.Hwnd) {
            StartTabHoverAnim()    ; backup trigger in case the mouse-move message did not reach the handler
        }
    }
    hRoot := DllCall("GetAncestor", "Ptr", hUnder, "UInt", 2, "Ptr")
    if (hRoot != activeGuiHwnd && hUnder != activeGuiHwnd) {
        if (lastHoveredKey != "") {
            lastHoveredKey := ""
            ToolTip()
        }
        return
    }

    for item in GroupTitleTips {
        try {
            if !DllCall("IsWindowVisible", "Ptr", item.ctrl.Hwnd) {
                continue
            }
            rc := Buffer(16, 0)
            if DllCall("GetWindowRect", "Ptr", item.ctrl.Hwnd, "Ptr", rc.Ptr) {
                gL := NumGet(rc, 0, "Int")
                gT := NumGet(rc, 4, "Int")
                if (cx >= gL + 6 && cx <= gL + item.titleW && cy >= gT - 2 && cy <= gT + 20) {
                    key := "grp_" item.ctrl.Hwnd
                    if (key != lastHoveredKey) {
                        lastHoveredKey := key
                        ToolTip(item.tip)
                    }
                    return
                }
            }
        }
    }

    if (IsObject(SettingsGui) && IsObject(SettingsTabsCtrl) && hUnder = SettingsTabsCtrl.Hwnd) {
        tabPt := Buffer(8, 0)
        NumPut("Int", cx, tabPt, 0)
        NumPut("Int", cy, tabPt, 4)
        DllCall("ScreenToClient", "Ptr", SettingsTabsCtrl.Hwnd, "Ptr", tabPt.Ptr)
        tabNum := GetTabIndexAtClientPoint(SettingsTabsCtrl.Hwnd, NumGet(tabPt, 0, "Int"), NumGet(tabPt, 4, "Int"))
        if (tabNum >= 1 && SettingsTabTipMap.Has(tabNum)) {
            key := "tab_" tabNum
            if (key != lastHoveredKey) {
                lastHoveredKey := key
                ToolTip(SettingsTabTipMap[tabNum])
            }
            return
        }
    }

    if HoverTipMap.Has(hUnder) {
        key := "hwnd_" hUnder
        if (key != lastHoveredKey) {
            lastHoveredKey := key
            ToolTip(HoverTipMap[hUnder])
        }
    } else if (lastHoveredKey != "") {
        lastHoveredKey := ""
        ToolTip()
    }
}

; ==============================================================================
; DEFERRED SETTINGS SAVE
; ==============================================================================
; Theme settings are stored in the script text when running the .ahk, so every save rewrites the script file. Doing that
; once per click (or inside a window rebuild) is slow and can stall, so saves are collected: only the last request in a
; burst runs, ~1.5 s after the last change, and never while a rebuild / color dialog is active.
QueueSettingsSave() {
    global settingsSavePending
    settingsSavePending := true
    SetTimer(SaveSettingsDeferred, -1500)
}

CancelPendingSaves() {
    global settingsSavePending, presetSavePending
    SetTimer(SaveSettingsDeferred, 0)
    SetTimer(SavePresetsToIni, 0)
    settingsSavePending := false
    presetSavePending := false
}

FlushPendingSaves() {
    global settingsSavePending, presetSavePending, SkipCareSave
    if (IsSet(SkipCareSave) && SkipCareSave) {
        return
    }
    if (IsSet(presetSavePending) && presetSavePending) {
        SavePresetsToIni()
    }
    if (IsSet(settingsSavePending) && settingsSavePending) {
        SaveSettingsToScript()
    }
}

SaveSettingsDeferred() {
    global ThemeRebuilding, ColorDialogOpen
    if (ThemeRebuilding || ColorDialogOpen || IsWindowDragActive()) {
        SetTimer(SaveSettingsDeferred, -1500)
        return
    }
    try {
        DebugLogEvent("Deferred save: start", "DEBUG")
        SaveSettingsToScript()
        DebugLogEvent("Deferred save: done", "DEBUG")
    } catch as e {
        try DebugLogEvent("Deferred settings save failed: " e.Message " (line " e.Line ")", "ERROR")
    }
}

; ==============================================================================
; SOUNDS: gentle synthesized tones (built in memory, no files needed) + Windows' own sounds
; ==============================================================================

MarkSettingsDirty(*) {
    global SettingsApplyBtn
    if IsObject(SettingsApplyBtn) {
        SettingsApplyBtn.Enabled := true
    }
}

SetSettingsClean() {
    global SettingsApplyBtn
    if IsObject(SettingsApplyBtn) {
        SettingsApplyBtn.Enabled := false
    }
}

; [anim] "Saved" confirmation: an accent ring flashes inside the Apply button and fades out (~400 ms). One 15 ms timer while it runs.
ApplyPulseState() {
    static s := {t0: 0, on: false}
    return s
}

PulseApplyButton() {
    global SettingsApplyBtn
    if !IsObject(SettingsApplyBtn) {
        return
    }
    s := ApplyPulseState()
    s.t0 := A_TickCount
    if !s.on {
        s.on := true
        SetTimer(ApplyPulseTick, 15)
    }
    ApplyPulseTick()
}

ApplyPulseTick() {
    global SettingsApplyBtn, ThemeSurfaceRgb, ThemeAccentRgb
    s := ApplyPulseState()
    hwnd := 0
    try hwnd := SettingsApplyBtn.Hwnd
    if (!hwnd || !DllCall("IsWindow", "Ptr", hwnd, "Int")) {
        s.on := false
        SetTimer(ApplyPulseTick, 0)
        return
    }
    p := (A_TickCount - s.t0) / 400
    if (p >= 1.0) {
        s.on := false
        SetTimer(ApplyPulseTick, 0)
        DllCall("InvalidateRect", "Ptr", hwnd, "Ptr", 0, "Int", 0)    ; the button repaints itself, which wipes the ring (no erase: on a Mica / Acrylic window the erase paints pure black = flashing black blocks)
        DllCall("UpdateWindow", "Ptr", hwnd)
        return
    }
    k := (p < 0.2) ? (p / 0.2) : ((1 - p) / 0.8)
    rc := Buffer(16, 0)
    DllCall("GetClientRect", "Ptr", hwnd, "Ptr", rc.Ptr)
    w := NumGet(rc, 8, "Int")
    h := NumGet(rc, 12, "Int")
    hdc := DllCall("GetDC", "Ptr", hwnd, "Ptr")
    if !hdc {
        return
    }
    pen := DllCall("CreatePen", "Int", 0, "Int", 3, "UInt", RgbToBgr(MixRgb(ThemeSurfaceRgb, ThemeAccentRgb, k)), "Ptr")
    oldPen := DllCall("SelectObject", "Ptr", hdc, "Ptr", pen, "Ptr")
    oldBr := DllCall("SelectObject", "Ptr", hdc, "Ptr", DllCall("GetStockObject", "Int", 5, "Ptr"), "Ptr")    ; NULL_BRUSH
    DllCall("RoundRect", "Ptr", hdc, "Int", 1, "Int", 1, "Int", w - 1, "Int", h - 1, "Int", 8, "Int", 8)
    DllCall("SelectObject", "Ptr", hdc, "Ptr", oldBr)
    DllCall("SelectObject", "Ptr", hdc, "Ptr", oldPen)
    DllCall("DeleteObject", "Ptr", pen)
    DllCall("ReleaseDC", "Ptr", hwnd, "Ptr", hdc)
}

; [anim] The window fades out (110 ms) to match its fade-in. Only for closes the person asked for (Cancel, X, Esc, Save && Close);
; internal close-and-reopen rebuilds use CloseSettingsGui directly and stay instant.
FadeOutWindow(guiObj, ms := 110) {
    global ThemeBackdropActive
    if ThemeBackdropActive {    ; a layered window does not mix with Mica / Acrylic, so no fade
        return
    }
    hwnd := guiObj.Hwnd
    if (!DllCall("IsWindowVisible", "Ptr", hwnd, "Int") || DllCall("IsIconic", "Ptr", hwnd, "Int")) {
        return
    }
    start := A_TickCount
    Loop {
        p := Min(1.0, (A_TickCount - start) / ms)
        WinSetTransparent(Round(255 * (1 - p * p * (3 - 2 * p))), hwnd)
        if (p >= 1.0) {
            break
        }
        Sleep(8)
    }
}

CloseSettingsGuiFaded(*) {
    global SettingsGui
    static closing := false
    if closing {
        return
    }
    if IsObject(SettingsGui) {
        closing := true
        try FadeOutWindow(SettingsGui, 110)
        closing := false
    }
    CloseSettingsGui()
    try DiscardAutomationDraft()    ; Cancel / X / Esc: unsaved Automation tab edits must not reappear the next time Settings opens (after Save they already match the saved config)
}
; ==============================================================================
; 5. UNIFIED MULTI-MONITOR SETTINGS GUI
; ==============================================================================
; Single source of truth for the Settings window geometry (unscaled GUI units).
; The window is as wide as the tab strip, so every tab is laid out from these numbers
; instead of fixed pixel sizes. Add new controls with these values, not with literals.
SetSettingsLayout(tabW) {
    global SettingsLayout
    lay := {}
    lay.bx := 28                                  ; section box left
    lay.bw := Max(496, tabW - 24)                 ; section box width (12 px margin each side of the tab)
    lay.ix := lay.bx + 14                         ; inner left edge
    lay.iw := lay.bw - 28                         ; inner width
    lay.ir := lay.ix + lay.iw                     ; inner right edge
    lay.colGap := 16
    lay.colW := Floor((lay.iw - lay.colGap) / 2)  ; two-column grid
    lay.c2x := lay.ix + lay.colW + lay.colGap     ; second column left
    lay.edW := 52                                 ; number box width
    lay.edOff := lay.colW - lay.edW - 24          ; number box offset inside a column
    lay.lblW := lay.edOff - 6                     ; label width in front of a number box
    lay.e1 := lay.ix + lay.edOff                  ; number box x, column 1
    lay.e2 := lay.c2x + lay.edOff                 ; number box x, column 2
    lay.dLblW := 112                              ; "HDR Dim Level" label
    lay.dSldX := lay.ix + 114                     ; dim slider x
    lay.dChkW := 100                              ; "Blackout" checkbox
    lay.dChkX := lay.ir - lay.dChkW
    lay.dPctX := lay.dChkX - 50                   ; "100%" readout
    lay.dSldW := lay.dPctX - 6 - lay.dSldX        ; dim slider width
    lay.rstW := 104                               ; "Reset Defaults" button
    SettingsLayout := lay
}

; Controls that another script file (App Automation.ahk) adds to this window were laid out for the
; old 496 px section boxes. Stretch / move them with the same rules so that tab fills the window too.
ReflowForeignTabControls(g, knownHwnds) {
    global SettingsLayout
    extra := SettingsLayout.bw - 496
    if (extra <= 0) {
        return
    }
    for ctrl in g {
        if knownHwnds.Has(ctrl.Hwnd) {
            continue
        }
        ; The Automation tab used to show a "Run as administrator - see Presets tab" note that belongs to the
        ; Presets tab (where that checkbox lives). Blank it so it no longer floats on the Automation tab.
        try {
            if (ctrl.Type = "Text") {
                noteTxt := ctrl.Text
                if (InStr(noteTxt, "admin") && InStr(noteTxt, "Presets")) {
                    ctrl.Text := ""
                    ctrl.Visible := false
                    continue
                }
            }
        }
        try {
            ctrl.GetPos(&cx, &cy, &cw, &ch)
            if (cx + cw >= 490) {
                if (cx <= 60 || cw >= 150) {
                    ctrl.Move(, , cw + extra)
                } else {
                    ctrl.Move(cx + extra)
                }
            } else if (cx >= 240) {
                ctrl.Move(cx + Round(extra / 2))
            }
        }
    }
}

; GUI -> logic: builds the Settings window and every tab. Each tab has a "GUI -> logic" note saying which scripts\ file does the work.
OpenSettingsGui(initialTab := 0) {
    static isOpeningSettingsGui := false
    if isOpeningSettingsGui {
        return
    }
    isOpeningSettingsGui := true
    try ProcessSetPriority("Normal")    ; the engine idles at BelowNormal; building the window should not wait behind other apps
    try {
        global APP_VERSION, ErrorLogPath
        global SettingsGui, SettingsTabsCtrl, SettingsTabDefaultBanner, SettingsTabTipMap, GroupTitleTips
        global SettingsApplyBtn, SettingsHintCtrl, SettingsLastBannerText, SettingsActiveTab, HdrSwitchMap, SettingsLayout
        global UI_Dark_Mode, Debug_Log_Enabled, Debug_Log_Path, Active_HDR_Mode, Comp_Game_Auto_SDR_Enabled, lastConnectedMonitorCount
        global Primary_Auto_Enabled, OLED_HDR_SDR_Mode_Enabled, Primary_Dim_Percent, Primary_HDR_Dim_Percent, Primary_Fade_Ms
        global OLED_Refresh_Reminder_Enabled, OLED_Refresh_Reminder_Days, OLED_Refresh_Reminder_Hours, OLED_Refresh_Reminder_Minutes
        global OLED_Refresh_Popup_Monitor, OLED_Refresh_Alert_Style, OLED_Refresh_Popup_Sound, CareUiRefs, CareTabIdx
        global Dim_Sound_Enabled, Wake_Sound_Enabled, Dim_Sound_Name, Wake_Sound_Name
        global oledActiveMsSinceRefresh, primaryDimmedMs, primaryUndimmedMs, secondaryDimmedMs, secondaryUndimmedMs
        global primaryWakeCount, secondaryWakeCount, primaryDimBlackoutTriggers, secondaryDimBlackoutTriggers, scriptStartTick
        global Primary_SDR_Desktop_Sec, Primary_SDR_Normal_Sec, Primary_SDR_Comp_Sec, Primary_SDR_Paused_Sec
        global Primary_HDR_Desktop_Sec, Primary_HDR_Normal_Sec, Primary_HDR_Comp_Sec, Primary_HDR_Paused_Sec
        global Extra_Auto_Enabled, Extra_HDR_SDR_Mode_Enabled, Extra_Comp_Game_Auto_SDR
        global Extra_Dim_Percent, Extra_HDR_Dim_Percent, Extra_Fade_Ms
        global Extra_SDR_Desktop_Sec, Extra_SDR_Normal_Sec, Extra_SDR_Comp_Sec, Extra_SDR_Paused_Sec
        global Extra_HDR_Desktop_Sec, Extra_HDR_Normal_Sec, Extra_HDR_Comp_Sec, Extra_HDR_Paused_Sec
        global Desktop_Hide_Enabled, Desktop_Idle_Sec, Icon_Fade_Ms, Start_With_Windows, Start_Minimized, Hide_Tray_Icon
        global Comp_Games_List, Excluded_Processes_List, TrayMenuItems, trayListViewCtrl, trayDraftRef, trayRefreshFn
        global LiveStatusRefs, SectionTitleHwnds, LiveCountdownRedMap, LiveMutedMap

        if IsObject(SettingsGui) {
            try {
                if (initialTab >= 1) {
                    SettingsTabsCtrl.Value := initialTab
                    SetStatusBannerText(GetDefaultBannerForTab(initialTab))
                }
                SettingsGui.Show()
                SyncLiveHdrIndicators()
                StartLiveStatusTimer()
                SyncSettingsLiveRefreshTimer()
                SetTimer(SyncSettingsLiveRefreshTimer, 1000)
                return
            }
        }

        GroupTitleTips := []
        LiveStatusRefs := []
        LiveCountdownRedMap := Map()
        LiveMutedMap := Map()
        SectionTitleHwnds := Map()
        HdrSwitchMap := Map()
        monCount := GetDetectedMonitorCount()
        priIdx := MonitorGetPrimary()
        lastConnectedMonitorCount := monCount
        priHdrInfo := GetMonitorHdrInfo(priIdx)
        liveHdr := priHdrInfo.enabled
        Active_HDR_Mode := liveHdr

        extraIndices := []
        Loop monCount {
            if (A_Index != priIdx) {
                extraIndices.Push(A_Index)
            }
        }

        tabH := 680

       g := Gui("+DPIScale -MaximizeBox -MinimizeBox" ((UI_Smooth_Paint && !ThemeBackdropActive) ? " +E0x02000000" : ""), "OLED Engine")
        ApplyGuiTheme(g, UI_Dark_Mode)
        DebugLogEvent("Settings build A: window created and themed", "DEBUG")
        g.MarginX := 16
        g.MarginY := 14

        priInfo := GetMonitorHoverInfo(priIdx)
        tabNames := ["Monitor " MonitorGetPrimary()]
        SettingsTabTipMap := Map()
        SettingsTabDefaultBanner := Map()
        SettingsTabTipMap[1] := priInfo
        SettingsTabDefaultBanner[1] := priInfo

        extraTabMap := Map()
        extraInfos := []
        for mIdx in extraIndices {
            mInfo := GetMonitorHoverInfo(mIdx)
            extraInfos.Push(mInfo)
            tabNames.Push("Monitor " mIdx)
            tIdx := tabNames.Length
            extraTabMap[mIdx] := tIdx
            SettingsTabTipMap[tIdx] := mInfo
            SettingsTabDefaultBanner[tIdx] := mInfo
        }
        extraSummary := (extraInfos.Length > 0) ? JoinArray(extraInfos, "  |  ") : ""

        iconsTabIdx := tabNames.Length + 1
        tabNames.Push("General")
        SettingsTabDefaultBanner[iconsTabIdx] := ""

        presetsTabIdx := tabNames.Length + 1
        tabNames.Push("Presets")
        SettingsTabDefaultBanner[presetsTabIdx] := ""

        autoTabIdx := tabNames.Length + 1
        tabNames.Push("Automation")
        SettingsTabDefaultBanner[autoTabIdx] := ""

        hotkeysTabIdx := tabNames.Length + 1
        tabNames.Push("Hotkeys")
        SettingsTabDefaultBanner[hotkeysTabIdx] := ""

        browserTabIdx := tabNames.Length + 1
        tabNames.Push("Browser")
        SettingsTabDefaultBanner[browserTabIdx] := ""

        zonesTabIdx := tabNames.Length + 1
        tabNames.Push("Zones")
        SettingsTabDefaultBanner[zonesTabIdx] := ""

        careTabIdx := tabNames.Length + 1
        CareTabIdx := careTabIdx
        refreshStInit := GetOledRefreshStatus()
        tabNames.Push((refreshStInit.state >= 1) ? "! OLED Care" : "OLED Care")
        SettingsTabDefaultBanner[careTabIdx] := ""

        statsTabIdx := tabNames.Length + 1
        tabNames.Push("Stats")
        SettingsTabDefaultBanner[statsTabIdx] := ""

        aboutTabIdx := tabNames.Length + 1
        tabNames.Push("Help / About")
        SettingsTabDefaultBanner[aboutTabIdx] := ""

        tabs := g.AddTab3("x16 y14 w660 h" tabH " -Wrap +0x2000" (UI_Flat_Tabs ? " +0x100" : ""), tabNames)
        tabItemW := Max(72, Min(110, Floor(652 / tabNames.Length)))
        SendMessage(0x1329, 0, Round(tabItemW * A_ScreenDPI / 96) | (Round(28 * A_ScreenDPI / 96) << 16), tabs)   ; TCM_SETITEMSIZE (pixels, so scale by DPI)
        StyleControlTheme(tabs, UI_Dark_Mode)
        SettingsTabsCtrl := tabs

        ; Size the tab strip first: its width decides the width of everything inside the tabs.
        rcLastTab := Buffer(16, 0)
        SendMessage(0x130A, tabNames.Length - 1, rcLastTab, tabs.Hwnd)   ; TCM_GETITEMRECT
        dpiScale := A_ScreenDPI / 96
        exactTabW := Max(522, Round(NumGet(rcLastTab, 8, "Int") / dpiScale) + 4)
        tabs.Move(, , exactTabW)
        if UI_Flat_Tabs {
            ; Windows draws a square outline around every tab and a frame around the page, outside our rounded pills.
            ; Clip the control to the union of the pill shapes only, so none of that native drawing can show.
            ; The page contents are separate sibling controls, so they are unaffected.
            hRgn := DllCall("gdi32\CreateRectRgn", "Int", 0, "Int", 0, "Int", 0, "Int", 0, "Ptr")
            Loop tabNames.Length {
                rci := Buffer(16, 0)
                SendMessage(0x130A, A_Index - 1, rci, tabs.Hwnd)    ; TCM_GETITEMRECT
                pillRgn := DllCall("gdi32\CreateRoundRectRgn", "Int", NumGet(rci, 0, "Int") + 2, "Int", NumGet(rci, 4, "Int") + 2
                    , "Int", NumGet(rci, 8, "Int") - 1, "Int", NumGet(rci, 12, "Int") - 2, "Int", 15, "Int", 15, "Ptr")    ; [tab-line] bottom pulled up 2 px so Windows' own line under each tab is clipped away
                DllCall("gdi32\CombineRgn", "Ptr", hRgn, "Ptr", hRgn, "Ptr", pillRgn, "Int", 2)    ; RGN_OR
                DllCall("gdi32\DeleteObject", "Ptr", pillRgn)
            }
            DllCall("user32\SetWindowRgn", "Ptr", tabs.Hwnd, "Ptr", hRgn, "Int", 1)    ; Windows owns the region now
        }
        SetSettingsLayout(exactTabW)
        lay := SettingsLayout

        ; --------------------------------------------------------------------------
        ; TAB 1: MONITOR 1   (layout: BuildPrimaryMonitorTab in Monitors.ahk; the controls it returns are unpacked below)
        ; --------------------------------------------------------------------------
        ; GUI -> logic: Monitor 1 tab (layout: BuildPrimaryMonitorTab in Monitors.ahk). Behaviour is in IdleEngine.ahk, DimLevels.ahk, MonitorOverlays.ahk, HdrControl.ahk, Wake.ahk (see GUI -> SCRIPT MAP)
        priCtl := BuildPrimaryMonitorTab(g, tabs, lay, priIdx, priHdrInfo, liveHdr)
        chkPriAuto := priCtl.chkPriAuto
        ddlPriWake := priCtl.ddlPriWake
        chkPriWakeAll := priCtl.chkPriWakeAll
        chkPriGentle := priCtl.chkPriGentle
        chkHdrSdr := priCtl.chkHdrSdr
        chkCompSdr := priCtl.chkCompSdr
        sldPriDark := priCtl.sldPriDark
        sldPriHdrDark := priCtl.sldPriHdrDark
        sldPriFade := priCtl.sldPriFade
        edtSdrDesk := priCtl.edtSdrDesk
        edtSdrNorm := priCtl.edtSdrNorm
        edtSdrComp := priCtl.edtSdrComp
        edtSdrPause := priCtl.edtSdrPause
        edtHdrDesk := priCtl.edtHdrDesk
        edtHdrNorm := priCtl.edtHdrNorm
        edtHdrComp := priCtl.edtHdrComp
        edtHdrPause := priCtl.edtHdrPause

        ; --------------------------------------------------------------------------
        ; OPTIONAL TABS: MONITOR 2, 3, 4, 5+ (IDENTICAL LAYOUT PER CONNECTED MONITOR)
        ; --------------------------------------------------------------------------
        extraMonTabCtrls := Map()
        for mIdx in extraIndices {
            extraMonTabCtrls[mIdx] := BuildExtraMonitorTab(g, tabs, extraTabMap[mIdx], mIdx, UI_Dark_Mode)
        }

        ; --------------------------------------------------------------------------
        ; TAB: OLED CARE   (layout: BuildOledCareTab in OledCare.ahk; the controls it returns are unpacked below)
        ; --------------------------------------------------------------------------
        careCtl := BuildOledCareTab(g, tabs, lay, careTabIdx, priIdx)
        chkCareTbar := careCtl.chkCareTbar
        chkCursorHide := careCtl.chkCursorHide
        chkDeskHide := careCtl.chkDeskHide
        chkDimSound := careCtl.chkDimSound
        chkRefreshRem := careCtl.chkRefreshRem
        chkWakeSound := careCtl.chkWakeSound
        ddlAlertStyle := careCtl.ddlAlertStyle
        ddlDimSound := careCtl.ddlDimSound
        ddlPopupMon := careCtl.ddlPopupMon
        ddlPopupSound := careCtl.ddlPopupSound
        ddlWakeSound := careCtl.ddlWakeSound
        edtDeskIdle := careCtl.edtDeskIdle
        edtRefreshDays := careCtl.edtRefreshDays
        edtRefreshHours := careCtl.edtRefreshHours
        edtRefreshMins := careCtl.edtRefreshMins
        sldIconFade := careCtl.sldIconFade
        sldSoundVol := careCtl.sldSoundVol
        syncDeskHideState := careCtl.syncDeskHideState
        syncRefreshRemState := careCtl.syncRefreshRemState
        txtSoundVol := careCtl.txtSoundVol

        ; --------------------------------------------------------------------------
        ; TAB: GENERAL / ICONS, MENU & GAMES   (layout: BuildGeneralTab in GeneralTab.ahk; the controls it returns are unpacked below)
        ; --------------------------------------------------------------------------
        ; GUI -> logic: General tab (layout: BuildGeneralTab in GeneralTab.ahk). AppLifecycle.ahk (start with Windows); lists: SettingsStore.ahk + WindowContext.ahk
        generalCtl := BuildGeneralTab(g, tabs, lay, iconsTabIdx)
        chkDarkMode := generalCtl.chkDarkMode
        chkHideTray := generalCtl.chkHideTray
        chkShareNever := generalCtl.chkShareNever
        chkStartMin := generalCtl.chkStartMin
        chkStartWin := generalCtl.chkStartWin
        edtBrowsers := generalCtl.edtBrowsers
        edtCompGames := generalCtl.edtCompGames
        edtExcludedProcs := generalCtl.edtExcludedProcs
        edtMediaPlayers := generalCtl.edtMediaPlayers

        ; --------------------------------------------------------------------------
        ; TAB: STATS   (layout: BuildStatsTab in OledCare.ahk; the controls it returns are unpacked below)
        ; --------------------------------------------------------------------------
        statsCtl := BuildStatsTab(g, tabs, lay, statsTabIdx, priInfo, monCount, extraIndices, extraSummary, extraTabMap)
        chkDebugLog := statsCtl.chkDebugLog
        edtDbgLogPath := statsCtl.edtDbgLogPath

        ; --------------------------------------------------------------------------
        ; TAB: HOTKEYS   (layout: BuildHotkeysTab in Hotkeys.ahk; the control it returns is unpacked below)
        ; --------------------------------------------------------------------------
        hotkeysCtl := BuildHotkeysTab(g, tabs, lay, hotkeysTabIdx, monCount, priIdx, presetsTabIdx, browserTabIdx, zonesTabIdx)
        hkControlsMap := hotkeysCtl.hkControlsMap

        ; --------------------------------------------------------------------------
        ; TAB: HELP / ABOUT
        ; --------------------------------------------------------------------------
        ; Give every tab except Help / About a little more room under the tab strip.
        for padCtl in g {
            if (padCtl.Hwnd = tabs.Hwnd) {
                continue
            }
            try {
                padCtl.GetPos(, &padY)
                padCtl.Move(, padY + 10)
            }
        }

        ; GUI -> logic: Help / About tab (layout: BuildAboutTab in AboutTab.ahk). Logging.ahk (error log button), Updater.ahk (update check)
        BuildAboutTab(g, tabs, lay, aboutTabIdx, tabH)

        tabs.UseTab()

        startTab := (initialTab >= 1 && initialTab <= tabNames.Length) ? initialTab : 1
        tabs.Value := startTab
        SettingsActiveTab := startTab

        bannerY := 14 + tabH + 6
        buttonsY := bannerY + 26

        SettingsLastBannerText := ""
        hintBar := g.AddText("x16 y" bannerY " w" exactTabW " +0x100", "")
        hintBar.SetFont("s9 " (UI_Dark_Mode ? "cFFFFFF" : "c000000"), "Segoe UI")
        SettingsHintCtrl := hintBar
        SetStatusBannerText(GetDefaultBannerForTab(startTab))

        tabs.OnNotify(-552, TabSelChanging)    ; TCN_SELCHANGING
        tabs.OnEvent("Change", (*) => (
            StartTabPill(SettingsActiveTab, tabs.Value),
            SettingsActiveTab := tabs.Value,
            SetStatusBannerText(GetDefaultBannerForTab(tabs.Value))
        ))

        btnStartX := 16 + exactTabW - 306
        txtGuiVer := g.AddText("x16 y" (buttonsY + 7) " w60 +0x100", "v" APP_VERSION)
        StyleControlTheme(txtGuiVer, UI_Dark_Mode, true)

        btnApply := g.AddButton("x" btnStartX " y" buttonsY " w96 h30 Disabled", "Apply")
        btnSave  := g.AddButton("x+8 yp w108 h30 Default", "Save && Close")
        btnQuit  := g.AddButton("x+8 yp w86 h30", "Cancel")
        StyleControlTheme(btnApply, UI_Dark_Mode)
        StyleControlTheme(btnSave, UI_Dark_Mode)
        StyleControlTheme(btnQuit, UI_Dark_Mode)
        SettingsApplyBtn := btnApply
        resetStore := TabResetStore()
        resetStore.Clear()
        genUi := {hideTray: chkHideTray, startWin: chkStartWin, startMin: chkStartMin, share: chkShareNever, comp: edtCompGames
            , excluded: edtExcludedProcs, players: edtMediaPlayers, browsers: edtBrowsers}
        careUi := {deskHide: chkDeskHide, cursorHide: chkCursorHide, deskIdle: edtDeskIdle, remind: chkRefreshRem
            , days: edtRefreshDays, hours: edtRefreshHours, mins: edtRefreshMins, style: ddlAlertStyle
            , popupSound: ddlPopupSound, popupMon: ddlPopupMon, dimChk: chkDimSound, wakeChk: chkWakeSound
            , dimSound: ddlDimSound, wakeSound: ddlWakeSound, volume: sldSoundVol, volumeTxt: txtSoundVol
            , syncDesk: syncDeskHideState, syncRemind: syncRefreshRemState}
        resetStore[iconsTabIdx] := {name: "General", fn: ResetGeneralTab.Bind(genUi)
            , note: "Resets startup options, app lists and the tray menu. The app lists are cleared. Theme and Run as administrator stay as they are."}
        resetStore[careTabIdx] := {name: "OLED Care", fn: ResetCareTab.Bind(careUi)
            , note: "Resets icons and cursor, pixel refresh reminder, sounds and taskbar. Long-idle display off and stats stay as they are."}
        resetStore[zonesTabIdx] := {name: "Zones", fn: ResetZonesTab
            , note: "Turns zones off and resets dim level and fade. Your drawn zones are kept."}
        resetStore[autoTabIdx] := {name: "Automation", fn: ResetAutomationTab
            , note: "Turns automation off and resets the exit delay. Your games, apps and file paths are kept."}
        btnResetTab := g.AddButton("x84 y" buttonsY " w130 h30", "Reset This Tab")
        StyleControlTheme(btnResetTab, UI_Dark_Mode)
        btnResetTab.OnEvent("Click", (*) => ResetCurrentTab(tabs.Value))
        UpdateResetTabButton(btnResetTab, startTab)
        tabs.OnEvent("Change", (*) => UpdateResetTabButton(btnResetTab, tabs.Value))

          collectAndApply := (closeAfter) => (
            SetSoundSelections(ddlDimSound.Text, ddlWakeSound.Text),
            SetWakeMode(MonitorGetPrimary(), ddlPriWake.Value),
            SetWakeAllMonitors(chkPriWakeAll.Value),
            SetGentleDim(MonitorGetPrimary(), chkPriGentle.Value),
            CommitBrowserTab(),
            NeverDim.SetShare(chkShareNever.Value),
            ZoneDimming.ApplyAndSave(),
            PanelZones.ApplyAndSave(),
            TaskbarDimming.ApplyAndSave(),
            CommitSettingsFromGui(
                closeAfter,
                chkDarkMode.Value, chkDebugLog.Value, edtDbgLogPath.Value,
                chkPriAuto.Value, (priCtl.hdrSupported ? chkHdrSdr.Value : OLED_HDR_SDR_Mode_Enabled), (priCtl.hdrSupported ? chkCompSdr.Value : Comp_Game_Auto_SDR_Enabled), QueryWindowsPrimaryHdrState(), sldPriDark.Value, sldPriHdrDark.Value, sldPriFade.Value,
                chkRefreshRem.Value, edtRefreshDays.Value, edtRefreshHours.Value, edtRefreshMins.Value,
                ddlPopupMon.Value, ddlAlertStyle.Text, ddlPopupSound.Text,
                chkDimSound.Value, chkWakeSound.Value, sldSoundVol.Value,
                edtSdrDesk.Value, edtSdrNorm.Value, edtSdrComp.Value, edtSdrPause.Value,
                edtHdrDesk.Value, edtHdrNorm.Value, edtHdrComp.Value, edtHdrPause.Value,
             extraMonTabCtrls,
                chkDeskHide.Value, chkCursorHide.Value, edtDeskIdle.Value, sldIconFade.Value,
                chkStartWin.Value, chkStartMin.Value, chkCareTbar.Value,
                edtCompGames.Value, edtExcludedProcs.Value, trayDraftRef, hkControlsMap,
                edtMediaPlayers.Value, edtBrowsers.Value, chkHideTray.Value
            )
        )

        btnApply.OnEvent("Click", (*) => collectAndApply(false))
        btnSave.OnEvent("Click", (*) => collectAndApply(true))
        btnQuit.OnEvent("Click", CloseSettingsGuiFaded)
        g.OnEvent("Close", CloseSettingsGuiFaded)
        g.OnEvent("Escape", CloseSettingsGuiFaded)

        SettingsGui := g
        DebugLogEvent("Settings build B: all controls built, about to show", "DEBUG")
        ; the window is shown BEFORE its live-update timers are armed, so none of them can fire in the middle of Show
        ShowWithFade(g, "AutoSize Center", 70)
        FitSettingsToScreen(g)
        SetTimer(SyncLiveHdrIndicators, 1500)
        StartLiveStatusTimer()
        SetTimer(PollHoverTooltip, 80)
        SyncSettingsLiveRefreshTimer()
        SetTimer(SyncSettingsLiveRefreshTimer, 1000)
        SetTimer(StatsTabLiveTick, 1000)    ; Stats tab numbers (armed after Show, like the timers above)
} catch as err {
        try DebugLogEvent(Format("OpenSettingsGui error: {} ({}:{})", err.Message, err.File, err.Line), "ERROR")
        MsgBox(Format("OpenSettingsGui failed:`n{}`n{}:{}", err.Message, err.File, err.Line), "OLED Engine", "Icon!")
    } finally {
        isOpeningSettingsGui := false
        try ProcessSetPriority("BelowNormal")
    }
}

; ---- Settings window on small / high-DPI screens: if it is taller than the work area, shrink it and add a scroll bar ----
SettingsScrollState() {
    static s := {hwnd: 0, pos: 0, content: 0, page: 0}
    return s
}

FitSettingsToScreen(g) {
    s := SettingsScrollState()
    s.hwnd := 0, s.pos := 0
    hwnd := g.Hwnd
    mi := Buffer(40, 0)
    NumPut("UInt", 40, mi)
    hMon := DllCall("MonitorFromWindow", "Ptr", hwnd, "UInt", 2, "Ptr")
    if !DllCall("GetMonitorInfoW", "Ptr", hMon, "Ptr", mi)
        return
    workL := NumGet(mi, 20, "Int"), workT := NumGet(mi, 24, "Int"), workB := NumGet(mi, 32, "Int")
    rc := Buffer(16, 0)
    DllCall("GetWindowRect", "Ptr", hwnd, "Ptr", rc)
    w := NumGet(rc, 8, "Int") - NumGet(rc, 0, "Int")
    h := NumGet(rc, 12, "Int") - NumGet(rc, 4, "Int")
    if (h <= workB - workT)
        return
    DllCall("GetClientRect", "Ptr", hwnd, "Ptr", rc)
    s.content := NumGet(rc, 12, "Int")
    g.Opt("+0x200000")    ; WS_VSCROLL
    w += DllCall("GetSystemMetrics", "Int", 2)
    x := Max(workL, workL + (NumGet(mi, 28, "Int") - workL - w) // 2)
    DllCall("SetWindowPos", "Ptr", hwnd, "Ptr", 0, "Int", x, "Int", workT, "Int", w, "Int", workB - workT, "UInt", 0x34)
    DllCall("GetClientRect", "Ptr", hwnd, "Ptr", rc)
    s.page := NumGet(rc, 12, "Int")
    s.hwnd := hwnd
    SettingsScrollTo(0)
}

SettingsScrollTo(newPos) {
    global SettingsGui
    s := SettingsScrollState()
    if (!s.hwnd || !IsObject(SettingsGui))
        return
    newPos := Max(0, Min(s.content - s.page, newPos))
    delta := s.pos - newPos
    s.pos := newPos
    if delta {
        ; SW_SCROLLCHILDREN (0x1) | SW_INVALIDATE (0x2) | SW_ERASE (0x4) shifts only direct children of s.hwnd,
        ; keeping Tab3 internal tab-page child coordinates intact.
        DllCall("ScrollWindowEx", "Ptr", s.hwnd, "Int", 0, "Int", delta, "Ptr", 0, "Ptr", 0, "Ptr", 0, "Ptr", 0, "UInt", 0x7)
        DllCall("RedrawWindow", "Ptr", s.hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x185)
    }
    si := Buffer(28, 0)
    NumPut("UInt", 28, "UInt", 0x7, "Int", 0, "Int", s.content - 1, "UInt", s.page, "Int", s.pos, si)
    DllCall("SetScrollInfo", "Ptr", s.hwnd, "Int", 1, "Ptr", si, "Int", 1)
}

OnSettingsVScroll(wParam, lParam, msg, hwnd) {
    s := SettingsScrollState()
    if (lParam || !s.hwnd || hwnd != s.hwnd)
        return
    code := wParam & 0xFFFF
    if (code = 0)
        SettingsScrollTo(s.pos - 40)
    else if (code = 1)
        SettingsScrollTo(s.pos + 40)
    else if (code = 2)
        SettingsScrollTo(s.pos - s.page)
    else if (code = 3)
        SettingsScrollTo(s.pos + s.page)
    else if (code = 4 || code = 5) {
        si := Buffer(28, 0)
        NumPut("UInt", 28, "UInt", 0x10, si)    ; SIF_TRACKPOS
        DllCall("GetScrollInfo", "Ptr", s.hwnd, "Int", 1, "Ptr", si)
        SettingsScrollTo(NumGet(si, 24, "Int"))
    }
    return 0
}

OnSettingsWheel(wParam, lParam, msg, hwnd) {
    s := SettingsScrollState()
    if (!s.hwnd || DllCall("GetAncestor", "Ptr", hwnd, "UInt", 2, "Ptr") != s.hwnd)
        return
    cls := ""
    try cls := WinGetClass("ahk_id " hwnd)
    if RegExMatch(cls, "i)ListView|ListBox|ComboBox|RichEdit|trackbar")
        return    ; these scroll themselves
    delta := (wParam >> 16) & 0xFFFF
    SettingsScrollTo(s.pos + ((delta > 0x7FFF) ? 60 : -60))
    return 0
}

OnMouseMoveMsg(wParam, lParam, msg, hwnd) {
    global isDraggingTrayRow, SettingsTabsCtrl
    try {
        if (IsObject(SettingsTabsCtrl) && hwnd = SettingsTabsCtrl.Hwnd) {
            StartTabHoverAnim()
        }
    }
    if !isDraggingTrayRow {
        return
    }
    targetRow := HitTestTrayListViewRow()
    if (targetRow >= 1) {
        SetTrayDropHighlight(targetRow)
    }
}


SyncSettingsLiveRefreshTimer(*) {
    if IsScriptWindowDrag() {    ; [smooth-2]
        return
    }
    global SettingsGui, CareUiRefs, oledActiveMsSinceRefresh
    if (!IsObject(SettingsGui) || !CareUiRefs.Has("hoursTxt") || !IsObject(CareUiRefs["hoursTxt"])) {
        SetTimer(SyncSettingsLiveRefreshTimer, 0)
        return
    }

    try CareUiRefs["hoursTxt"].Text := "Active time since refresh: " FormatDuration(oledActiveMsSinceRefresh)
}

CloseSettingsGui(*) {
    BrowserTabClosed()
    try NeverDim.CloseDlg()
    global SettingsGui, SettingsTabsCtrl, SettingsTabDefaultBanner, SettingsTabTipMap, GroupTitleTips, HdrSwitchMap, CareUiRefs
    global SettingsApplyBtn, SettingsHintCtrl, SettingsLastBannerText, isDraggingTrayRow, dragTraySourceRow, lastHoveredKey
    global LiveStatusRefs, lastIconEnforceTick, LiveCountdownRedMap, LiveMutedMap, DebugLogChkCtrl
    DebugLogChkCtrl := ""
    StopLiveStatusTimer()
    SetTimer(StatsTabLiveTick, 0)
    SetTimer(SyncLiveHdrIndicators, 0)
    SetTimer(SyncSettingsLiveRefreshTimer, 0)
    SetTimer(TabPillTick, 0)
    SetTimer(TabHoverTick, 0)
    pillSt := TabPillState()
    pillSt.timerOn := false
    pillSt.anim := false
    hovSt := TabHoverState()
    hovSt.timerOn := false
    hovSt.prog.Clear()
    TabAnimBoostSet("pill", false)
    TabAnimBoostSet("hover", false)
    if isDraggingTrayRow {
        DllCall("ReleaseCapture")
    }
    SetTrayDropHighlight(0)
    isDraggingTrayRow := false
    dragTraySourceRow := 0
    lastHoveredKey := ""
    GroupTitleTips := []
    LiveStatusRefs := []
    LiveCountdownRedMap := Map()
    LiveMutedMap := Map()
    HdrSwitchMap := Map()
    CareUiRefs := Map()
    SettingsTabsCtrl := ""
    SettingsTabDefaultBanner := Map()
    SettingsTabTipMap := Map()
  ZoneDimming.DiscardDraft()
  PanelZones.DiscardDraft()
  TaskbarDimming.DiscardDraft()
    SettingsApplyBtn := ""
    SettingsHintCtrl := ""
    SettingsLastBannerText := ""
    ToolTip()
    if IsObject(SettingsGui) {
BackdropSetCachedMode(SettingsGui.Hwnd, "")
        try SettingsGui.Destroy()
    }
    SettingsGui := ""
    scrollSt := SettingsScrollState()
    scrollSt.hwnd := 0
    scrollSt.pos := 0
    global HoverTipMap
    deadTips := []
    for h, _ in HoverTipMap {
        if !DllCall("IsWindow", "Ptr", h) {
            deadTips.Push(h)
        }
    }
    for h in deadTips {
        HoverTipMap.Delete(h)
    }
    ; [hide-fix-4] Closing the window hands focus back to the desktop. Re-assert the hidden cursor / desktop icons right away
    ; instead of waiting for the next timer tick.
 try {
        RegisterAllHotkeys()
        UpdateCursorVisibility()
        lastIconEnforceTick := 0
        EnforceDesktopIconAlpha()
    }
}

; GUI -> logic: Apply / OK handler. Storing the values: SettingsStore.ahk
CommitSettingsFromGui(
    closeAfter,
    darkMode, debugLog, debugLogPath,
    priAuto, hdrSdrMode, compAutoSdr, activeHdr, priDark, priHdrDark, priFade,
    refreshRem, refreshDays, refreshHours, refreshMins,
    popupMon, alertStyle, popupSound,
    dimSound, wakeSound, soundVolStep,
    sdrDesk, sdrNorm, sdrComp, sdrPause,
    hdrDesk, hdrNorm, hdrComp, hdrPause,
   extraMonTabCtrls,
    deskHide, cursorHide, deskIdle, iconFade,
    startWin, startMin, tbarAutoHide,
    compList, exclList, trayItemsDraft, hkControlsMap,
    mediaList?, browserList?, hideTray?
) {
    global Desktop_Hide_Enabled, Desktop_Idle_Sec, Icon_Fade_Ms, Start_With_Windows, Start_Minimized, Hide_Tray_Icon
    global Taskbar_AutoHide_Enabled
    global UI_Dark_Mode, Debug_Log_Enabled, Debug_Log_Path, DefaultDebugLogPath, SettingsTabsCtrl
    global Primary_Auto_Enabled, OLED_HDR_SDR_Mode_Enabled, Comp_Game_Auto_SDR_Enabled, Active_HDR_Mode, cachedHdrState, lastHdrCheckTick
    global Primary_Dim_Percent, Primary_HDR_Dim_Percent, Primary_Dim_Alpha, Primary_HDR_Dim_Alpha, Primary_Fade_Ms
    global OLED_Refresh_Reminder_Enabled, OLED_Refresh_Reminder_Days, OLED_Refresh_Reminder_Hours, OLED_Refresh_Reminder_Minutes
    global OLED_Refresh_Popup_Monitor, OLED_Refresh_Alert_Style, OLED_Refresh_Popup_Sound
    global Dim_Sound_Enabled, Wake_Sound_Enabled, Dim_Sound_Name, Wake_Sound_Name, Sound_Volume_Step
    global Primary_SDR_Desktop_Sec, Primary_SDR_Normal_Sec, Primary_SDR_Comp_Sec, Primary_SDR_Paused_Sec
    global Primary_HDR_Desktop_Sec, Primary_HDR_Normal_Sec, Primary_HDR_Comp_Sec, Primary_HDR_Paused_Sec
    global Extra_Auto_Enabled, Extra_HDR_SDR_Mode_Enabled, Extra_Comp_Game_Auto_SDR
    global Extra_Dim_Percent, Extra_HDR_Dim_Percent, Extra_Dim_Alpha, Extra_HDR_Dim_Alpha, Extra_Fade_Ms
    global Extra_SDR_Desktop_Sec, Extra_SDR_Normal_Sec, Extra_SDR_Comp_Sec, Extra_SDR_Paused_Sec
    global Extra_HDR_Desktop_Sec, Extra_HDR_Normal_Sec, Extra_HDR_Comp_Sec, Extra_HDR_Paused_Sec
    global Comp_Games_List, Excluded_Processes_List, TrayMenuItems, Tray_Menu_Config, lastCompCheckTick, lastExcludedCheckTick
    global Media_Players_List, Browsers_List
    global isAutoPrimaryDimmed, isManualBlackoutOn, isManualPrimaryDimOn, isAutoExtraDimmed, isManualExtraDimOn, manualExtraMonSet, extraMonDimmedSet, extraMonPreDimSet, MAX_MONITORS
    global ThemeRebuilding

    savedTab := 1
    if IsObject(SettingsTabsCtrl) {
        try savedTab := SettingsTabsCtrl.Value
    }

    prevDark := UI_Dark_Mode
    UI_Dark_Mode := !!darkMode    
    Debug_Log_Enabled := !!debugLog
    cleanLogPath := Trim(debugLogPath)
    Debug_Log_Path := (cleanLogPath = "" || StrLower(cleanLogPath) = StrLower(DefaultDebugLogPath)) ? "" : cleanLogPath
    ApplyMenuTheme(UI_Dark_Mode)

    Primary_Auto_Enabled          := !!priAuto
    OLED_HDR_SDR_Mode_Enabled     := !!hdrSdrMode
    Comp_Game_Auto_SDR_Enabled    := !!compAutoSdr
    Active_HDR_Mode               := !!activeHdr
    cachedHdrState                := Active_HDR_Mode
    lastHdrCheckTick              := A_TickCount

    Primary_Dim_Percent           := Max(0, Min(100, Integer(priDark)))
    Primary_HDR_Dim_Percent       := Max(0, Min(100, Integer(priHdrDark)))
    Primary_Dim_Alpha             := Round(Primary_Dim_Percent * 2.55)
    Primary_HDR_Dim_Alpha         := Round(Primary_HDR_Dim_Percent * 2.55)
    Primary_Fade_Ms               := Max(0, Min(2000, Integer(priFade)))

    OLED_Refresh_Reminder_Enabled := !!refreshRem
    OLED_Refresh_Reminder_Days    := BrowserNum(refreshDays, 0, 0, 365)
    OLED_Refresh_Reminder_Hours   := BrowserNum(refreshHours, 1, 0, 23)
    OLED_Refresh_Reminder_Minutes := BrowserNum(refreshMins, 30, 0, 59)
    OLED_Refresh_Popup_Monitor    := BrowserNum(popupMon, 1, 1, MAX_MONITORS)
    OLED_Refresh_Alert_Style      := (alertStyle = "Notification") ? "Notification" : "Popup"
    OLED_Refresh_Popup_Sound      := (popupSound != "") ? popupSound : "None"

    Dim_Sound_Enabled             := !!dimSound
    Wake_Sound_Enabled            := !!wakeSound
    Sound_Volume_Step             := BrowserNum(soundVolStep, 2, 0, 3)

    Primary_SDR_Desktop_Sec       := BrowserNum(sdrDesk,  23, 0, 3600)
    Primary_SDR_Normal_Sec        := BrowserNum(sdrNorm,  35, 0, 3600)
    Primary_SDR_Comp_Sec          := BrowserNum(sdrComp,  45, 0, 3600)
    Primary_SDR_Paused_Sec        := BrowserNum(sdrPause, 10, 0, 3600)
    Primary_HDR_Desktop_Sec       := BrowserNum(hdrDesk,  15, 0, 3600)
    Primary_HDR_Normal_Sec        := BrowserNum(hdrNorm,  23, 0, 3600)
    Primary_HDR_Comp_Sec          := BrowserNum(hdrComp,  23, 0, 3600)
    Primary_HDR_Paused_Sec        := BrowserNum(hdrPause, 10, 0, 3600)

    for mIdx, mc in extraMonTabCtrls {
        SetExtraMonSetting(mIdx, "Auto",          mc.chkAuto.Value)
        SetWakeMode(mIdx, mc.ddlWake.Value)
        SetWakeAllMonitors(mc.chkWakeAll.Value)
        SetGentleDim(mIdx, mc.chkGentle.Value)
        ; When HDR is not reported as supported the checkboxes are disabled and unchecked, so keep the saved values
        if mc.hdrSupported {
            SetExtraMonSetting(mIdx, "HdrSdrMode",    mc.chkHdrSdr.Value)
            SetExtraMonSetting(mIdx, "CompAutoSdr",   mc.chkCompSdr.Value)
        }
        SetExtraMonSetting(mIdx, "DimPercent",    mc.sldDark.Value)
        SetExtraMonSetting(mIdx, "HdrDimPercent", mc.sldHdrDark.Value)
        SetExtraMonSetting(mIdx, "FadeMs",        mc.sldFade.Value)
        SetExtraMonSetting(mIdx, "SdrDesk",       BrowserNum(mc.edtSdrDesk.Value, 15, 0, 3600))
        SetExtraMonSetting(mIdx, "SdrNorm",       BrowserNum(mc.edtSdrNorm.Value, 5, 0, 3600))
        SetExtraMonSetting(mIdx, "SdrComp",       BrowserNum(mc.edtSdrComp.Value, 5, 0, 3600))
        SetExtraMonSetting(mIdx, "SdrPause",      BrowserNum(mc.edtSdrPause.Value, 10, 0, 3600))
        SetExtraMonSetting(mIdx, "HdrDesk",       BrowserNum(mc.edtHdrDesk.Value, 15, 0, 3600))
        SetExtraMonSetting(mIdx, "HdrNorm",       BrowserNum(mc.edtHdrNorm.Value, 5, 0, 3600))
        SetExtraMonSetting(mIdx, "HdrComp",       BrowserNum(mc.edtHdrComp.Value, 5, 0, 3600))
        SetExtraMonSetting(mIdx, "HdrPause",      BrowserNum(mc.edtHdrPause.Value, 10, 0, 3600))
    }

Desktop_Hide_Enabled          := !!deskHide
    SetCursorHideEnabled(!!cursorHide)
    Desktop_Idle_Sec              := BrowserNum(deskIdle, 5, 0, 3600)
    Icon_Fade_Ms                  := Max(0, Min(2000, Integer(iconFade)))
    Start_With_Windows            := !!startWin
    Start_Minimized               := !!startMin
    if IsSet(hideTray) {
        Hide_Tray_Icon            := !!hideTray    ; [hide-tray] applied by RegisterUtilityHotkeys (CommitUtilityHotkeys below)
    }
       wasTbarAutoHide := Taskbar_AutoHide_Enabled
    Taskbar_AutoHide_Enabled      := !!tbarAutoHide
    SyncStartupRegistry(Start_With_Windows)
    SyncWindowsTaskbarAutoHide(PresetTaskbarTarget())
    ; Unticking the box must always bring the taskbar back, even if the script did not turn auto-hide on itself
    if (wasTbarAutoHide && !Taskbar_AutoHide_Enabled && !PresetTaskbarTarget() && QueryWindowsTaskbarAutoHide()) {
        SetWindowsTaskbarAutoHide(false)
    }

    Comp_Games_List               := Trim(StrReplace(StrReplace(compList, "`r", ""), "`n", " "))
    lastCompCheckTick             := 0
    ParseCompGamesList()

    Excluded_Processes_List       := Trim(StrReplace(StrReplace(exclList, "`r", ""), "`n", " "))
    lastExcludedCheckTick         := 0
    ParseExcludedProcessesList()

    if (IsSet(mediaList) && IsSet(browserList)) {
        Media_Players_List        := CleanExeList(mediaList)
        Browsers_List             := CleanExeList(browserList)
        ParseMediaBrowserLists()
    }

    for mIdx, hkCtrl in hkControlsMap {
        SetMonitorHotkeyVar(mIdx, hkCtrl.Value)
    }
    CommitUtilityHotkeys()    ; registers monitor hotkeys first, then utility hotkeys so OpenSettings is never clobbered

    TrayMenuItems := CloneTrayItems(trayItemsDraft)
    Tray_Menu_Config := SerializeTrayItems(TrayMenuItems)

    DebugLogEvent("Apply step 1/6: saving settings to script", "DEBUG")
    SaveSettingsToScript()
    DebugLogEvent("Apply step 2/6: saving presets", "DEBUG")
    SavePresetsToIni()
    DebugLogEvent("Apply step 3/6: applying automation changes", "DEBUG")
    try ApplyAutomationChanges()
    DebugLogEvent("Apply step 4/6: saving OLED care state", "DEBUG")
    SaveOledCareState()
    UpdateTrayRefreshVisuals()    ; [flicker-fix] not forced: the tray icon is only reset when its state really changed
    DebugLogEvent("Apply step 5/6: rebuilding tray menu", "DEBUG")
    SetupTrayMenu()
    DebugLogEvent("Apply step 6/6: resetting idle timers", "DEBUG")
    ResetAllIdleTimers()
    DebugLogEvent("Settings saved - Monitor 1 auto-dim " OnOff(Primary_Auto_Enabled) ", other monitors auto-dim " OnOff(IsAnyExtraMonAutoEnabled()) ", theme " (UI_Custom_Color != "" ? ("custom #" UI_Custom_Color) : (UI_Dark_Mode ? "dark" : "light")))

    activePrimaryAlphaCap := GetActivePrimaryDimAlpha()
    if (!isManualBlackoutOn) {
        if (isAutoPrimaryDimmed || isManualPrimaryDimOn) {
            StartPrimaryOverlayFade(activePrimaryAlphaCap)
        }
    }
        if (!Cursor_Hide_Enabled) {
        SetCursorIdleHidden(false)
    }
    if (!Desktop_Hide_Enabled) {
        SetDesktopIconsTarget(true)
    }
    activeExtraAlphaCap := GetActiveExtraDimAlpha()
    if ((!IsAnyExtraMonAutoEnabled() || activeExtraAlphaCap = 0) && (isAutoExtraDimmed || extraMonPreDimSet.Count > 0) && manualExtraMonSet.Count = 0) {
        isAutoExtraDimmed := false
        extraMonDimmedSet := Map()
        extraMonPreDimSet := Map()
        StartExtraFade(0)
    } else if (isAutoExtraDimmed || isManualExtraDimOn || manualExtraMonSet.Count > 0) {
        StartExtraFade(activeExtraAlphaCap)
    }
    UpdateCursorVisibility()

    if closeAfter {
        PulseApplyButton()
        SetTimer(CloseSettingsGuiFaded, -200)    ; let the "saved" pulse show, then fade out
    } else if (prevDark != UI_Dark_Mode) {
        ; [flicker-fix] same no-fade rebuild as the live theme toggle (a window faded in from alpha 0 pops its contents in late)
        ThemeRebuilding := true
        try {
            CloseSettingsGui()
            OpenSettingsGui(savedTab)
        } finally {
            ThemeRebuilding := false
        }
        SetTimer(RepaintThemedWindows, -80)
    } else {
        ; [flicker-fix] Only the Apply button changes state here; repainting the whole window caused a visible flash.
        SetSettingsClean()
        PulseApplyButton()
    }
}



; ==============================================================================
; 8. TRAY MENU & LIVE PREVIEWS
; ==============================================================================



; ==============================================================================
; TRAY "PRESETS" SUBMENU - hover to see every saved preset, click one to switch to it (the active one is ticked)
; ==============================================================================







; ==============================================================================
; 9. MAIN IDLE ENGINE (PER-MONITOR 3–5 OVERRIDES & EXCLUSION LIST SUPPORT)
; ==============================================================================
;   -> this section now lives in: scripts\Monitors.ahk, scripts\Wake.ahk, scripts\IdleEngine.ahk, scripts\DesktopIcons.ahk, scripts\Cursor.ahk

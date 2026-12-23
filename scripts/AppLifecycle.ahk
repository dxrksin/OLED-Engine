; ==============================================================================
; AppLifecycle.ahk  -  Start-with-Windows registry entry, session lock / unlock hook, clean-up on exit
;
; Part of OLED Engine. Included by OLED_Engine.ahk (see its "FEATURE MODULES" block);
; do not run this file on its own. The code below was moved out of OLED_Engine.ahk unchanged.
;
; Functions (12):
;   RegisterSessionLockHook, UnregisterSessionLockHook, OnSessionChangeMsg, HasStartupArg,
;   SyncStartupRegistry, IsStartupRegistryEnabled, CleanupOnExit,
;   [hide-tray] IsOpenSettingsHotkeyActive, ApplyHideTrayIcon, EnforceHideTrayIcon, InitHideTrayIcon, SetHideTrayIcon
; Settings-window UI moved here from OLED_Engine.ahk (unchanged): OnRunAdminToggle
; ==============================================================================

RegisterSessionLockHook() {
    try DllCall("wtsapi32\WTSRegisterSessionNotification", "Ptr", A_ScriptHwnd, "UInt", 0)
}

UnregisterSessionLockHook() {
    try DllCall("wtsapi32\WTSUnRegisterSessionNotification", "Ptr", A_ScriptHwnd)
}

OnSessionChangeMsg(wParam, lParam, msg, hwnd) {
    global isSessionLocked, isManualBlackoutOn, isManualPrimaryDimOn, isAutoPrimaryDimmed
    global isManualExtraDimOn, isAutoExtraDimmed, manualExtraMonSet, extraMonDimmedSet, extraMonPreDimSet, primaryPreDimAlpha, lastOledCareTick

    if (wParam = 0x7) {
        ; WTS_SESSION_LOCK
        CancelPeekState()    ; drop a held Peek first (without restoring dims), so releasing it later cannot bring overlays back
        isSessionLocked := true
        DebugLogEvent("Windows locked - overlays removed, cursor and desktop icons restored")
        if isManualBlackoutOn {
            SetManualBlackout(false)
        }
        isManualPrimaryDimOn := false
        isAutoPrimaryDimmed  := false
        primaryPreDimAlpha   := 0
        isManualExtraDimOn   := false
        isAutoExtraDimmed    := false
        manualExtraMonSet    := Map()
        extraMonDimmedSet    := Map()
        extraMonPreDimSet    := Map()
        SetCursorIdleHidden(false)
        RestoreDesktopIconsImmediate()
        UpdateCursorVisibility()
        StartPrimaryOverlayFade(0, 0)
        StartExtraFade(0, 0)
    } else if (wParam = 0x8) {
        ; WTS_SESSION_UNLOCK
        isSessionLocked := false
        lastOledCareTick := A_TickCount
        ResetAllIdleTimers()
        RestoreSystemCursors()
        DebugLogEvent("Windows unlocked - idle timers restarted")
    }
}

HasStartupArg() {
    for arg in A_Args {
        clean := StrLower(Trim(arg, ' "`t'))
        if (clean = "/startup" || clean = "-startup") {
            return true
        }
    }
    return false
}

GetWaitPidArg() {
    Loop A_Args.Length - 1 {
        if (StrLower(Trim(A_Args[A_Index], ' "`t')) = "--wait-pid") {
            val := Trim(A_Args[A_Index + 1], ' "`t')
            return IsInteger(val) ? Integer(val) : 0
        }
    }
    return 0
}

AcquireSingleInstanceMutex(waitForHandoff := false) {
    global gSingleInstanceMutex
    if (IsSet(gSingleInstanceMutex) && gSingleInstanceMutex) {
        return true
    }
    attempts := waitForHandoff ? 30 : 1
    Loop attempts {
        h := DllCall("CreateMutexW", "Ptr", 0, "Int", 0, "Str", "Local\OLED_Engine_SingleInstance", "Ptr")
        err := A_LastError
        if (h && err != 183) {
            gSingleInstanceMutex := h
            if waitForHandoff {
                SetTimer(ShowReloadedTip, -2000)    ; [reload] confirm which files were loaded
            }
            return true
        }
        if h {
            DllCall("CloseHandle", "Ptr", h)
        }
        if (A_Index < attempts) {
            Sleep(50)
        }
    }
    ; [reload] running the file again while a copy is active used to do nothing, silently
    if !(waitForHandoff || HasStartupArg()) {
        MsgBox("OLED Engine is already running, so this copy was not started.`nUse Reload Script in the tray to load your changes.", "OLED Engine", "Iconi T8")
    }
    return false
}

; [reload] No popup after a reload (the function stays because the main script calls it)
ShowReloadedTip() {
}

ReleaseSingleInstanceMutex() {
    global gSingleInstanceMutex
    if (IsSet(gSingleInstanceMutex) && gSingleInstanceMutex) {
        try DllCall("CloseHandle", "Ptr", gSingleInstanceMutex)
        gSingleInstanceMutex := 0
    }
}

; Clean restart that hands off the single-instance mutex and does not rely on FindWindow (which can hit --cursor-watchdog).
SafeReload() {
    try {
        ; [reload] check the new code first: if it has an error, keep the current copy running
        if !A_IsCompiled && RunWait('"' A_AhkPath '" /validate "' A_ScriptFullPath '"') != 0 {
            MsgBox("Reload cancelled: the new code did not load. The old version is still running.", "OLED Engine", "Icon!")
            return
        }
        try FlushPendingSaves()    ; [reload] finish writing the script before the new copy reads it
        handoffArgs := " --wait-pid " ProcessExist()
        ReleaseSingleInstanceMutex()
        if A_IsCompiled {
            Run('"' A_ScriptFullPath '"' handoffArgs)
        } else {
            Run('"' A_AhkPath '" "' A_ScriptFullPath '"' handoffArgs)
        }
        ExitApp()
    } catch as err {
        AcquireSingleInstanceMutex()
        try DebugLogEvent("SafeReload failed: " err.Message, "ERROR")
    }
}

SyncStartupRegistry(enable) {
    global StartupRegKey, StartupRegValueName
    ; A rollback / previous-version copy running from the backups folder loads default settings.
    ; It must never rewrite or delete the real autostart entry.
    if (A_ScriptDir ~= "i)\\backups(\\|$)") {
        return
    }
    try {
        try RegDelete(StartupRegKey, "DisplayDimmerBlackout")
        if enable {
            cmd := A_IsCompiled
                ? ('"' A_ScriptFullPath '" /startup')
                : ('"' A_AhkPath '" "' A_ScriptFullPath '" /startup')
            RegWrite(cmd, "REG_SZ", StartupRegKey, StartupRegValueName)
        } else {
            try RegDelete(StartupRegKey, StartupRegValueName)
        }
    }
}
IsStartupRegistryEnabled() {
    global StartupRegKey, StartupRegValueName
    try {
        val := RegRead(StartupRegKey, StartupRegValueName)
        return (val != "")
    }
    return false
}

; [exit-restore] Puts the cursors and the desktop icons back. Runs FIRST on exit and again at the end: the steps in between
; (game-mode restore, monitor wake commands, shutdowns) can be slow or get stuck, and the restore used to wait behind all of them.
RestoreCursorsAndIconsOnExit() {
    try RestoreSystemCursors()
    try RestoreDesktopIconsImmediate()
    try {
        lv := GetDesktopListViewHwnd()
        if (lv && AreWindowsDesktopIconsEnabled()) {
            DllCall("ShowWindowAsync", "Ptr", lv, "Int", 8)    ; SW_SHOWNA, posted: works even while Explorer is busy (the normal path skips a busy list view)
        }
    }
}

CleanupOnExit(exitReason, exitCode) {
    try StopWakeMouseHook()    ; no wake / hide timers while shutting down
    RestoreCursorsAndIconsOnExit()
    if (IsSet(IsGameModeActive) && IsGameModeActive && exitReason != "Logoff" && exitReason != "Shutdown") {
        try ExitGameMode(false)
    }
    global hMinimalMonitorIcon, hActiveTrayIcon, hMenuAlertIcon, aboutLegendIcons
    global themeBgBrush, themeSurfaceBrush
    try StopWakeMouseHook()
    try LongIdleWakeAll()
    DebugLogEvent("OLED Engine stopped (" exitReason ")")
    for fn in [
        (*) => FlushPendingSaves(),
        (*) => UnregisterDisplayPowerHook(),
        (*) => MediaSessionMonitor.Shutdown(),
        (*) => NeverDim.PdhShutdown(),
        (*) => StopDesktopIconWinEventHook(),
        (*) => RestoreWindowsTaskbarAutoHideOnExit(),
        (*) => TaskbarDimming.Shutdown(),
        (*) => UnregisterSessionLockHook(),
        (*) => UnregisterAllMonitorHotkeys(),
        (*) => SaveOledCareState(),
        (*) => RestoreCursorsAndIconsOnExit(),
        (*) => StopSoundPlayback(),
        (*) => GdipStart(true)
    ] {
        try fn.Call()
        catch as err {
            try DebugLogEvent("CleanupOnExit error: " err.Message " (" err.File ":" err.Line ")", "ERROR")
        }
    }
    if (hActiveTrayIcon && hActiveTrayIcon != hMinimalMonitorIcon) {
        try DllCall("DestroyIcon", "Ptr", hActiveTrayIcon)
    }
    if hMenuAlertIcon {
        try DllCall("DestroyIcon", "Ptr", hMenuAlertIcon)
    }
    if hMinimalMonitorIcon {
        try DllCall("DestroyIcon", "Ptr", hMinimalMonitorIcon)
    }
    for hIc in aboutLegendIcons {
        try DllCall("DestroyIcon", "Ptr", hIc)
    }
    for br in [themeBgBrush, themeSurfaceBrush] {
        if br {
            try DllCall("DeleteObject", "Ptr", br)
        }
    }
    try DllCall("winmm\timeEndPeriod", "UInt", 1)
    ReleaseSingleInstanceMutex()
}

; ------------------------------------------------------------------------------
; [hide-tray] Hide the tray icon completely. Only the icon is hidden: dimming, idle engine, OLED care and every hotkey keep running.
; The icon is only hidden while the Open Settings hotkey (Hotkeys.ahk, default Left Ctrl+Left Alt+S) is registered, so you cannot lock yourself out.
; Setting: Hide_Tray_Icon (General tab checkbox; saved by SettingsStore.ahk).
; ------------------------------------------------------------------------------
IsOpenSettingsHotkeyActive() {
    global RegisteredUtilityHotkeys
    for item in RegisteredUtilityHotkeys {
        if (item.HasProp("key") && item.key = "OpenSettings" && item.ok)
            return true
    }
    return false
}

ApplyHideTrayIcon() {
    global Hide_Tray_Icon
    want := (Hide_Tray_Icon && IsOpenSettingsHotkeyActive())
    try A_IconHidden := want
}

EnforceHideTrayIcon() {
    global Hide_Tray_Icon
    want := (Hide_Tray_Icon && IsOpenSettingsHotkeyActive())
    if (!!A_IconHidden != want)    ; something re-added the icon (Explorer restart, icon refresh), or the hotkey got lost
        try A_IconHidden := want
}

InitHideTrayIcon() {
    ApplyHideTrayIcon()
    SetTimer(EnforceHideTrayIcon, 1000)
}


; ------------------------------------------------------------------------------
; Moved out of OLED_Engine.ahk unchanged: settings-window code for this module
; ------------------------------------------------------------------------------
OnRunAdminToggle(ctrl, *) {
    global Run_As_Admin, SettingsGui
    Run_As_Admin := !!ctrl.Value
    MarkSettingsDirty()
    QueuePresetSave()
    if (!Run_As_Admin || A_IsAdmin) {
        return
    }
    ; Turned ON while not elevated: offer to restart right now so the UAC prompt appears immediately
    if IsObject(SettingsGui) {
        SettingsGui.Opt("+OwnDialogs")
    }
    ask := "Restart OLED Engine now to run as administrator?`n`nWindows will ask for permission. Changes on other tabs that you have not applied yet will be discarded, so click Apply first if you have any."
    if (MsgBox(ask, "Run as administrator", "YesNo Icon?") != "Yes") {
        return
    }
    SavePresetsToIni()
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
        ; UAC prompt was declined: keep running as before (the setting stays saved for the next start)
    }
}
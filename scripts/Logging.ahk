; ==============================================================================
; Logging.ahk  -  Error handler, ring-buffer log, debug log file and the Ctrl+Alt+H hide diagnostics
;
; Part of OLED Engine. Included by OLED_Engine.ahk (see its "FEATURE MODULES" block);
; do not run this file on its own. The code below was moved out of OLED_Engine.ahk unchanged.
;
; Functions (15 + GameDebugLog watcher):
;   PushRingLog, OpenErrorLogFile, OnScriptRuntimeError, PrependToLogFile, GetEffectiveDebugLogPath,
;   OpenDebugLogFile, DebugLogEvent, OnOff, FriendlyCtx, MonListText, LogPrimaryDim, LogPrimaryWake,
;   ShowHideDiagnostics, BrowseDebugLogPath (the "..." button next to the debug log path in the Stats tab)
; ==============================================================================

PushRingLog(msg, level := "INFO") {
    global RingLogBuffer, RING_LOG_MAX
    if !IsSet(RING_LOG_MAX) {
        RING_LOG_MAX := 50
    }
    if !IsSet(RingLogBuffer) {
        RingLogBuffer := []
    }
    ms := Mod(A_TickCount, 1000)
    stamp := FormatTime(, "yyyy-MM-dd hh:mm:ss") "." Format("{:03}", ms) FormatTime(, " tt")
    entry := stamp " | " SubStr(level "     ", 1, 5) " | " msg
    RingLogBuffer.Push(entry)
    if (RingLogBuffer.Length > RING_LOG_MAX) {
        RingLogBuffer.RemoveAt(1)
    }
}

OpenErrorLogFile() {
    LogViewer.Show("errors")
}

OnScriptRuntimeError(err, mode) {
    global ErrorLogPath, RingLogBuffer, APP_VERSION
    global isAutomationPaused, isManualBlackoutOn, isManualPrimaryDimOn, isAutoPrimaryDimmed, Active_HDR_Mode
    if !IsSet(RingLogBuffer) {
        RingLogBuffer := []
    }
    if !IsSet(APP_VERSION) {
        APP_VERSION := "unknown"
    }
    if !IsSet(ErrorLogPath) {
        ErrorLogPath := A_ScriptDir "\logs\errors.log"
    }

        ; Only give the cursor / icons back when the script is really about to die, not on every recoverable error
    if (mode = "ExitApp") {
        try RestoreSystemCursors()
        try RestoreDesktopIconsImmediate()
        try TaskbarDimming.Shutdown()
    }

    SplitPath(err.File, &errFile)
    errMsg := err.Message " (" errFile ", line " err.Line ")"
    DebugLogEvent(errMsg, "ERROR")

    try {
        logDir := A_ScriptDir "\logs"
        if !DirExist(logDir) {
            DirCreate(logDir)
        }
        if (FileExist(ErrorLogPath) && FileGetSize(ErrorLogPath) > 1048576) {
            try FileDelete(ErrorLogPath ".old")
            try FileMove(ErrorLogPath, ErrorLogPath ".old", 1)
        }

        ; [log-order] Newest error goes to the TOP of errors.log (the file is rewritten with the new block in front), and the
        ; recent-activity list inside each block is also newest first, so the first thing you read is the latest event.
        plain := ""
        try plain := LogViewer.Explain(err.Message)
        dump := "============================================================`r`n"
        dump .= "ERROR  " FormatTime(, "yyyy-MM-dd hh:mm:ss tt") "     (OLED Engine v" APP_VERSION ")`r`n"
        dump .= "What happened : " (plain ? plain.mean : "Something went wrong inside the app.") "`r`n"
        dump .= "Message       : " err.Message "`r`n"
        dump .= "Where         : " errFile ", line " err.Line "`r`n"
        try dump .= "Code          : " Trim(StrSplit(FileRead(err.File, "UTF-8"), "`n", "`r")[err.Line]) "`r`n"
        dump .= "---- Developer details ----`r`n"
        dump .= "Function      : " err.What "`r`n"
        if (err.Extra != "")
            dump .= "Extra info    : " err.Extra "`r`n"
        dump .= "App state     : Paused=" OnOff(isAutomationPaused) " | Blackout=" OnOff(isManualBlackoutOn) " | ManualDim=" OnOff(isManualPrimaryDimOn) " | AutoDim=" OnOff(isAutoPrimaryDimmed) " | HDR=" OnOff(Active_HDR_Mode) "`r`n"
        dump .= "AutoHotkey    : " A_AhkVersion " (" mode ")`r`n"
        if (err.Stack != "")
            dump .= "Call stack    :`r`n" RTrim(StrReplace(StrReplace(err.Stack, "`r"), "`n", "`r`n"), "`r`n") "`r`n"
        dump .= "Recent activity (newest first):`r`n"
        idx := RingLogBuffer.Length, shown := 0
        while (idx >= 1 && shown < 15) {
            if !InStr(RingLogBuffer[idx], "| DEBUG |")
                dump .= "  " RingLogBuffer[idx] "`r`n", shown += 1
            idx -= 1
        }
        dump .= "`r`n"

        PrependToLogFile(ErrorLogPath, RedactPaths(dump))
    }
    return 1
}

; [log-order] Puts text at the very TOP of a log file, so the newest entry is always the first thing you see.
; Written to a temp file first and then swapped in, so a crash mid-write cannot leave a half-written log.
PrependToLogFile(path, text) {
    prevCritical := Critical("On")
    try {
        if (IsReparsePoint(path) || IsReparsePoint(path ".tmp")) {
            return
        }
        old := ""
        try old := FileRead(path, "UTF-8")
        tmp := path ".tmp"
        try FileDelete(tmp)
        f := FileOpen(tmp, "w", "UTF-8")
        f.Write(text old)
        f.Close()
        FileMove(tmp, path, 1)
    } finally {
        Critical(prevCritical)    ; always restored, even if a file call above throws
    }
}

GetEffectiveDebugLogPath(overridePath := "") {
    global Debug_Log_Path, DefaultDebugLogPath
    raw := (overridePath != "") ? Trim(overridePath) : Trim(Debug_Log_Path)
    if (raw = "") {
        return DefaultDebugLogPath
    }
    ; Checked BEFORE the path is touched: a UNC path would sign in to a remote machine just by being looked at
    if !(raw ~= 'i)^[a-z]:\\[^"<>|*?:\r\n]*$') {
        return DefaultDebugLogPath
    }
    if DirExist(raw) {
        raw := RTrim(raw, "\/") . "\OLEDEngine.debug.log"
    }
    if (!(raw ~= "i)\.(log|txt)$") || HasReparsePoint(raw)) {
        return DefaultDebugLogPath
    }
    return raw
}

IsReparsePoint(path) {
    return InStr(FileExist(path), "L") > 0
}

; True if the file or any folder above it is a link or junction
HasReparsePoint(path) {
    current := ""
    for part in StrSplit(path, "\") {
        current .= (A_Index = 1) ? part : "\" part
        if (A_Index > 1 && IsReparsePoint(current)) {
            return true
        }
    }
    return false
}

OpenInNotepad(path) {
    if !RunAsDesktopUser(A_WinDir "\System32\notepad.exe", '"' path '"') {
        MsgBox("Could not open:`n" path, "OLED Engine", "Icon!")
    }
}

OpenDebugLogFile(overridePath := "") {
    LogViewer.Show("activity", overridePath)
}

DebugLogEvent(msg, level := "INFO") {
    global Debug_Log_Enabled
    static lastMsg := "", lastTick := 0, repeatCount := 0
    msg := RedactPaths(msg)
    PushRingLog(msg, level)
    if (!Debug_Log_Enabled || Debug_Log_Enabled != true) {
        return
    }
    now := A_TickCount
    ; Identical lines in quick succession are collapsed instead of flooding the log
    if (msg = lastMsg && (now - lastTick) < 2000) {
        repeatCount += 1
        lastTick := now
        return
    }
    try {
       logPath := GetEffectiveDebugLogPath()
        ; [log-order] Newest line is at the TOP. The file is rewritten on every entry, so it is kept small:
        ; above 256 KB only the newest 1500 lines are kept (older lines at the bottom are dropped).
        maxLogBytes := 262144
        keepLines := 1500
        if (FileExist(logPath) && FileGetSize(logPath) > maxLogBytes) {
            rawLines := StrSplit(StrReplace(FileRead(logPath, "UTF-8"), "`r`n", "`n"), "`n")
            if (rawLines.Length > 0 && rawLines[rawLines.Length] = "") {
                rawLines.Pop()
            }
            trimmed := ""
            Loop Min(keepLines, rawLines.Length) {
                trimmed .= rawLines[A_Index] "`r`n"
            }
            trimmed .= "-------- older entries were removed to keep this file small --------`r`n"
            fTrim := FileOpen(logPath, "w", "UTF-8")
            fTrim.Write(trimmed)
            fTrim.Close()
        }
        stamp := FormatTime(, "yyyy-MM-dd hh:mm:ss tt")
        out := stamp " | " SubStr(level "     ", 1, 5) " | " msg "`r`n"
        if (repeatCount > 0) {
            out .= "                      | INFO  | (the entry below happened " (repeatCount + 1) " times in a row)`r`n"
        }
        PrependToLogFile(logPath, out)
    }
    lastMsg := msg
    lastTick := now
    repeatCount := 0
}

; Keeps the Windows user name and install folder out of logs people paste into bug reports
RedactPaths(text) {
    text := StrReplace(text, A_ScriptDir, "<app>")
    profile := EnvGet("USERPROFILE")
    return profile != "" ? StrReplace(text, profile, "%USERPROFILE%") : text
}

OnOff(v) {
    return v ? "on" : "off"
}

FriendlyCtx(ctx) {
    switch ctx {
        case "desktop":
            return "Desktop"
        case "normal_game":
            return "Game / fullscreen app"
        case "comp_game":
            return "Competitive game"
        case "movie_playing":
            return "Video playing"
        case "movie_paused":
            return "Video paused"
        default:
            return ctx
    }
}

MonListText(monMap) {
    parts := []
    for idx, _ in monMap {
        parts.Push("Monitor " idx)
    }
    return JoinArray(parts, ", ")
}

LogPrimaryDim(why, warnIfBounce := false) {
    global primaryLastWakeTick, primaryLastWakeWhy, primaryDimLogTick
    now := A_TickCount
    pct := Round(GetActivePrimaryDimAlpha() / 2.55)
    sinceWake := now - primaryLastWakeTick
    if (warnIfBounce && primaryLastWakeTick > 0 && sinceWake < 5000) {
        DebugLogEvent("Monitor 1 dimmed again only " Round(sinceWake / 1000, 1) "s after waking (" why "). The wake before it was caused by: " primaryLastWakeWhy ". Repeats of this line point to the cause of any flicker.", "WARN")
    } else {
        DebugLogEvent("Monitor 1 dimmed to " pct "% - " why)
    }
    primaryDimLogTick := now
}

LogPrimaryWake(why) {
    global primaryLastWakeTick, primaryLastWakeWhy, primaryDimLogTick
    now := A_TickCount
    dimmedText := (primaryDimLogTick > 0) ? (" (was dimmed for " FormatDuration(now - primaryDimLogTick) ")") : ""
    DebugLogEvent("Monitor 1 woke up - " why dimmedText)
    primaryLastWakeTick := now
    primaryLastWakeWhy  := why
}

ShowHideDiagnostics() {
    out := BuildDiagnostics()
    A_Clipboard := out
    DebugLogEvent("Hide diagnostics: " StrReplace(out, "`n", " | "))
    SelfTest.Show(out)    ; report window with a "Run Self-Test" button (scripts\SelfTest.ahk)
}

BuildDiagnostics() {
    global Desktop_Hide_Enabled, isAutomationPaused, isManualBlackoutOn, isManualPrimaryDimOn, isAutoPrimaryDimmed
    global isCursorIdleHidden, areCursorsHidden, areDesktopIconsHidden, lastCursorMoveTick, lastDesktopIconActiveTick
    global Presets, presetPinned
    now := A_TickCount
    out := "Build: " BUILD_ID "`n"
   out .= "Fade icons: " (Desktop_Hide_Enabled ? "yes" : "NO") " | Hide cursor: " (Cursor_Hide_Enabled ? "yes" : "NO") "`n"
    try out .= "Idle seconds to hide: " GetDesktopIdleSec() "`n"
    out .= "Session marked locked: " (isSessionLocked ? "YES (blocks everything)" : "no") "`n"
    out .= "Automation paused: " (isAutomationPaused ? "YES" : "no") "`n"
    out .= "Manual blackout / manual dim: " (isManualBlackoutOn ? "blackout" : (isManualPrimaryDimOn ? "dim" : "off")) "`n"
    out .= "Monitor 1 auto-dimmed: " (isAutoPrimaryDimmed ? "yes" : "no") "`n"
    try {
        ai := GetActivePresetIdx(true)
        out .= "Active preset: " (ai ? Presets[ai].name : "none") (IsObject(presetPinned) ? " (switched on by hand)" : "") "`n"
        out .= "Never-dim preset active: " (PresetNeverDimActive() ? "yes" : "no") "`n"
    }
    try out .= "Never-dim / excluded process running: " (IsExcludedProcessRunning() ? "yes" : "no") "`n"
    try out .= "Competitive game running: " (IsCompGameRunning() ? "yes" : "no") "`n"
    try out .= "Videos playing on monitors: " GetMoviePlayingMonitorsCached().Count "`n"
    try out .= "Rename / context-menu hold: " (IsDesktopHoldActive(now) ? "YES (keeps icons visible)" : "no") "`n"
    out .= "Seconds since mouse moved/clicked: " Round((now - lastCursorMoveTick) / 1000, 1) "`n"
    out .= "Seconds since desktop activity: " Round((now - lastDesktopIconActiveTick) / 1000, 1) "`n"
    out .= "Cursor flagged hidden (idle): " (isCursorIdleHidden ? "yes" : "no") " | system cursors blanked: " (areCursorsHidden ? "yes" : "no") "`n"
    try out .= "Arrow cursor really blank right now: " (IsSystemCursorBlank(32512) ? "yes" : "no") "`n"
    out .= "Cursor guard re-applies this session: " cursorGuardReapplyCount "`n"
    out .= "Desktop icons flagged hidden: " (areDesktopIconsHidden ? "yes" : "no") "`n"
    try {
        lv := GetDesktopListViewHwnd()
        out .= "Desktop icon list found: " (lv ? "yes, visible=" (DllCall("IsWindowVisible", "Ptr", lv, "Int") ? "yes" : "no") : "NO") "`n"
    }
    out .= "Keyboard/mouse idle (ms): " A_TimeIdle "`n"
    return RedactPaths(out)
}

; ==============================================================================
; Game launch -> debug log OFF (one time, at launch only)
;
;   * When a game session starts, Debug_Log_Enabled is set to false and written to the ini, so it stays off
;     after the game closes.
;   * Nothing else is ever done: no forcing while the game runs, nothing on exit. If you switch debug logging
;     back on during the game it simply stays on (and stays on after exit), because the watcher only acts at
;     the moment of launch.
;
; Call StartGameDebugLogWatcher() once at startup (after LoadSettingsFromIni()).
; ==============================================================================

StartGameDebugLogWatcher() {
    SetTimer(GameDebugLogTick, 1500)
}

; Edit this one function to change what counts as "a game".
IsGameSessionNow() {
    try {
        if IsCompGameRunning() {
            return true
        }
        ctx := GetPrimaryContext()
        return (ctx = "comp_game" || ctx = "normal_game")
    }
    return false
}

GameDebugLogTick() {
    global Debug_Log_Enabled, IniPath, DebugLogChkCtrl
    static inGame := false, hitTicks := 0, missTicks := 0

    if IsGameSessionNow() {
        hitTicks += 1
        missTicks := 0
    } else {
        missTicks += 1
        hitTicks := 0
    }

    ; Debounce: ~3 s of game to count as launched, ~15 s of no game to count as exited (alt-tab / loading screens)
    if (!inGame && hitTicks >= 2) {
        inGame := true
        if (IsSet(Debug_Log_Enabled) && Debug_Log_Enabled) {
            PushRingLog("Game detected - debug log turned off (stays off after the game unless you re-enable it)")
            Debug_Log_Enabled := false
            try IniWrite(0, IniPath, "General", "DebugLog")
            ; If the Settings window is open, untick its checkbox too, otherwise pressing Apply would switch logging back on
            try {
                if (IsSet(DebugLogChkCtrl) && IsObject(DebugLogChkCtrl)) {
                    DebugLogChkCtrl.Value := 0
                    DebugLogChkCtrl.Redraw()
                }
            }
        }
    } else if (inGame && missTicks >= 10) {
        inGame := false
    }
}

; Moved out of OLED_Engine.ahk unchanged: the Stats tab's "browse for the debug log file" button.
BrowseDebugLogPath(edtPathCtrl) {
    curPath := GetEffectiveDebugLogPath(edtPathCtrl.Value)
    selected := FileSelect("S24", curPath, "Select Debug Log File", "Log Files (*.log; *.txt)")
    if (selected != "") {
        edtPathCtrl.Value := selected
        MarkSettingsDirty()
    }
}
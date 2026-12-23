; ==============================================================================
; OledCare.ahk  -  OLED care: active-time stats, saving them, pixel-refresh reminder timing and alerts
;
; Part of OLED Engine. Included by OLED_Engine.ahk (see its "FEATURE MODULES" block);
; do not run this file on its own. The code below was moved out of OLED_Engine.ahk unchanged.
;
; Functions (13, plus BuildOledCareTab, the OLED Care tab layout moved here from OpenSettingsGui() in OLED_Engine.ahk):
;   GetOledRefreshStatus, GetRefreshReminderThresholdMs, FormatRefreshIntervalLabel,
;   CheckStartupOledRefreshReminder, DispatchRefreshReminderAlert, LoadOledCareState, SaveOledCareState,
;   FormatDuration, MarkPixelRefreshed, ResetMonitor1Stats, ResetMonitor2PlusStats,
;   ResetAllCareAndStats, TickOledCare
; Also (settings-window UI moved here from OLED_Engine.ahk, unchanged): the pixel-refresh reminder popup and the Stats
; windows / Stats tab live updates:
;   GetSafePopupMonitorWorkArea, CloseRefreshPromptGui, ShowRefreshReminderPopup, UpdateOledCareAlertUi, SetTabItemText, ShowOledCareStatus, RegisterStatsTabLive, StatsResetExtraChoice, StatsExtraRowText, StatsSetText, StatsTabLiveTick, StatsTabLiveTickBody, StatsTabFillLabels, RefreshStatsGuiFields, CloseStatsPromptGui
; ==============================================================================

GetOledRefreshStatus() {
    global OLED_Refresh_Reminder_Enabled, oledActiveMsSinceRefresh
    thresholdMs := GetRefreshReminderThresholdMs()
    if (!OLED_Refresh_Reminder_Enabled || thresholdMs <= 0) {
        return { state: 0, pct: 0.0, thresholdMs: thresholdMs, remainingMs: 0, overdueMs: 0 }
    }
    pct := (oledActiveMsSinceRefresh / thresholdMs) * 100.0
    if (oledActiveMsSinceRefresh >= thresholdMs) {
        return { state: 2, pct: pct, thresholdMs: thresholdMs, remainingMs: 0, overdueMs: oledActiveMsSinceRefresh - thresholdMs }
    }
    if (pct >= 85.0) {
        return { state: 1, pct: pct, thresholdMs: thresholdMs, remainingMs: thresholdMs - oledActiveMsSinceRefresh, overdueMs: 0 }
    }
    return { state: 0, pct: pct, thresholdMs: thresholdMs, remainingMs: thresholdMs - oledActiveMsSinceRefresh, overdueMs: 0 }
}
GetRefreshReminderThresholdMs() {
    global OLED_Refresh_Reminder_Days, OLED_Refresh_Reminder_Hours, OLED_Refresh_Reminder_Minutes
    totalMins := (Max(0, OLED_Refresh_Reminder_Days) * 1440)
        + (Max(0, OLED_Refresh_Reminder_Hours) * 60)
        + Max(0, Min(59, OLED_Refresh_Reminder_Minutes))
    return totalMins * 60000
}

FormatRefreshIntervalLabel() {
    global OLED_Refresh_Reminder_Days, OLED_Refresh_Reminder_Hours, OLED_Refresh_Reminder_Minutes
    days := Max(0, OLED_Refresh_Reminder_Days)
    hrs  := Max(0, OLED_Refresh_Reminder_Hours)
    mins := Max(0, Min(59, OLED_Refresh_Reminder_Minutes))
    return days "d " hrs "h " mins "m"
}

CheckStartupOledRefreshReminder() {
    global OLED_Refresh_Reminder_Enabled, OLED_Refresh_Alert_Style, oledActiveMsSinceRefresh
    global lastRefreshPromptTick, pendingRefreshReminder, isSessionLocked

    UpdateTrayRefreshVisuals(true)
    if !OLED_Refresh_Reminder_Enabled {
        return
    }
    thresholdMs := GetRefreshReminderThresholdMs()
    if (thresholdMs > 0 && oledActiveMsSinceRefresh >= thresholdMs) {
        if isSessionLocked {
            pendingRefreshReminder := true
            return
        }
        lastRefreshPromptTick := A_TickCount
        pendingRefreshReminder := false
        DebugLogEvent("Pixel refresh is already overdue at startup (active time " FormatDuration(oledActiveMsSinceRefresh) ") - showing the reminder")
        DispatchRefreshReminderAlert()    ; holds the alert while a competitive game is running
    }
}

DispatchRefreshReminderAlert() {
    global OLED_Refresh_Alert_Style, oledActiveMsSinceRefresh, pendingRefreshReminder

    if IsCompGameRunning() {    ; no popup or notification during a competitive game, shown after it closes
        pendingRefreshReminder := true
        return
    }

    if (OLED_Refresh_Alert_Style = "Notification") {
        pendingRefreshReminder := false
        try TrayTip("Active time: " FormatDuration(oledActiveMsSinceRefresh) " — run manual OSD pixel refresh.", "Pixel Refresh Reminder", 1)
        return
    }

    if IsInGameOrFullscreenSession() {
        pendingRefreshReminder := true
        return
    }

    pendingRefreshReminder := false
    ShowRefreshReminderPopup()
}

LoadOledCareState() {
    global MAX_MONITORS
    global CareStateIniPath, oledActiveMsSinceRefresh, primaryDimmedMs, primaryUndimmedMs, secondaryDimmedMs, secondaryUndimmedMs
    global primaryWakeCount, secondaryWakeCount, primaryDimBlackoutTriggers, secondaryDimBlackoutTriggers
    ; Every value is read on its own: one blank or damaged key only loses that one number, not the ones after it
    ReadCareInt(section, key) {
        v := ""
        try v := Trim(IniRead(CareStateIniPath, section, key, "0"))
        return IsInteger(v) ? Max(0, Integer(v)) : 0
    }
    oledActiveMsSinceRefresh     := ReadCareInt("Care", "ActiveMsSinceRefresh")
    primaryDimmedMs              := ReadCareInt("Stats", "PrimaryDimmedMs")
    primaryUndimmedMs            := ReadCareInt("Stats", "PrimaryUndimmedMs")
    secondaryDimmedMs            := ReadCareInt("Stats", "SecondaryDimmedMs")
    secondaryUndimmedMs          := ReadCareInt("Stats", "SecondaryUndimmedMs")
    primaryWakeCount             := ReadCareInt("Stats", "PrimaryWakeCount")
    secondaryWakeCount           := ReadCareInt("Stats", "SecondaryWakeCount")
    primaryDimBlackoutTriggers   := ReadCareInt("Stats", "PrimaryDimBlackoutTriggers")
    secondaryDimBlackoutTriggers := ReadCareInt("Stats", "SecondaryDimBlackoutTriggers")
    ; per-monitor stats for the extra monitors (Stats tab shows one row each)
    Loop MAX_MONITORS {
        i := A_Index
        d  := ReadCareInt("Stats", "Mon" i "DimmedMs")
        u  := ReadCareInt("Stats", "Mon" i "UndimmedMs")
        tr := ReadCareInt("Stats", "Mon" i "Triggers")
        w  := ReadCareInt("Stats", "Mon" i "Wakes")
        if (d || u || tr || w) {
            st := GetExtraMonStat(i)
            st.dim := d
            st.undim := u
            st.trig := tr
            st.wake := w
        }
    }
}

; Per-monitor stats of the extra monitors: monitor number -> {dim, undim, trig, wake, was} (ms / counts, was = dimmed on the last tick)
ExtraMonStatsMap() {
    static m := Map()    ; lives here (not as a global), so this file works on its own
    return m
}

GetExtraMonStat(i) {
    m := ExtraMonStatsMap()
    if !m.Has(i) {
        m[i] := {dim: 0, undim: 0, trig: 0, wake: 0, was: false}
    }
    return m[i]
}

; Same rule the Live Status box uses for "Dimmed": manual dim, or this monitor is in the idle-dimmed set.
IsExtraMonDimmedNow(i) {
    global isManualExtraDimOn, manualExtraMonSet, extraMonDimmedSet
    try {
        if (GetEffectiveExtraMonAlpha(i) <= 0) {
            return false
        }
    }
    return (isManualExtraDimOn || manualExtraMonSet.Has(i) || extraMonDimmedSet.Has(i))
}

SaveOledCareState() {
    global SkipCareSave
    if (IsSet(SkipCareSave) && SkipCareSave) {
        return    ; a backup was just restored: do not overwrite it on reload
    }
    global CareStateIniPath, oledActiveMsSinceRefresh, primaryDimmedMs, primaryUndimmedMs, secondaryDimmedMs, secondaryUndimmedMs
    global primaryWakeCount, secondaryWakeCount, primaryDimBlackoutTriggers, secondaryDimBlackoutTriggers
    try {
        IniWrite(oledActiveMsSinceRefresh,     CareStateIniPath, "Care", "ActiveMsSinceRefresh")
        IniWrite(primaryDimmedMs,              CareStateIniPath, "Stats", "PrimaryDimmedMs")
        IniWrite(primaryUndimmedMs,            CareStateIniPath, "Stats", "PrimaryUndimmedMs")
        IniWrite(secondaryDimmedMs,            CareStateIniPath, "Stats", "SecondaryDimmedMs")
        IniWrite(secondaryUndimmedMs,          CareStateIniPath, "Stats", "SecondaryUndimmedMs")
        IniWrite(primaryWakeCount,             CareStateIniPath, "Stats", "PrimaryWakeCount")
        IniWrite(secondaryWakeCount,           CareStateIniPath, "Stats", "SecondaryWakeCount")
        IniWrite(primaryDimBlackoutTriggers,   CareStateIniPath, "Stats", "PrimaryDimBlackoutTriggers")
        IniWrite(secondaryDimBlackoutTriggers, CareStateIniPath, "Stats", "SecondaryDimBlackoutTriggers")
    }
    for i, st in ExtraMonStatsMap() {
        try {
            IniWrite(st.dim,   CareStateIniPath, "Stats", "Mon" i "DimmedMs")
            IniWrite(st.undim, CareStateIniPath, "Stats", "Mon" i "UndimmedMs")
            IniWrite(st.trig,  CareStateIniPath, "Stats", "Mon" i "Triggers")
            IniWrite(st.wake,  CareStateIniPath, "Stats", "Mon" i "Wakes")
        }
    }
    try UsageStats.Flush()    ; weekly report history is saved together with the care stats (5 min / exit / resets)
}

FormatDuration(ms, includeSec := true) {
    totalSec := Max(0, Integer(ms // 1000))
    days := totalSec // 86400
    hrs  := Mod(totalSec // 3600, 24)
    mins := Mod(totalSec // 60, 60)
    secs := Mod(totalSec, 60)
    if (days > 0) {
        return includeSec ? (days "d " hrs "h " mins "m " secs "s") : (days "d " hrs "h " mins "m")
    }
    if (hrs > 0) {
        return includeSec ? (hrs "h " mins "m " secs "s") : (hrs "h " mins "m")
    }
    return includeSec ? (mins "m " secs "s") : (mins "m")
}

MarkPixelRefreshed(*) {
    global oledActiveMsSinceRefresh, lastRefreshPromptTick, pendingRefreshReminder
    DebugLogEvent("Pixel refresh marked as done - active-time counter reset (was " FormatDuration(oledActiveMsSinceRefresh) ")")
    try UsageStats.OnRefresh(oledActiveMsSinceRefresh)    ; weekly report: counts this refresh (before the counter is zeroed)
    oledActiveMsSinceRefresh := 0
    lastRefreshPromptTick    := 0
    pendingRefreshReminder   := false
    CloseRefreshPromptGui()
    SaveOledCareState()
    RefreshStatsGuiFields()
    UpdateTrayRefreshVisuals(true)    ; refreshes tray icon + tray menu (and the Settings alert UI)
    UpdateOledCareAlertUi()           ; clears the ! marker on tab / header / button immediately
    A_IconTip := "OLED Engine — Pixel refresh logged (0m 0s)"
}

ResetMonitor1Stats() {
    global primaryDimmedMs, primaryUndimmedMs, primaryWakeCount, primaryDimBlackoutTriggers
    global oledActiveMsSinceRefresh, lastRefreshPromptTick, pendingRefreshReminder
    primaryDimmedMs            := 0
    primaryUndimmedMs          := 0
    primaryWakeCount           := 0
    primaryDimBlackoutTriggers := 0
    oledActiveMsSinceRefresh   := 0
    lastRefreshPromptTick      := 0
    pendingRefreshReminder     := false
    CloseRefreshPromptGui()
    SaveOledCareState()
    RefreshStatsGuiFields()
    UpdateTrayRefreshVisuals(true)
}

ResetMonitor2PlusStats() {
    global secondaryDimmedMs, secondaryUndimmedMs, secondaryWakeCount, secondaryDimBlackoutTriggers
    secondaryDimmedMs            := 0
    secondaryUndimmedMs          := 0
    secondaryWakeCount           := 0
    secondaryDimBlackoutTriggers := 0
    for i, st in ExtraMonStatsMap() {
        st.dim := 0
        st.undim := 0
        st.trig := 0
        st.wake := 0
    }
    SaveOledCareState()
    RefreshStatsGuiFields()
}

; Resets one additional monitor (2-5). Monitor 1 and the other extra monitors are not touched.
ResetExtraMonitorStats(idx) {
    m := ExtraMonStatsMap()
    if m.Has(idx) {
        stat := m[idx]
        stat.dim   := 0
        stat.undim := 0
        stat.trig  := 0
        stat.wake  := 0
    }
    SaveOledCareState()
    RefreshStatsGuiFields()
}

ResetAllCareAndStats() {
    ResetMonitor1Stats()
    ResetMonitor2PlusStats()
}

TickOledCare() {
    global lastOledCareTick, oledActiveMsSinceRefresh, primaryDimmedMs, primaryUndimmedMs, secondaryDimmedMs, secondaryUndimmedMs
    global primaryWakeCount, secondaryWakeCount, primaryDimBlackoutTriggers, secondaryDimBlackoutTriggers
    global wasPrimaryDimOrBlackoutStat, wasSecondaryDimStat
    global isManualBlackoutOn, isManualPrimaryDimOn, isAutoPrimaryDimmed, currentPrimaryAlpha
    global isAutoExtraDimmed, isManualExtraDimOn, currentExtraAlpha, manualExtraMonSet, longIdleDdcOff, displaysOff
    global OLED_Refresh_Reminder_Enabled, lastRefreshPromptTick, pendingRefreshReminder, isSessionLocked
    static saveTickCounter := 0

    now := A_TickCount
    delta := now - lastOledCareTick
    lastOledCareTick := now

    if (isSessionLocked || delta <= 0 || delta > 10000) {
        try UsageStats.BreakStreaks()    ; weekly report: a lock / sleep ends the "continuous active" stretch
        return
    }

    primaryOff := displaysOff || longIdleDdcOff.Has(MonitorGetPrimary())
    isPrimaryDimOrBlackoutNow := isManualBlackoutOn || isManualPrimaryDimOn || isAutoPrimaryDimmed || (currentPrimaryAlpha >= 200) || primaryOff
    if (isPrimaryDimOrBlackoutNow && !wasPrimaryDimOrBlackoutStat) {
        primaryDimBlackoutTriggers += 1
    } else if (!isPrimaryDimOrBlackoutNow && wasPrimaryDimOrBlackoutStat) {
        primaryWakeCount += 1
    }
    wasPrimaryDimOrBlackoutStat := isPrimaryDimOrBlackoutNow
    ; Weekly report (scripts\UsageStats.ahk): memory only, no timer, no disk. 0 active / 1 idle dim / 2 manual dim / 3 manual blackout or screen off
    try UsageStats.Tick(MonitorGetPrimary(), (isManualBlackoutOn || primaryOff) ? 3 : (isManualPrimaryDimOn ? 2 : (isPrimaryDimOrBlackoutNow ? 1 : 0)), delta)
    if !(isManualBlackoutOn || primaryOff) {    ; HDR vs SDR time: only while the screen is on
        try UsageStats.TickHdr(MonitorGetPrimary(), delta)
    }

    if isPrimaryDimOrBlackoutNow {
        primaryDimmedMs += delta
        blackedOut := isManualBlackoutOn || currentPrimaryAlpha >= 255 || primaryOff
        if !blackedOut {
            ; counted below, once for all tracked monitors
        }
    } else {
        primaryUndimmedMs += delta
    }
    ; [refresh-track] one counter: it runs while ANY tracked (OLED) monitor is lit. Dim counts, blackout / off does not
    for i in RefreshTrackedMonitors() {
        if (i = MonitorGetPrimary()) {
            lit := !(isManualBlackoutOn || currentPrimaryAlpha >= 255 || primaryOff)
        } else {
            lit := !(displaysOff || longIdleDdcOff.Has(i))
            try {
                if (lit && IsExtraMonDimmedNow(i) && GetEffectiveExtraMonAlpha(i) >= 255) {
                    lit := false
                }
            }
        }
        if lit {
            oledActiveMsSinceRefresh += delta
            break
        }
    }

    if (GetDetectedMonitorCount() > 1) {
        extraOff := longIdleDdcOff.Count > (longIdleDdcOff.Has(MonitorGetPrimary()) ? 1 : 0)
        isSecondaryDimNow := displaysOff || extraOff || isAutoExtraDimmed || isManualExtraDimOn || (manualExtraMonSet.Count > 0) || (currentExtraAlpha >= 100)
        if (isSecondaryDimNow && !wasSecondaryDimStat) {
            secondaryDimBlackoutTriggers += 1
        } else if (!isSecondaryDimNow && wasSecondaryDimStat) {
            secondaryWakeCount += 1
        }
        wasSecondaryDimStat := isSecondaryDimNow

        if isSecondaryDimNow {
            secondaryDimmedMs += delta
        } else {
            secondaryUndimmedMs += delta
        }

        ; per-monitor stats (one Stats-tab row per extra monitor)
        priIdx := MonitorGetPrimary()
        Loop GetDetectedMonitorCount() {
            i := A_Index
            if (i = priIdx) {
                continue
            }
            st := GetExtraMonStat(i)
            off := displaysOff || longIdleDdcOff.Has(i)
            dimNow := off || IsExtraMonDimmedNow(i)
            if (dimNow && !st.was) {
                st.trig += 1
            } else if (!dimNow && st.was) {
                st.wake += 1
            }
            st.was := dimNow
            category := off ? 3 : (!dimNow ? 0 : (isManualExtraDimOn || manualExtraMonSet.Has(i) ? 2 : 1))
            try UsageStats.Tick(i, category, delta)
            if !off {
                try UsageStats.TickHdr(i, delta)
            }
            if dimNow {
                st.dim += delta
            } else {
                st.undim += delta
            }
        }
    } else {
        wasSecondaryDimStat := false
    }

    saveTickCounter += 1
    if (saveTickCounter >= 300) {    ; [perf-1] every 5 min (was 30 s); CleanupOnExit also saves
        saveTickCounter := 0
        SaveOledCareState()
    }

    UpdateTrayRefreshVisuals(false)

    ; a reminder already on screen when a competitive game starts is closed and shown again later
    global RefreshPromptGui
    if (IsObject(RefreshPromptGui) && IsCompGameRunning()) {
        CloseRefreshPromptGui()
        pendingRefreshReminder := true
    }

    if OLED_Refresh_Reminder_Enabled {
        thresholdMs := GetRefreshReminderThresholdMs()
        if (thresholdMs > 0 && oledActiveMsSinceRefresh >= thresholdMs && (lastRefreshPromptTick = 0 || now - lastRefreshPromptTick >= 900000)) {
            lastRefreshPromptTick := now
            pendingRefreshReminder := true
            DebugLogEvent("Pixel refresh reminder is due - active time " FormatDuration(oledActiveMsSinceRefresh) " (target " FormatRefreshIntervalLabel() ")")
            SaveOledCareState()
            DispatchRefreshReminderAlert()
        } else if (pendingRefreshReminder && !IsInGameOrFullscreenSession()) {
            DispatchRefreshReminderAlert()
        }
    } else {
        pendingRefreshReminder := false
    }
}

; GUI -> logic: OLED Care tab. OledCare.ahk (reminder), Sounds.ahk, Cursor.ahk, DesktopIcons.ahk; long-idle rows: BuildLongIdleCareRows -> LongIdle.ahk
; Builds the tab into g / tabs and returns the controls (and the two sync closures) the Apply and Reset code in OpenSettingsGui needs.
BuildOledCareTab(g, tabs, lay, careTabIdx, priIdx) {
    global CareUiRefs, Desktop_Hide_Enabled, Desktop_Idle_Sec, Icon_Fade_Ms, OLED_Refresh_Alert_Style
    global OLED_Refresh_Popup_Monitor, OLED_Refresh_Popup_Sound, OLED_Refresh_Reminder_Days, OLED_Refresh_Reminder_Enabled
    global OLED_Refresh_Reminder_Hours, OLED_Refresh_Reminder_Minutes, UI_Dark_Mode, oledActiveMsSinceRefresh

    ; --------------------------------------------------------------------------
    ; TAB: OLED CARE
    ; --------------------------------------------------------------------------
    ; GUI -> logic: OLED Care tab. OledCare.ahk (reminder), Sounds.ahk, Cursor.ahk, DesktopIcons.ahk; long-idle rows: BuildLongIdleCareRows -> LongIdle.ahk
    tabs.UseTab(careTabIdx)
    careSt := GetOledRefreshStatus()
    isCareAlert := (careSt.state >= 1)

    boxCareRefresh := AddSectionBox(g, lay.bx, 46, lay.bw, 180, "Pixel Refresh", UI_Dark_Mode)
    tipPixelRefresh := "OLED screens slowly develop uneven wear. Most OLED monitors have a built-in 'Pixel Refresh' (or 'Panel Care') routine in their own on-screen menu that evens it out. This reminder tracks how long the screen has been on and NOT dimmed, and nudges you to run that routine once the interval below has passed."
    RegisterGroupTitleTip(boxCareRefresh, 110, tipPixelRefresh)
    txtCareSecBang := g.AddText("x" (lay.ir - 24) " y45 w24 +0x100", isCareAlert ? "!" : "")
    txtCareSecBang.Visible := isCareAlert
    txtCareSecBang.SetFont("s11 bold cFF3B30", "Segoe UI")

    chkRefreshRem := g.AddCheckbox("x42 y68 w" (lay.iw - 158) " Checked" OLED_Refresh_Reminder_Enabled, "Remind me to run manual pixel refresh")
    StyleControlTheme(chkRefreshRem, UI_Dark_Mode)
    RegisterTip(chkRefreshRem, tipPixelRefresh)

    t14 := g.AddText("x42 y98 +0x100", "Interval")
    StyleControlTheme(t14, UI_Dark_Mode)
    RegisterTip(t14, "How much undimmed screen time (days / hours / minutes) must pass after a pixel refresh before you get reminded again.")

    edtRefreshDays := g.AddEdit("x136 y95 w46 Number")
    StyleControlTheme(edtRefreshDays, UI_Dark_Mode)
    edtRefreshDays.OnEvent("Change", MarkSettingsDirty)
    udRefD := g.AddUpDown("Range0-365", OLED_Refresh_Reminder_Days)
    tDayLbl := g.AddText("x186 y98 +0x100", "d")
    StyleControlTheme(tDayLbl, UI_Dark_Mode)

    edtRefreshHours := g.AddEdit("x204 y95 w46 Number")
    StyleControlTheme(edtRefreshHours, UI_Dark_Mode)
    edtRefreshHours.OnEvent("Change", MarkSettingsDirty)
    udRefH := g.AddUpDown("Range0-23", OLED_Refresh_Reminder_Hours)
    t15 := g.AddText("x254 y98 +0x100", "hr")
    StyleControlTheme(t15, UI_Dark_Mode)

    edtRefreshMins := g.AddEdit("x276 y95 w46 Number")
    StyleControlTheme(edtRefreshMins, UI_Dark_Mode)
    edtRefreshMins.OnEvent("Change", MarkSettingsDirty)
    udRefM := g.AddUpDown("Range0-59", OLED_Refresh_Reminder_Minutes)
    t16 := g.AddText("x326 y98 +0x100", "min")
    StyleControlTheme(t16, UI_Dark_Mode)

    tAlertStyle := g.AddText("x42 y128 +0x100", "Alert Style")
    StyleControlTheme(tAlertStyle, UI_Dark_Mode)
    RegisterTip(tAlertStyle, "Popup: a small window on the chosen monitor. Notification: a Windows tray notification. While you are in a game or fullscreen app the reminder waits until you leave it.")
    ddlAlertStyle := g.AddDropDownList("x136 y124 w200", ["Popup", "Notification"])
    ddlAlertStyle.Text := (OLED_Refresh_Alert_Style = "Notification") ? "Notification" : "Popup"
    StyleControlTheme(ddlAlertStyle, UI_Dark_Mode)

    tPopupSound := g.AddText("x42 y158 +0x100", "Popup Sound")
    StyleControlTheme(tPopupSound, UI_Dark_Mode)
    ddlPopupSound := g.AddDropDownList("x136 y154 w200", GetSoundChoices())
    ddlPopupSound.Text := NormalizeSoundName(OLED_Refresh_Popup_Sound)
    StyleControlTheme(ddlPopupSound, UI_Dark_Mode)
    ddlPopupSound.OnEvent("Change", (*) => (PlaySoundByName(ddlPopupSound.Text), MarkSettingsDirty()))
    RegisterTip(ddlPopupSound, "Sound played when the Popup reminder appears. Pick one to hear it right away.")

tPopupMon := g.AddText("x42 y188 +0x100", "Popup Monitor")
    StyleControlTheme(tPopupMon, UI_Dark_Mode)
    connectedCount := GetDetectedMonitorCount()
    monChoices := []
    Loop connectedCount {
        mIdx := A_Index
        mainTag := (mIdx = priIdx) ? " [Main]" : ""
        monChoices.Push("Monitor " mIdx mainTag " (" GetFriendlyMonitorName(mIdx) ")")
    }
    defaultPopupMon := (OLED_Refresh_Popup_Monitor >= 1 && OLED_Refresh_Popup_Monitor <= connectedCount)
        ? OLED_Refresh_Popup_Monitor
        : priIdx
    ddlPopupMon := g.AddDropDownList("x136 y184 w200 Choose" defaultPopupMon, monChoices)
    StyleControlTheme(ddlPopupMon, UI_Dark_Mode)
    RegisterTip(ddlPopupMon, "Select which connected monitor displays the Pixel Refresh popup (defaults to the main monitor).")
    ddlPopupMon.OnEvent("Change", MarkSettingsDirty)

    btnTestPopupSound := g.AddButton("x" lay.c2x " y184 w" ((lay.colW - 8) // 2) " h24", "Test Popup")
    StyleControlTheme(btnTestPopupSound, UI_Dark_Mode)
    RegisterTip(btnTestPopupSound, "Shows the reminder popup right now so you can see how it looks and sounds.")
    btnTestPopupSound.OnEvent("Click", (*) => (
        OLED_Refresh_Popup_Monitor := ddlPopupMon.Value,
        OLED_Refresh_Popup_Sound := ddlPopupSound.Text,
        CloseRefreshPromptGui(),
        ShowRefreshReminderPopup()
    ))

    txtOledHours := g.AddText("x" lay.c2x " y90 w" lay.colW " +0x100", "Active time since refresh: " FormatDuration(oledActiveMsSinceRefresh))
    StyleControlTheme(txtOledHours, UI_Dark_Mode, true)
    RegisterTip(txtOledHours, "Time any tracked monitor has been on since the last pixel refresh. Dimmed time counts; blacked-out or off time does not.")

    btnLogRefresh := g.AddButton("x" (lay.ir - (lay.colW - 8) // 2) " y184 w" ((lay.colW - 8) // 2) " h24", isCareAlert ? "[!] Mark Pixel Refreshed" : "Mark Pixel Refreshed")
    StyleControlTheme(btnLogRefresh, UI_Dark_Mode)
    if isCareAlert {
        btnLogRefresh.SetFont("s9.5 bold cFF3B30", "Segoe UI")
    }
    RegisterTip(btnLogRefresh, "Click this AFTER you have run the pixel refresh from your monitor's own menu. It sets the active-time counter back to zero and clears the reminder. It does not start a refresh itself.")
    txtBtnCareBang := g.AddText("x" (lay.ir - 154) " y72 w150 +0x100 +0x2", isCareAlert ? "! Pixel refresh is due" : "")
    txtBtnCareBang.SetFont("s9.5 bold cFF3B30", "Segoe UI")

    barRefresh := g.AddProgress("x" lay.c2x " y111 w" lay.colW " h6 -Theme -E0x20000 Range0-1000 c" Format("{:06X}", RgbToBgr(GetWindowsAccentColorBGR())) " Background" Format("{:06X}", BoxColor(0.16)))
    txtRefreshLeft := g.AddText("x" lay.c2x " y124 w" lay.colW " h20 +0x100", "")
    StyleControlTheme(txtRefreshLeft, UI_Dark_Mode, true)
    CareRefreshBarStart(barRefresh, txtRefreshLeft)
    RefreshTrackPending().Clear()    ; a new window starts from what is saved
    btnTrack := g.AddButton("x" lay.c2x " y156 w" lay.colW " h24", RefreshTrackedLabel())
    StyleControlTheme(btnTrack, UI_Dark_Mode)
    RegisterTip(btnTrack, "Screens marked OLED are ticked automatically; untick any you do not want. Active time counts while any ticked monitor is on and not blacked out. Press Apply to save.")
    btnTrack.OnEvent("Click", (*) => ShowRefreshTrackMenu(btnTrack))
    RefreshTrackButton(btnTrack)

    CareUiRefs := Map(
        "box", boxCareRefresh,
        "secBang", txtCareSecBang,
        "btn", btnLogRefresh,
        "btnBang", txtBtnCareBang,
        "hoursTxt", txtOledHours
    )

    btnLogRefresh.OnEvent("Click", (*) => (
        MarkPixelRefreshed(),
        txtOledHours.Text := "Active time since refresh: 0m 0s"
    ))

    refreshDependentCtrls := [
        t14, edtRefreshDays, udRefD, tDayLbl, edtRefreshHours, udRefH, t15, edtRefreshMins, udRefM, t16,
        tAlertStyle, ddlAlertStyle, tPopupSound, ddlPopupSound, tPopupMon, ddlPopupMon,
        btnTestPopupSound, txtOledHours, btnLogRefresh, txtRefreshLeft, btnTrack
    ]
    popupOnlyCtrls := [tPopupSound, ddlPopupSound, tPopupMon, ddlPopupMon, btnTestPopupSound]

    syncRefreshRemState := (markDirty := true) => (
        remOn := !!chkRefreshRem.Value,
        SetControlsEnabled(refreshDependentCtrls, remOn),
        (remOn ? SetControlsEnabled(popupOnlyCtrls, ddlAlertStyle.Text = "Popup") : 0),
        (markDirty ? MarkSettingsDirty() : 0)
    )

    chkRefreshRem.OnEvent("Click", (*) => syncRefreshRemState(true))
    ddlAlertStyle.OnEvent("Change", (*) => syncRefreshRemState(true))
    syncRefreshRemState(false)

    ; Turn displays off after a long idle (all monitors, one, or several) - its own section under Pixel Refresh
    boxLongIdle := AddSectionBox(g, lay.bx, 240, lay.bw, 92, "Display Off After Long Idle", UI_Dark_Mode)
    RegisterGroupTitleTip(boxLongIdle, 210, "Turns your screens completely off after a long time without input, so an OLED can rest and run its own care cycle.")
    BuildLongIdleCareRows(g, UI_Dark_Mode, 264, 296)

                   AddSectionBox(g, lay.bx, 346, lay.bw, 124, "Taskbar (OLED Burn-In Protection)", UI_Dark_Mode)
    chkCareTbar := TaskbarDimming.BuildCareUI(g, lay, UI_Dark_Mode, 370, Taskbar_AutoHide_Enabled)
    RegisterTip(chkCareTbar, "Enables or disables Windows' built-in 'Automatically hide the taskbar' setting when you click Apply or Save & Close. Greyed out while 'Dim the taskbar' is on.")
    chkCareTbar.OnEvent("Click", MarkSettingsDirty)

    AddSectionBox(g, lay.bx, 484, lay.bw, 60, "Desktop Icons && Cursor  (0 = Disabled)", UI_Dark_Mode)
           chkDeskHide := g.AddCheckbox("x42 y510 w" ((lay.iw - 156) // 2) " Checked" Desktop_Hide_Enabled, "Hide desktop icons on idle")
    StyleControlTheme(chkDeskHide, UI_Dark_Mode)
    chkCursorHide := g.AddCheckbox("x" lay.c2x " y510 w" (lay.colW - 156) " Checked" Cursor_Hide_Enabled, "Hide cursor on idle")
    StyleControlTheme(chkCursorHide, UI_Dark_Mode)
    global CursorHideChkCtrl
    CursorHideChkCtrl := chkCursorHide
   RegisterTip(chkDeskHide, "Hides the mouse cursor and desktop icons when idle. Press Ctrl+Alt+C anytime to bring the cursor back.")

    t21 := g.AddText("x" (lay.ir - 148) " y512 w86 +0x100", "Idle Delay (s)")
    StyleControlTheme(t21, UI_Dark_Mode)
    edtDeskIdle := g.AddEdit("x" (lay.ir - 54) " y508 w54 Number")
    StyleControlTheme(edtDeskIdle, UI_Dark_Mode)
    edtDeskIdle.OnEvent("Change", MarkSettingsDirty)
    udDesk := g.AddUpDown("+0x80 Range0-3600", Desktop_Idle_Sec)
            tIconFade := g.AddText("x" lay.ix " y510 w72 +0x100", "Fade")
    StyleControlTheme(tIconFade, UI_Dark_Mode)
    sldIconFade := g.AddSlider("x" (lay.ix + 74) " y508 w" (lay.colW - 74 - 58) " NoTicks ToolTip +AltSubmit Range0-2000", Icon_Fade_Ms)
    txtIconFade := g.AddText("x" (lay.ix + lay.colW - 54) " y510 w54 +0x100", Icon_Fade_Ms " ms")
    StyleControlTheme(sldIconFade, UI_Dark_Mode)
    sldIconFade.OnEvent("Change", (*) => (txtIconFade.Text := sldIconFade.Value " ms", DllCall("RedrawWindow", "Ptr", sldIconFade.Hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x0101), MarkSettingsDirty()))
            for c in [tIconFade, sldIconFade, txtIconFade] {
        c.Visible := false    ; icons now hide instantly (a fade flashed black), so the fade slider is hidden
    }
    RegisterTip(t21, "Idle delay (in seconds) before hiding the mouse cursor and hiding desktop icons.")
    RegisterTip(edtDeskIdle, "Idle delay (in seconds) before hiding the mouse cursor and fading out desktop icons.")

           deskIconCtrls  := [tIconFade, sldIconFade, txtIconFade]
    deskDelayCtrls := [t21, edtDeskIdle, udDesk]
    syncDeskHideState := (markDirty := true) => (
        SetControlsEnabled(deskIconCtrls, !!chkDeskHide.Value),
        SetControlsEnabled(deskDelayCtrls, !!chkDeskHide.Value || !!chkCursorHide.Value),
        (markDirty ? MarkSettingsDirty() : 0)
    )
    chkDeskHide.OnEvent("Click", (*) => syncDeskHideState(true))
    chkCursorHide.OnEvent("Click", (*) => syncDeskHideState(true))
    syncDeskHideState(false)

    return {chkCareTbar: chkCareTbar, chkCursorHide: chkCursorHide, chkDeskHide: chkDeskHide, chkRefreshRem: chkRefreshRem
        , ddlAlertStyle: ddlAlertStyle, ddlPopupMon: ddlPopupMon, ddlPopupSound: ddlPopupSound
        , edtDeskIdle: edtDeskIdle, edtRefreshDays: edtRefreshDays, edtRefreshHours: edtRefreshHours, edtRefreshMins: edtRefreshMins
        , sldIconFade: sldIconFade, syncDeskHideState: syncDeskHideState, syncRefreshRemState: syncRefreshRemState}
}

; Progress bar and "next reminder" line in the Pixel Refresh box; stops by itself once Settings is closed
CareRefreshBarStart(bar, txt) {
    static timer := 0
    if timer {
        SetTimer(timer, 0)
    }
    timer := Tick
    SetTimer(timer, 2000)
    Tick()

    Tick() {
        try {
            st := GetOledRefreshStatus()
            bar.Value := Round(Min(100.0, st.pct) * 10)
            line := st.thresholdMs <= 0 || st.pct = 0 && st.remainingMs = 0 ? "Reminder is off"
                : st.state = 2 ? "Pixel refresh is due"
                : Floor(st.pct) "% of your interval, " FormatDuration(st.remainingMs, false) " to go"
            if (txt.Text != line) {
                txt.Text := line
            }
        } catch {
            SetTimer(timer, 0)    ; the window is gone
        }
    }
}

; Builds the Stats tab into g / tabs and returns the controls the Apply and Reset code in OpenSettingsGui needs.
BuildStatsTab(g, tabs, lay, statsTabIdx, priInfo, monCount, extraIndices, extraSummary, extraTabMap) {
    global Debug_Log_Enabled, SettingsTabTipMap, UI_Dark_Mode, oledActiveMsSinceRefresh, primaryDimBlackoutTriggers, primaryDimmedMs
    global primaryUndimmedMs, primaryWakeCount, scriptStartTick, UiTextColorMap

    ; --------------------------------------------------------------------------
    ; TAB: STATS (WITH DEBUG TELEMETRY, LOG PATH & OPEN LOG BUTTON)
    ; --------------------------------------------------------------------------
    ; GUI -> logic: Stats tab. OledCare.ahk (stats / resets), Logging.ahk (debug log)
    tabs.UseTab(statsTabIdx)
    boxStPri := AddSectionBox(g, lay.bx, 46, lay.bw, 150, "Monitor 1 Stats", UI_Dark_Mode)
    RegisterGroupTitleTip(boxStPri, 150, priInfo)
    ; Monitor 1: six stat tiles (small caption above a larger value), three per row. The first row carries the same tray icons
    ; as the Help tab legend; values are coloured to match (Dimmed blue, Active green, since-refresh yellow).
    tileW := lay.iw // 3
    MakeStatTile(colIdx, rowIdx, caption, initText, iconBadge, iconDim, withIcon, colDark, colLight) {
        tx := 42 + colIdx * tileW
        ty := 68 + rowIdx * 44
        if withIcon {
            hIc := GetCachedStateIcon(iconBadge, iconDim)
            if hIc {
                g.AddPicture("x" tx " y" (ty + 6) " w24 h24", "HICON:*" hIc)
            }
        }
        capCtl := g.AddText("x" (tx + 32) " y" ty " w" (tileW - 40) " h19 +0x100", caption)
        valCtl := g.AddText("x" (tx + 32) " y" (ty + 19) " w" (tileW - 40) " h23 +0x100", initText)
        StyleControlTheme(capCtl, UI_Dark_Mode, true)
        StyleControlTheme(valCtl, UI_Dark_Mode)
        valCtl.SetFont("s11 bold", "Segoe UI")
        if (colDark != "") {
            UiTextColorMap[valCtl.Hwnd] := UI_Dark_Mode ? colDark : colLight
        }
        return valCtl
    }
    statTiles := Map()
    statTiles["dim"]   := MakeStatTile(0, 0, "Dimmed / blackout time", FormatDuration(primaryDimmedMs), 0, 2, true, 0x5AC8FA, 0x0A6FD0)
    statTiles["act"]   := MakeStatTile(1, 0, "Active time", FormatDuration(primaryUndimmedMs), 0, 0, true, 0x6EE7B7, 0x0F8A5F)
    statTiles["since"] := MakeStatTile(2, 0, "Active since pixel refresh", FormatDuration(oledActiveMsSinceRefresh), 1, 0, true, 0xFFD60A, 0xB58900)
    statTiles["trig"]  := MakeStatTile(0, 1, "Dim / blackout triggers", primaryDimBlackoutTriggers, 0, 0, false, "", "")
    statTiles["wake"]  := MakeStatTile(1, 1, "Wakes", primaryWakeCount, 0, 0, false, "", "")
    statTiles["up"]    := MakeStatTile(2, 1, "Session uptime", FormatDuration(A_TickCount - scriptStartTick), 0, 0, false, "", "")
    btnResetStPri := g.AddButton("x" (lay.ir - 126) " y160 w126 h26", "Reset Monitor 1")
    StyleControlTheme(btnResetStPri, UI_Dark_Mode)
    RegisterTip(btnResetStPri, "Resets Monitor 1 dimmed/active time, triggers, wakes, and active time since pixel refresh.")

    ; One compact row per extra monitor (up to 4 rows for 5 monitors); the box grows with the monitor count and everything below moves down.
    extraStatTitle := (monCount <= 1) ? "Additional Monitors Stats" : ((monCount = 2) ? "Monitor 2 Stats" : "Monitors 2–" monCount " Stats")
    extraResetLabel := (monCount <= 2) ? "Reset Monitor 2" : "Reset Monitors 2–" monCount
    extraTipForStats := (extraSummary != "") ? extraSummary : "No additional monitors connected"
    statIdxList := extraIndices
    statMonCount := monCount
    if (STATS_TEST_FAKE_MONITORS > 1) {    ; layout test: pretend there are that many monitors (Stats tab only)
        statIdxList := []
        Loop STATS_TEST_FAKE_MONITORS - 1 {
            statIdxList.Push(A_Index + 1)
        }
        statMonCount := STATS_TEST_FAKE_MONITORS
        extraStatTitle := (statMonCount = 2) ? "Monitor 2 Stats" : "Monitors 2–" statMonCount " Stats"
        extraResetLabel := (statMonCount = 2) ? "Reset Monitor 2" : "Reset Monitors 2–" statMonCount
    }
    statRows := Max(1, statIdxList.Length)
    statPitch := 26    ; row spacing of the per-monitor lines (Monitor 1 box uses 24)
    statRowsTop := (statIdxList.Length > 0) ? 248 : 224    ; with extra monitors a column header row sits above the rows
    statBtnY := statRowsTop + statPitch * statRows + 8
    statBoxH := (statBtnY + 26 + 10) - 202
    statDy := statBoxH - 118
    boxStSec := AddSectionBox(g, lay.bx, 202, lay.bw, statBoxH, extraStatTitle, UI_Dark_Mode)
    statSecRows := []
    statTips := []
    if (statIdxList.Length = 0) {
        c := g.AddText("x42 y224 w" lay.iw " +0x100", "No additional monitors connected")
        StyleControlTheme(c, UI_Dark_Mode)
        statSecRows.Push({idx: 0, ctrl: c})
    } else {
        ; Aligned table: header row (Dimmed / Active / Triggers / Wakes) and one row per extra monitor
        nameW := 92
        restW := lay.iw - nameW
        colX := [42, 42 + nameW, 42 + nameW + Round(restW * 0.30), 42 + nameW + Round(restW * 0.60), 42 + nameW + Round(restW * 0.80)]
        colW := [nameW - 8, Round(restW * 0.30) - 8, Round(restW * 0.30) - 8, Round(restW * 0.20) - 8, Round(restW * 0.20) - 8]
        headTexts := ["Monitor", "Dimmed / blackout", "Active", "Triggers", "Wakes"]
        for hi, headText in headTexts {
            hc := g.AddText("x" colX[hi] " y226 w" colW[hi] " h18 +0x100", headText)
            StyleControlTheme(hc, UI_Dark_Mode, true)
        }
        for mIdxStat in statIdxList {
            ry := statRowsTop + statPitch * (A_Index - 1)
            vals := StatsExtraRowValues(mIdxStat)
            nameC := g.AddText("x" colX[1] " y" ry " w" colW[1] " h22 +0x100", "Monitor " mIdxStat)
            dimC  := g.AddText("x" colX[2] " y" ry " w" colW[2] " h22 +0x100", vals[1])
            actC  := g.AddText("x" colX[3] " y" ry " w" colW[3] " h22 +0x100", vals[2])
            trigC := g.AddText("x" colX[4] " y" ry " w" colW[4] " h22 +0x100", vals[3])
            wakeC := g.AddText("x" colX[5] " y" ry " w" colW[5] " h22 +0x100", vals[4])
            for rc in [nameC, dimC, actC, trigC, wakeC] {
                StyleControlTheme(rc, UI_Dark_Mode)
            }
            nameC.SetFont("s9.5 bold", "Segoe UI")
            UiTextColorMap[dimC.Hwnd] := UI_Dark_Mode ? 0x5AC8FA : 0x0A6FD0
            UiTextColorMap[actC.Hwnd] := UI_Dark_Mode ? 0x6EE7B7 : 0x0F8A5F
            statSecRows.Push({idx: mIdxStat, ctrl: nameC, name: nameC, dim: dimC, act: actC, trig: trigC, wake: wakeC})
            ; hover tip per monitor: the same text the monitor's own tab shows (name, resolution, ...)
            rowTip := ""
            if extraTabMap.Has(mIdxStat) {
                try rowTip := SettingsTabTipMap[extraTabMap[mIdxStat]]
            }
            if (rowTip = "") {
                try rowTip := GetMonitorHoverInfo(mIdxStat)
            }
            if (rowTip = "") {
                rowTip := "Monitor " mIdxStat
            }
            if !InStr(rowTip, "Monitor " mIdxStat) {
                rowTip := "Monitor " mIdxStat ": " rowTip
            }
            for rc in [nameC, dimC, actC, trigC, wakeC] {
                RegisterTip(rc, rowTip)
            }
            statTips.Push(rowTip)
        }
    }
    if (statTips.Length > 0) {    ; the box title lists every monitor, one per line
        RegisterGroupTitleTip(boxStSec, 195, JoinArray(statTips, "`n"))
    } else {
        RegisterGroupTitleTip(boxStSec, 195, extraTipForStats)
    }
    ; With more than one extra monitor the reset has a drop-down: all extra monitors (2+) or just one of them.
    ddlResetSec := ""
    if (statIdxList.Length > 1) {
        resetChoices := ["All extra monitors (" statIdxList[1] "–" statIdxList[statIdxList.Length] ")"]
        for mIdxChoice in statIdxList {
            resetChoices.Push("Monitor " mIdxChoice " only")
        }
        ddlResetSec := g.AddDropDownList("x" (lay.ir - 126 - 8 - 190) " y" (statBtnY + 1) " w190 r" resetChoices.Length " Choose1", resetChoices)
        StyleControlTheme(ddlResetSec, UI_Dark_Mode)
        RegisterTip(ddlResetSec, "Choose which monitor to reset: every extra monitor, or just one of them. Monitor 1 is never affected (it has its own Reset button above).")
        extraResetLabel := "Reset"
    }
    btnResetStSec := g.AddButton("x" (lay.ir - 126) " y" statBtnY " w126 h26", extraResetLabel)
    StyleControlTheme(btnResetStSec, UI_Dark_Mode)
    if IsObject(ddlResetSec) {
        RegisterTip(btnResetStSec, "Resets the monitor chosen in the drop-down: dimmed/active time, triggers, and wakes.")
    } else {
        RegisterTip(btnResetStSec, (monCount <= 2) ? "Resets Monitor 2 dimmed/active time, triggers, and wakes." : "Resets Monitors 2–" monCount " dimmed/active time, triggers, and wakes.")
    }

    ; ---- Weekly report + CSV export (scripts\UsageStats.ahk). Built only when a button is clicked: no background work. ----
    wkY := 326 + statDy
    boxWk := AddSectionBox(g, lay.bx, wkY, lay.bw, 76, "Weekly Report && Export", UI_Dark_Mode)
    txtWkHint := g.AddText("x42 y" (wkY + 22) " w" lay.iw " +0x100", "Per-day dim / active time, wakes and pixel refreshes. Built only when you click.")
    btnWkOpen := g.AddButton("x42 y" (wkY + 42) " w178 h26", "📊  Open Weekly Report")
    wkExpLabels := UsageStats.ExportLabels(false)
    btnWkCsv  := g.AddButton("x+8 yp w126 h26", "📄  Export CSV")
    ddlWkCsv  := g.AddDropDownList("x+8 yp+1 w190 r" wkExpLabels.Length " Choose" wkExpLabels.Length, wkExpLabels)
    StyleControlTheme(txtWkHint, UI_Dark_Mode, true)
    StyleControlTheme(btnWkOpen, UI_Dark_Mode)
    StyleControlTheme(ddlWkCsv, UI_Dark_Mode)
    StyleControlTheme(btnWkCsv, UI_Dark_Mode)
    RegisterTip(ddlWkCsv, "Which days to put in the CSV: today, the last 7 / 14 / 30 / 90 days, this or last month, this year, or everything recorded.")
    RegisterTip(btnWkOpen, "Opens a report for this week, last week, the last 7 / 30 days or everything recorded, with a per-day table, week-over-week comparison and pixel refresh info. Nothing is calculated until you click.")
    RegisterTip(btnWkCsv, "Saves the range chosen in the drop-down as a CSV file (one row per day and monitor) that opens in Excel or Google Sheets. The Reset buttons above do not delete this history.")
    btnWkOpen.OnEvent("Click", (*) => UsageStats.ShowReport())
    btnWkCsv.OnEvent("Click", (*) => UsageStats.ExportByIndex(ddlWkCsv.Value, false))
    statDy += 84    ; everything below moves down by the height of this box

   boxDbg := AddSectionBox(g, lay.bx, 326 + statDy, lay.bw, 120, "Debug Log", UI_Dark_Mode)
    chkDebugLog := g.AddCheckbox("x42 y" (348 + statDy) " w276 Checked" Debug_Log_Enabled, "Write debug log")
    global DebugLogChkCtrl
    DebugLogChkCtrl := chkDebugLog
    StyleControlTheme(chkDebugLog, UI_Dark_Mode)
    RegisterTip(chkDebugLog, "Appends state, display mode, session lock, and dim/wake events to the configured log file.")
    chkDebugLog.OnEvent("Click", MarkSettingsDirty)

    btnOpenDbgLog := g.AddButton("x" (lay.ir - 114) " y" (345 + statDy) " w114 h26", "📂  Debug Log")
    StyleControlTheme(btnOpenDbgLog, UI_Dark_Mode)
    RegisterTip(btnOpenDbgLog, "Opens the log viewer (Notepad is still available from there).")
    btnOpenDbgLog.OnEvent("Click", (*) => OpenDebugLogFile(edtDbgLogPath.Value))

    lblDbgPath := g.AddText("x42 y" (386 + statDy) " w72 h20 +0x100", "Save To")
    edtDbgLogPath := g.AddEdit("x116 y" (382 + statDy) " w" (lay.ir - 72 - 6 - 116) " h26 -Multi", GetEffectiveDebugLogPath())
    btnBrowseDbgLog := g.AddButton("x" (lay.ir - 72) " y" (382 + statDy) " w72 h26", "Browse...")
    StyleControlTheme(lblDbgPath, UI_Dark_Mode)
    StyleControlTheme(edtDbgLogPath, UI_Dark_Mode)
    StyleControlTheme(btnBrowseDbgLog, UI_Dark_Mode)
    RegisterTip(edtDbgLogPath, "Where the debug log is saved (leave blank or use default to write next to the script).")
    RegisterTip(btnBrowseDbgLog, "Choose where to save the debug log file.")
    edtDbgLogPath.OnEvent("Change", MarkSettingsDirty)
    btnBrowseDbgLog.OnEvent("Click", (*) => BrowseDebugLogPath(edtDbgLogPath))

    txtDbgHint := g.AddText("x42 y" (414 + statDy) " w" lay.iw " h20 +0x100", "Default: logs\debug.log")
    StyleControlTheme(txtDbgHint, UI_Dark_Mode, true)

    btnStResetAll := g.AddButton("x28 y" (454 + statDy) " w126 h28", "Reset All Stats")
    StyleControlTheme(btnStResetAll, UI_Dark_Mode)
    RegisterTip(btnStResetAll, "Resets all saved statistics and pixel refresh timer for all monitors.")

    refreshStatsTabLabels := (*) => StatsTabFillLabels()

    RegisterStatsTabLive(statsTabIdx, statTiles, statSecRows)
    btnResetStPri.OnEvent("Click", (*) => (
        ResetMonitor1Stats(),
        refreshStatsTabLabels()
    ))
    btnResetStSec.OnEvent("Click", (*) => (
        StatsResetExtraChoice(ddlResetSec, statIdxList),
        refreshStatsTabLabels()
    ))
    btnStResetAll.OnEvent("Click", (*) => (
        ResetAllCareAndStats(),
        refreshStatsTabLabels()
    ))

    return {chkDebugLog: chkDebugLog, edtDbgLogPath: edtDbgLogPath}
}

; ------------------------------------------------------------------------------
; Moved out of OLED_Engine.ahk unchanged: refresh reminder popup, OLED Care status window, Stats tab live updates
; ------------------------------------------------------------------------------
GetSafePopupMonitorWorkArea(targetMonIdx) {
    monCount := GetDetectedMonitorCount()
    priIdx := MonitorGetPrimary()

    ; Primary: requested monitor (1-5)
    if (targetMonIdx >= 1 && targetMonIdx <= monCount) {
        try {
            MonitorGetWorkArea(targetMonIdx, &wL, &wT, &wR, &wB)
            if (wR > wL && wB > wT) {
                return { ok: true, monIdx: targetMonIdx, fallback: false, l: wL, t: wT, r: wR, b: wB }
            }
        }
    }

    ; Backup 1: revert to main/primary monitor if selected monitor disconnected
    try {
        MonitorGetWorkArea(priIdx, &wL, &wT, &wR, &wB)
        if (wR > wL && wB > wT) {
            return { ok: true, monIdx: priIdx, fallback: true, l: wL, t: wT, r: wR, b: wB }
        }
    }

    ; Backup 2: virtual screen bounds fallback
    return { ok: false, monIdx: priIdx, fallback: true, l: 0, t: 0, r: A_ScreenWidth, b: A_ScreenHeight }
}

CloseRefreshPromptGui(*) {
    global RefreshPromptGui, lastHoveredKey
    lastHoveredKey := ""
    FloatTipHide()
    if IsObject(RefreshPromptGui) {
        try RefreshPromptGui.Destroy()
    }
    RefreshPromptGui := ""
}

; GUI -> logic: pixel-refresh popup window. Timing / when it fires: OledCare.ahk
ShowRefreshReminderPopup() {
    global RefreshPromptGui, UI_Dark_Mode, ThemeBgRgb, oledActiveMsSinceRefresh, OLED_Refresh_Popup_Sound, OLED_Refresh_Popup_Monitor

    if IsObject(RefreshPromptGui) {
        try {
            area := GetSafePopupMonitorWorkArea(OLED_Refresh_Popup_Monitor)
            WinGetPos(, , &gw, &gh, RefreshPromptGui.Hwnd)
            if (area.ok && gw > 0 && gh > 0) {
                px := Max(area.l, Min(area.r - gw, area.l + ((area.r - area.l - gw) // 2)))
                py := Max(area.t, Min(area.b - gh, area.t + ((area.b - area.t - gh) // 2)))
                RefreshPromptGui.Show("x" px " y" py " NoActivate")
            } else {
                RefreshPromptGui.Show("AutoSize Center NoActivate")
            }
            PlaySoundByName(OLED_Refresh_Popup_Sound)
            return
        }
    }

    area := GetSafePopupMonitorWorkArea(OLED_Refresh_Popup_Monitor)
    g := Gui("+AlwaysOnTop +ToolWindow -MinimizeBox", "! Pixel Refresh Reminder")
    PanelZones._ThemePopup(g, UI_Dark_Mode)    ; [solid-popup] no blur / see-through on this reminder
    g.BackColor := Format("{:06X}", ThemeBgRgb)
    try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", g.Hwnd, "UInt", 38, "Int*", 1, "UInt", 4)    ; system backdrop: none
    g.MarginX := 16
    g.MarginY := 14

    accent := Format("{:06X}", BgrSwap(GetWindowsAccentColorBGR()))
    g.AddProgress("x0 y0 w420 h5 -E0x20000 Background" accent)
    title := g.AddText("x24 y24 w372", "Time for a pixel refresh")
    title.SetFont("s15 bold", "Segoe UI")
    lblA := g.AddText("x24 y68 w180", "Active time")
    lblB := g.AddText("x216 y68 w180", "Reminder interval")
    valA := g.AddText("x24 y88 w186", FormatDuration(oledActiveMsSinceRefresh))
    valB := g.AddText("x216 y88 w186", FormatRefreshIntervalLabel())
    for v in [valA, valB] {
        v.SetFont("s13 w600", "Segoe UI")
    }
    g.AddText("x24 y126 w372 h2 0x10")
    fbNote := area.fallback ? "`n(Monitor " OLED_Refresh_Popup_Monitor " is disconnected, so this is on Monitor " area.monIdx ".)" : ""
    txtMsg := g.AddText("x24 y140 w372", "Open your monitor's own menu (OSD) and run Pixel Refresh. Then press the button below." fbNote)
    txtMsg.SetFont("s10", "Segoe UI")
    for c in [title, lblA, lblB, valA, valB, txtMsg] {
        StyleControlTheme(c, UI_Dark_Mode)
    }
    btnReset := g.AddButton("x24 y200 w236 h36", "I've refreshed it")
    btnLater := g.AddButton("x270 yp w126 h36 Default", "Remind me later")
    StyleControlTheme(btnReset, UI_Dark_Mode)
    StyleControlTheme(btnLater, UI_Dark_Mode)
    g.MarginX := 0, g.MarginY := 20    ; the accent bar reaches the right edge

    RegisterTip(btnReset, "Click this AFTER you have run the pixel refresh from your monitor's own menu. It sets the active-time counter back to zero and clears the reminder.")
    RegisterTip(btnLater, "Hides this reminder for now. If a refresh is still due you will be reminded again in about 15 minutes.")
    btnReset.OnEvent("Click", (*) => (MarkPixelRefreshed(), CloseRefreshPromptGui()))
    btnLater.OnEvent("Click", CloseRefreshPromptGui)
    g.OnEvent("Close", CloseRefreshPromptGui)
    g.OnEvent("Escape", CloseRefreshPromptGui)

    RefreshPromptGui := g
    SetTimer(PollHoverTooltip, 80)
    g.Show("AutoSize Hide")
    WinGetPos(, , &gw, &gh, g.Hwnd)
    if (area.ok && gw > 0 && gh > 0) {
        px := Max(area.l, Min(area.r - gw, area.l + ((area.r - area.l - gw) // 2)))
        py := Max(area.t, Min(area.b - gh, area.t + ((area.b - area.t - gh) // 2)))
        ShowWithFade(g, "x" px " y" py " NoActivate")
    } else {
        ShowWithFade(g, "AutoSize Center NoActivate")
    }
    PlaySoundByName(OLED_Refresh_Popup_Sound)
}

; ==============================================================================
; 6. WINDOWS HDR STATE / TOGGLE (STRICT CAPABILITY CHECK) & CONTEXT DETECTION
; ==============================================================================
;   -> this section now lives in: scripts\HdrControl.ahk, scripts\WindowContext.ahk, scripts\DimLevels.ahk
; ==============================================================================
; 7. OLED CARE STATE & STATS PERSISTENCE / POPUP
; ==============================================================================
UpdateOledCareAlertUi() {
    global CareUiRefs, CareTabIdx, SettingsGui, SettingsTabsCtrl, UI_Dark_Mode, oledActiveMsSinceRefresh
    st := GetOledRefreshStatus()
    isAlert := (st.state >= 1)

    ; Tab caption: "! OLED Care" when due / overdue
    try {
        if (IsObject(SettingsGui) && IsObject(SettingsTabsCtrl) && CareTabIdx > 0) {
            SetTabItemText(SettingsTabsCtrl.Hwnd, CareTabIdx - 1, isAlert ? "! OLED Care" : "OLED Care")
        }
    }

    ; Section header
    try {
        if (CareUiRefs.Has("box") && IsObject(CareUiRefs["box"])) {
            ; group-box title is intentionally static: rewriting it wipes the controls drawn inside it
        }
    }
    try {
        if (CareUiRefs.Has("secBang") && IsObject(CareUiRefs["secBang"])) {
            CareUiRefs["secBang"].Text := isAlert ? "!" : ""
            CareUiRefs["secBang"].Visible := isAlert
        }
    }

    ; Mark Pixel Refreshed button + side note
    try {
        if (CareUiRefs.Has("btn") && IsObject(CareUiRefs["btn"])) {
            newBtnTxt := isAlert ? "[!] Mark Pixel Refreshed" : "Mark Pixel Refreshed"
            if (CareUiRefs["btn"].Text != newBtnTxt) {
                CareUiRefs["btn"].Text := newBtnTxt
            }
            if isAlert {
                CareUiRefs["btn"].SetFont("s9.5 bold cFF3B30", "Segoe UI")
            } else {
                CareUiRefs["btn"].SetFont("s9.5 norm " (UI_Dark_Mode ? "cFFFFFF" : "c000000"), "Segoe UI")
            }
        }
    }
    try {
        if (CareUiRefs.Has("btnBang") && IsObject(CareUiRefs["btnBang"])) {
            CareUiRefs["btnBang"].Text := isAlert ? "! Pixel refresh is due" : ""
        }
    }
   try {
        if (CareUiRefs.Has("hoursTxt") && IsObject(CareUiRefs["hoursTxt"])) {
            CareUiRefs["hoursTxt"].Text := "Active time since refresh: " FormatDuration(oledActiveMsSinceRefresh)
        }
    }
}

SetTabItemText(hTab, idx0, text) {
    static lastText := Map()
    key := hTab "_" idx0
    if (lastText.Has(key) && lastText[key] = text) {
        return
    }
    lastText[key] := text
    ; TCM_SETITEMW with TCIF_TEXT
    tci := Buffer(A_PtrSize = 8 ? 40 : 28, 0)
    NumPut("UInt", 0x0001, tci, 0)
    NumPut("Ptr", StrPtr(text), tci, A_PtrSize = 8 ? 16 : 12)
    DllCall("SendMessageW", "Ptr", hTab, "UInt", 0x133D, "Ptr", idx0, "Ptr", tci.Ptr, "Ptr")
    DllCall("InvalidateRect", "Ptr", hTab, "Ptr", 0, "Int", 0)
}

; GUI -> logic: Stats window. Numbers come from OledCare.ahk
ShowOledCareStatus(*) {
    global StatsPromptGui, StatsTimerActive, UI_Dark_Mode, oledActiveMsSinceRefresh, scriptStartTick
    global primaryDimmedMs, primaryUndimmedMs, secondaryDimmedMs, secondaryUndimmedMs
    global primaryWakeCount, secondaryWakeCount, primaryDimBlackoutTriggers, secondaryDimBlackoutTriggers

    if IsObject(StatsPromptGui) {
        try {
            RefreshStatsGuiFields()
            StatsPromptGui.gui.Show()
            return
        }
    }

    monCount := GetDetectedMonitorCount()
    priIdx := MonitorGetPrimary()
    priInfo := GetMonitorHoverInfo(priIdx)

    g := Gui("+AlwaysOnTop +ToolWindow -MinimizeBox", "Stats")
    ApplyGuiTheme(g, UI_Dark_Mode)
    g.MarginX := 16
    g.MarginY := 14

    boxPri := AddSectionBox(g, 16, 14, 412, 134, "Monitor 1 Stats", UI_Dark_Mode)
    RegisterGroupTitleTip(boxPri, 150, priInfo)
    txtPriLine1 := g.AddText("x28 y36 w388 +0x100", "Dimmed / Blackout: " FormatDuration(primaryDimmedMs) "  |  Active: " FormatDuration(primaryUndimmedMs))
    txtPriLine2 := g.AddText("x28 y58 w388 +0x100", "Dim / Blackout Triggers: " primaryDimBlackoutTriggers "  |  Wakes: " primaryWakeCount)
    txtPriLine3 := g.AddText("x28 y80 w388 +0x100", "Active time since refresh: " FormatDuration(oledActiveMsSinceRefresh))
    txtPriLine4 := g.AddText("x28 y102 w260 +0x100", "Session uptime: " FormatDuration(A_TickCount - scriptStartTick))
    btnResetPri := g.AddButton("x304 y114 w112 h24", "Reset Monitor 1")

    extraTitle := (monCount <= 1) ? "Additional Monitors Stats" : ((monCount = 2) ? "Monitor 2 Stats" : "Monitors 2–" monCount " Stats")
    extraReset := (monCount <= 2) ? "Reset Monitor 2" : "Reset Monitors 2–" monCount
    extraInfos := []
    Loop monCount {
        if (A_Index != priIdx) {
            extraInfos.Push(GetMonitorHoverInfo(A_Index))
        }
    }
    extraTip := (extraInfos.Length > 0) ? JoinArray(extraInfos, "  |  ") : "No additional monitors connected"

    boxSec := AddSectionBox(g, 16, 156, 412, 108, extraTitle, UI_Dark_Mode)
    RegisterGroupTitleTip(boxSec, 195, extraTip)
    txtSecLine1 := g.AddText("x28 y178 w388 +0x100", (monCount <= 1) ? "No additional monitors connected" : ("Dimmed / Blackout: " FormatDuration(secondaryDimmedMs) "  |  Active: " FormatDuration(secondaryUndimmedMs)))
    txtSecLine2 := g.AddText("x28 y200 w388 +0x100", "Dim / Blackout Triggers: " secondaryDimBlackoutTriggers "  |  Wakes: " secondaryWakeCount)
    btnResetSec := g.AddButton("x304 y230 w112 h24", extraReset)

    btnSettings := g.AddButton("x16 y276 w118 h28", "Open Settings")
    btnResetAll := g.AddButton("x+8 yp w124 h28", "Reset All Stats")
    btnClose    := g.AddButton("x+8 yp w84 h28 Default", "Close")

    for ctrl in [txtPriLine1, txtPriLine2, btnResetPri, txtSecLine1, btnResetSec, btnSettings, btnResetAll, btnClose] {
        StyleControlTheme(ctrl, UI_Dark_Mode)
    }
    StyleControlTheme(txtPriLine3, UI_Dark_Mode, true)
    StyleControlTheme(txtPriLine4, UI_Dark_Mode, true)
    StyleControlTheme(txtSecLine2, UI_Dark_Mode, true)

    btnResetPri.OnEvent("Click", (*) => ResetMonitor1Stats())
    btnResetSec.OnEvent("Click", (*) => ResetMonitor2PlusStats())
    btnSettings.OnEvent("Click", (*) => (CloseStatsPromptGui(), OpenSettingsGui(1)))
    btnResetAll.OnEvent("Click", (*) => ResetAllCareAndStats())
    btnClose.OnEvent("Click", CloseStatsPromptGui)
    g.OnEvent("Close", CloseStatsPromptGui)
    g.OnEvent("Escape", CloseStatsPromptGui)

    StatsPromptGui := {
        gui: g,
        pri1: txtPriLine1,
        pri2: txtPriLine2,
        pri3: txtPriLine3,
        pri4: txtPriLine4,
        sec1: txtSecLine1,
        sec2: txtSecLine2
    }
    StatsTimerActive := true
    SetTimer(RefreshStatsGuiFields, 1000)
    SetTimer(PollHoverTooltip, 80)
    ShowWithFade(g, "AutoSize Center")
}

; Settings > Stats tab: the numbers tick once a second, but only while Settings is open, on screen (not minimized / hidden) and
; showing the Stats tab. Anywhere else the timer does nothing. Text is only written when it changed.
RegisterStatsTabLive(tabIdx, tiles, secRows) {
    global StatsTabRefs
    StatsTabRefs := {tab: tabIdx, tiles: tiles, rows: secRows}
}

; One tray-style state icon per (badge, dim) pair, drawn once and reused every time Settings opens (destroyed on exit with the rest)
GetCachedStateIcon(badge, dim) {
    static cache := Map()
    global aboutLegendIcons
    key := badge "," dim
    if !cache.Has(key) {
        h := CreateMinimalistMonitorIcon(badge, dim)
        if !h {
            return 0
        }
        cache[key] := h
        aboutLegendIcons.Push(h)
    }
    return cache[key]
}

; The four values of one extra-monitor row on the Stats tab: [dimmed, active, triggers, wakes]
StatsExtraRowValues(idx) {
    if (STATS_TEST_FAKE_MONITORS > 1) {    ; layout test: worst-case long sample text
        return ["99d 23h 59m 59s", "99d 23h 59m 59s", "99999", "99999"]
    }
    m := ExtraMonStatsMap()
    dim := 0, und := 0, trig := 0, wake := 0
    if m.Has(idx) {
        st := m[idx]
        dim := st.dim, und := st.undim, trig := st.trig, wake := st.wake
    }
    return [FormatDuration(dim), FormatDuration(und), trig, wake]
}

; Stats tab "Reset" for the extra monitors: choice 1 = all of them, choice 2.. = one monitor from the list (no drop-down = all).
StatsResetExtraChoice(ddl, idxList) {
    sel := IsObject(ddl) ? ddl.Value : 1
    if (sel <= 1 || sel - 1 > idxList.Length) {
        ResetMonitor2PlusStats()
    } else {
        ResetExtraMonitorStats(idxList[sel - 1])
    }
}

StatsExtraRowText(idx) {
    if (STATS_TEST_FAKE_MONITORS > 1) {    ; layout test: worst-case long sample text
        return "Monitor " idx "   Dimmed 99d 23h 59m 59s  |  Active 99d 23h 59m 59s  |  Triggers 99999  |  Wakes 99999"
    }
    m := ExtraMonStatsMap()    ; defined in scripts\OledCare.ahk
    dim := 0, und := 0, trig := 0, wake := 0
    if m.Has(idx) {
        st := m[idx]
        dim := st.dim, und := st.undim, trig := st.trig, wake := st.wake
    }
    return "Monitor " idx "   Dimmed " FormatDuration(dim) "  |  Active " FormatDuration(und) "  |  Triggers " trig "  |  Wakes " wake
}

StatsSetText(ctrl, txt) {
    try {
        if (ctrl.Text != txt) {
            ctrl.Text := txt
        }
    }
}

StatsTabLiveTick(*) {
    try {
        StatsTabLiveTickBody()
    } catch as err {
        try DebugLogEvent(Format("Stats tab live update error: {} ({}:{})", err.Message, err.File, err.Line), "ERROR")
    }
}

StatsTabLiveTickBody() {
    global SettingsGui, SettingsTabsCtrl, StatsTabRefs, oledActiveMsSinceRefresh, scriptStartTick
    global primaryDimmedMs, primaryUndimmedMs, secondaryDimmedMs, secondaryUndimmedMs
    global primaryWakeCount, secondaryWakeCount, primaryDimBlackoutTriggers, secondaryDimBlackoutTriggers
    if (!IsObject(SettingsGui) || !IsObject(StatsTabRefs)) {
        SetTimer(StatsTabLiveTick, 0)
        return
    }
    try {
        if (WinGetMinMax("ahk_id " SettingsGui.Hwnd) = -1 || !DllCall("IsWindowVisible", "Ptr", SettingsGui.Hwnd, "Int")) {
            return
        }
    } catch {
        return
    }
    curTab := 0
    try curTab := SettingsTabsCtrl.Value
    if (curTab != StatsTabRefs.tab) {
        return
    }
    StatsTabFillLabels()
}

StatsTabFillLabels() {
    global StatsTabRefs, oledActiveMsSinceRefresh, scriptStartTick
    global primaryDimmedMs, primaryUndimmedMs, primaryWakeCount, primaryDimBlackoutTriggers
    if !IsObject(StatsTabRefs) {
        return
    }
    r := StatsTabRefs
    tl := r.tiles
    StatsSetText(tl["dim"], FormatDuration(primaryDimmedMs))
    StatsSetText(tl["act"], FormatDuration(primaryUndimmedMs))
    StatsSetText(tl["since"], FormatDuration(oledActiveMsSinceRefresh))
    StatsSetText(tl["trig"], primaryDimBlackoutTriggers)
    StatsSetText(tl["wake"], primaryWakeCount)
    StatsSetText(tl["up"], FormatDuration(A_TickCount - scriptStartTick))
    for row in r.rows {
        if (row.idx > 0) {
            v := StatsExtraRowValues(row.idx)
            StatsSetText(row.dim, v[1])
            StatsSetText(row.act, v[2])
            StatsSetText(row.trig, v[3])
            StatsSetText(row.wake, v[4])
        }
    }
}

RefreshStatsGuiFields(*) {
    global StatsPromptGui, StatsTimerActive, oledActiveMsSinceRefresh, scriptStartTick
    global primaryDimmedMs, primaryUndimmedMs, secondaryDimmedMs, secondaryUndimmedMs
    global primaryWakeCount, secondaryWakeCount, primaryDimBlackoutTriggers, secondaryDimBlackoutTriggers

    if !IsObject(StatsPromptGui) {
        if StatsTimerActive {
            StatsTimerActive := false
            SetTimer(RefreshStatsGuiFields, 0)
        }
        return
    }
    monCount := GetDetectedMonitorCount()
    try {
        StatsPromptGui.pri1.Text := "Dimmed / Blackout: " FormatDuration(primaryDimmedMs) "  |  Active: " FormatDuration(primaryUndimmedMs)
        StatsPromptGui.pri2.Text := "Dim / Blackout Triggers: " primaryDimBlackoutTriggers "  |  Wakes: " primaryWakeCount
        StatsPromptGui.pri3.Text := "Active time since refresh: " FormatDuration(oledActiveMsSinceRefresh)
        StatsPromptGui.pri4.Text := "Session uptime: " FormatDuration(A_TickCount - scriptStartTick)
        StatsPromptGui.sec1.Text := (monCount <= 1) ? "No additional monitors connected" : ("Dimmed / Blackout: " FormatDuration(secondaryDimmedMs) "  |  Active: " FormatDuration(secondaryUndimmedMs))
        StatsPromptGui.sec2.Text := "Dim / Blackout Triggers: " secondaryDimBlackoutTriggers "  |  Wakes: " secondaryWakeCount
    }
}

CloseStatsPromptGui(*) {
    global StatsPromptGui, StatsTimerActive, lastHoveredKey
    if StatsTimerActive {
        StatsTimerActive := false
        SetTimer(RefreshStatsGuiFields, 0)
    }
    lastHoveredKey := ""
    FloatTipHide()
    if IsObject(StatsPromptGui) {
        try StatsPromptGui.gui.Destroy()
    }
    StatsPromptGui := ""
}

; ---- moved here from OLED_Engine.ahk (tray UI) ----
CreateMinimalistMonitorIcon(badgeState := 0, dimState := 0) {    ; [tray-state] dimState: 0 Active, 1 Gentle dim (half-dark screen + light-blue dot), 2 Dimmed (dark screen + blue dot), 3 Paused (grey dot with bars), 4 Never dim (green dot); the dot sits top right, the pixel-refresh dot bottom right
    w := 32
    h := 32
    bi := Buffer(40, 0)
    NumPut("UInt", 40, bi, 0)
    NumPut("Int", w, bi, 4)
    NumPut("Int", -h, bi, 8)
    NumPut("UShort", 1, bi, 12)
    NumPut("UShort", 32, bi, 14)
    NumPut("UInt", 0, bi, 16)

    pBits := 0
    hdc := DllCall("GetDC", "Ptr", 0, "Ptr")
    hbmColor := DllCall("CreateDIBSection", "Ptr", hdc, "Ptr", bi.Ptr, "UInt", 0, "Ptr*", &pBits, "Ptr", 0, "UInt", 0, "Ptr")
    DllCall("ReleaseDC", "Ptr", 0, "Ptr", hdc)
    if (!hbmColor || !pBits) {
        return 0
    }

    DllCall("RtlZeroMemory", "Ptr", pBits, "UPtr", w * h * 4)

    accentBgr := GetWindowsAccentColorBGR()
    accR := accentBgr & 0xFF
    accG := (accentBgr >> 8) & 0xFF
    accB := (accentBgr >> 16) & 0xFF

    bezelCol  := 0xFFF2F4F8
    dimDiv    := (dimState = 2) ? 12 : ((dimState = 1) ? 2 : 1)
    screenCol := (0xFF << 24) | ((Max(18, accR // 3) // dimDiv) << 16) | ((Max(22, accG // 3) // dimDiv) << 8) | (Max(28, accB // 3) // dimDiv)
    glowCol   := (0xFF << 24) | ((accR // dimDiv) << 16) | ((accG // dimDiv) << 8) | (accB // dimDiv)
    standCol  := 0xFFD8DEE9
    badgeFill := (badgeState = 2) ? 0xFFFF3B30 : 0xFFFFD60A
    badgeRing := 0xFF141414
    dimBadgeFill := (dimState = 1) ? 0xFF5AC8FA : ((dimState = 2) ? 0xFF0A84FF : ((dimState = 3) ? 0xFF8E8E93 : 0xFF30D158))

    Loop h {
        y := A_Index - 1
        Loop w {
            x := A_Index - 1
            col := 0

            if (x >= 2 && x <= 29 && y >= 4 && y <= 21) {
                isCorner := ((x = 2 || x = 29) && (y = 4 || y = 21))
                if !isCorner {
                    if (x >= 4 && x <= 27 && y >= 6 && y <= 19) {
                        col := screenCol
                        if (y = 18 && x >= 6 && x <= 14) {
                            col := glowCol
                        }
                    } else {
                        col := bezelCol
                    }
                }
            }
            else if (x >= 14 && x <= 17 && y >= 22 && y <= 25) {
                col := standCol
            }
            else if (x >= 9 && x <= 22 && y >= 26 && y <= 27) {
                col := bezelCol
            }

            if (badgeState > 0) {
                dx := x - 23
                dy := y - 24
                distSq := (dx * dx) + (dy * dy)
                if (distSq <= 64) {    ; [tray-state] bigger dot (radius 8, was 6)
                    col := (distSq >= 49) ? badgeRing : badgeFill
                }
            }

            if (dimState > 0) {    ; [tray-state] dim-state dot, top right
                dx := x - 23
                dy := y - 8
                distSq := (dx * dx) + (dy * dy)
                if (distSq <= 64) {
                    col := (distSq >= 49) ? badgeRing : dimBadgeFill
                    if (dimState = 3 && distSq < 49 && y >= 4 && y <= 11 && ((x >= 20 && x <= 21) || (x >= 25 && x <= 26))) {
                        col := 0xFFFFFFFF
                    }
                }
            }

            if (col != 0) {
                NumPut("UInt", col, pBits + ((y * w + x) * 4), 0)
            }
        }
    }

    hbmMask := DllCall("CreateBitmap", "Int", w, "Int", h, "UInt", 1, "UInt", 1, "Ptr", 0, "Ptr")
    ii := Buffer(A_PtrSize = 8 ? 32 : 20, 0)
    NumPut("Int", 1, ii, 0)
    NumPut("Ptr", hbmMask, ii, A_PtrSize = 8 ? 16 : 12)
    NumPut("Ptr", hbmColor, ii, A_PtrSize = 8 ? 24 : 16)

    hIcon := DllCall("CreateIconIndirect", "Ptr", ii.Ptr, "Ptr")
    DllCall("DeleteObject", "Ptr", hbmColor)
    DllCall("DeleteObject", "Ptr", hbmMask)
    return hIcon
}

CreateStatusCircleIcon(badgeState := 1) {
    w := 16
    h := 16
    bi := Buffer(40, 0)
    NumPut("UInt", 40, bi, 0)
    NumPut("Int", w, bi, 4)
    NumPut("Int", -h, bi, 8)
    NumPut("UShort", 1, bi, 12)
    NumPut("UShort", 32, bi, 14)
    NumPut("UInt", 0, bi, 16)

    pBits := 0
    hdc := DllCall("GetDC", "Ptr", 0, "Ptr")
    hbmColor := DllCall("CreateDIBSection", "Ptr", hdc, "Ptr", bi.Ptr, "UInt", 0, "Ptr*", &pBits, "Ptr", 0, "UInt", 0, "Ptr")
    DllCall("ReleaseDC", "Ptr", 0, "Ptr", hdc)
    if (!hbmColor || !pBits) {
        return 0
    }
    DllCall("RtlZeroMemory", "Ptr", pBits, "UPtr", w * h * 4)

    fillCol := (badgeState = 2) ? 0xFFFF3B30 : 0xFFFFD60A
    ringCol := 0xFF1E1E1E
    Loop h {
        y := A_Index - 1
        Loop w {
            x := A_Index - 1
            dx := x - 7.5
            dy := y - 7.5
            distSq := (dx * dx) + (dy * dy)
            if (distSq <= 36) {
                col := (distSq >= 25) ? ringCol : fillCol
                NumPut("UInt", col, pBits + ((y * w + x) * 4), 0)
            }
        }
    }

    hbmMask := DllCall("CreateBitmap", "Int", w, "Int", h, "UInt", 1, "UInt", 1, "Ptr", 0, "Ptr")
    ii := Buffer(A_PtrSize = 8 ? 32 : 20, 0)
    NumPut("Int", 1, ii, 0)
    NumPut("Ptr", hbmMask, ii, A_PtrSize = 8 ? 16 : 12)
    NumPut("Ptr", hbmColor, ii, A_PtrSize = 8 ? 24 : 16)
    hIcon := DllCall("CreateIconIndirect", "Ptr", ii.Ptr, "Ptr")
    DllCall("DeleteObject", "Ptr", hbmColor)
    DllCall("DeleteObject", "Ptr", hbmMask)
    return hIcon
}

UpdateTrayRefreshVisuals(force := false) {
    global currentTrayBadgeState, currentTrayDimState, hActiveTrayIcon, hMinimalMonitorIcon, oledActiveMsSinceRefresh, trayHoverActive
    st := GetOledRefreshStatus()
    dimState := GetTrayDimState()    ; [tray-state]
    badgeChanged := (st.state != currentTrayBadgeState)
    stateChanged := (force || badgeChanged || dimState != currentTrayDimState)

    if stateChanged {
        currentTrayBadgeState := st.state
        currentTrayDimState := dimState
        applied := false
        try {
            newIcon := (st.state = 0 && dimState = 0) ? hMinimalMonitorIcon : CreateMinimalistMonitorIcon(st.state, dimState)
            if newIcon {
                TraySetIcon("HICON:*" newIcon)
                if (hActiveTrayIcon && hActiveTrayIcon != hMinimalMonitorIcon) {
                    try DllCall("DestroyIcon", "Ptr", hActiveTrayIcon)
                }
                hActiveTrayIcon := newIcon
                applied := true
            }
        }
        ; Backup plan if custom GDI icon fails
        if !applied {
            try {
                if (st.state = 2) {
                    TraySetIcon("imageres.dll", 94)
                } else if (st.state = 1) {
                    TraySetIcon("imageres.dll", 80)
                } else {
                    TraySetIcon("imageres.dll", 110)
                }
            }
        }
        if (force || badgeChanged) {    ; [tray-state] a dim-state change alone does not rebuild the menu (dim / wake already do)
            SetupTrayMenu()
            UpdateOledCareAlertUi()
        }
    }
    ; [tray-state] While the pointer is on the icon TrayHoverStep owns the tooltip (live countdown); a real state change still updates it.
    ; Otherwise the plain text is kept, and comes back once the pointer leaves.
    if (!trayHoverActive || stateChanged) {
        SetTrayTip(BuildTrayTip(st, dimState, trayHoverActive))
    }
}

; [tray-state] Dim state of the whole engine, from flags that already exist (no window scan, safe to call every second).
; 0 Active, 1 Gentle dim, 2 Dimmed (any monitor, idle or manual, blackout included), 3 Paused, 4 Never dim
GetTrayDimState() {
    global isAutomationPaused, isManualBlackoutOn, isManualPrimaryDimOn, isAutoPrimaryDimmed, isAutoExtraDimmed, isManualExtraDimOn
    global manualExtraMonSet, extraMonDimmedSet, primaryPreDimAlpha, extraMonPreDimSet
    if isAutomationPaused {
        return 3
    }
    if (isManualBlackoutOn || isManualPrimaryDimOn || isAutoPrimaryDimmed || isAutoExtraDimmed || isManualExtraDimOn
        || manualExtraMonSet.Count > 0 || extraMonDimmedSet.Count > 0) {
        return 2
    }
    neverDim := false
    try neverDim := IsExcludedProcessRunning()
    if neverDim {
        return 4
    }
    if (primaryPreDimAlpha > 0 || extraMonPreDimSet.Count > 0) {
        return 1
    }
    return 0
}

; [tray-state] Seconds until the soonest auto dim over all monitors, -1 when none is counting down.
; Uses the Live Status numbers, so it is only called while the pointer is on the tray icon.
TrayNextDimSeconds() {
    best := -1
    try {
        priIdx := MonitorGetPrimary()
        Loop GetDetectedMonitorCount() {
            c := GetLiveStatusParts(A_Index, A_Index = priIdx).countdown
            if (c >= 0 && (best < 0 || c < best)) {
                best := c
            }
        }
    }
    return best
}

; [tray-state] Which monitors are dimmed right now, e.g. "Monitor 1, 3" (flags only, no scan)
TrayDimmedMonitorsText() {
    global isManualBlackoutOn, isManualPrimaryDimOn, isAutoPrimaryDimmed, isAutoExtraDimmed, isManualExtraDimOn, manualExtraMonSet, extraMonDimmedSet
    mons := Map()
    if (isManualBlackoutOn || isManualPrimaryDimOn || isAutoPrimaryDimmed) {
        mons[MonitorGetPrimary()] := true
    }
    for m, _ in extraMonDimmedSet {
        mons[m] := true
    }
    for m, _ in manualExtraMonSet {
        mons[m] := true
    }
    if (isManualExtraDimOn || (isAutoExtraDimmed && extraMonDimmedSet.Count = 0)) {
        priIdx := MonitorGetPrimary()
        Loop GetDetectedMonitorCount() {
            if (A_Index != priIdx) {
                mons[A_Index] := true
            }
        }
    }
    list := ""
    Loop GetDetectedMonitorCount() {
        if mons.Has(A_Index) {
            list .= (list = "" ? "" : ", ") A_Index
        }
    }
    return list = "" ? "screen" : "Monitor " list
}

BuildTrayTip(st, dimState, withCountdown := false) {
    global pauseResumeAtTick
    if (dimState = 1) {
        line := "Gentle"
    } else if (dimState = 2) {
        line := "Dimmed: " TrayDimmedMonitorsText()
    } else if (dimState = 3) {
        line := "Dimming paused"
        if (withCountdown && pauseResumeAtTick > 0) {
            line .= " · Resumes in " Max(1, Ceil((pauseResumeAtTick - A_TickCount) / 60000)) " min"
        }
    } else if (dimState = 4) {
        line := "Never dim"
        why := PresetNeverDimActive() ? "Preset active" : LiveWhy(NeverDim.Why)
        if (why != "") {
            line .= ": " why
        }
    } else {
        line := "Active"
    }
    if (withCountdown && (dimState = 0 || dimState = 1)) {
        sec := TrayNextDimSeconds()
        if (sec >= 0) {
            line .= " · dims in " (sec >= 60 ? Format("{}:{:02d}", sec // 60, Mod(sec, 60)) : sec " s")
        }
    }
    tip := "OLED Engine — " line
    if (st.state = 2) {
        tip .= "`nPixel refresh DUE (overdue by " FormatDuration(st.overdueMs, false) ")"
    } else if (st.state = 1) {
        tip .= "`nPixel refresh due soon (" FormatDuration(st.remainingMs, false) " left)"
    }
    return SubStr(tip, 1, 127)    ; the tray tooltip holds 127 characters
}

; [perf-1] only touch the tray icon when the text really changed
SetTrayTip(tip) {
    global trayHoverActive, trayTipStale
    static lastTip := ""
    if trayHoverActive {    ; [tray-state] tooltip is on screen: change only its text, in place
        if TrayPushTip(tip) {
            return
        }
    }
    if (tip != lastTip || trayTipStale) {
        lastTip := tip
        trayTipStale := false
        A_IconTip := tip
    }
}

; [tray-state] Changes ONLY the tooltip text of the tray icon (NIM_MODIFY with NIF_TIP). A_IconTip also re-sends the icon and
; callback, which makes a tooltip that is on screen blink. Returns false when Windows refuses, then A_IconTip is used instead.
TrayPushTip(tip) {
    static nid := Buffer(A_PtrSize = 8 ? 976 : 956, 0), lastPushed := ""
    if (tip = lastPushed) {
        return true
    }
    NumPut("UInt", nid.Size, nid, 0)
    NumPut("Ptr", A_ScriptHwnd, nid, A_PtrSize)
    NumPut("UInt", 0x404, nid, A_PtrSize * 2)       ; the tray icon's id (AHK uses its notify message number)
    NumPut("UInt", 0x4, nid, A_PtrSize * 2 + 4)     ; NIF_TIP
    StrPut(tip, nid.Ptr + (A_PtrSize = 8 ? 40 : 24), 127, "UTF-16")
    if DllCall("shell32\Shell_NotifyIconW", "UInt", 1, "Ptr", nid.Ptr, "Int") {
        lastPushed := tip
        return true
    }
    return false
}

; [tray-state] Is the pointer on the tray icon right now? Falls back to "moved over it within the last 4 s" if Windows can't say.
TrayPointerOnIcon() {
    global trayHoverTick
    static nii := Buffer(A_PtrSize = 8 ? 40 : 28, 0), rc := Buffer(16, 0), pt := Buffer(8, 0)
    NumPut("UInt", nii.Size, nii, 0)
    NumPut("Ptr", A_ScriptHwnd, nii, A_PtrSize)
    NumPut("UInt", 0x404, nii, A_PtrSize * 2)
    if (DllCall("shell32\Shell_NotifyIconGetRect", "Ptr", nii.Ptr, "Ptr", rc.Ptr, "Int") != 0
        || !DllCall("GetCursorPos", "Ptr", pt.Ptr)) {
        return (A_TickCount - trayHoverTick) < 4000
    }
    x := NumGet(pt, 0, "Int")
    y := NumGet(pt, 4, "Int")
    return (x >= NumGet(rc, 0, "Int") - 2 && x < NumGet(rc, 8, "Int") + 2 && y >= NumGet(rc, 4, "Int") - 2 && y < NumGet(rc, 12, "Int") + 2)
}

; Pointer over the tray icon (OnTrayIconMsg, fires on every pointer move): start the live tooltip. The text is written before
; Windows shows it, then refreshed once a second by TrayHoverStep, only while the pointer stays on the icon.
TrayHoverTip() {
    global trayHoverActive, trayHoverTick, trayTipStale
    trayHoverTick := A_TickCount
    if trayHoverActive {
        return
    }
    trayHoverActive := true
    trayTipStale := true
    SetTimer(TrayHoverStep, 1000)
    try SetTrayTip(BuildTrayTip(GetOledRefreshStatus(), GetTrayDimState(), true))
}

TrayHoverStep() {
    global trayHoverActive
    if (trayHoverActive && TrayPointerOnIcon()) {
        try SetTrayTip(BuildTrayTip(GetOledRefreshStatus(), GetTrayDimState(), true))
        return
    }
    SetTimer(TrayHoverStep, 0)
    trayHoverActive := false
    UpdateTrayRefreshVisuals()    ; plain tooltip back (the stale flag forces the write)
}

; Once a second: redraw the icon when the dim state really changed (Gentle dim has no other hook)
TrayStateWatch() {
    global currentTrayDimState
    if (GetTrayDimState() != currentTrayDimState) {
        UpdateTrayRefreshVisuals()
    }
}

ApplyWindowMonitorIcon(hwnd) {
    global hMinimalMonitorIcon
    if (hMinimalMonitorIcon && hwnd) {
        DllCall("SendMessage", "Ptr", hwnd, "UInt", 0x0080, "Ptr", 0, "Ptr", hMinimalMonitorIcon)
        DllCall("SendMessage", "Ptr", hwnd, "UInt", 0x0080, "Ptr", 1, "Ptr", hMinimalMonitorIcon)
    }
}
; 0xBBGGRR <-> 0xRRGGBB
BgrSwap(c) => ((c & 0xFF) << 16) | (c & 0xFF00) | ((c >> 16) & 0xFF)

; [refresh-track] monitor numbers counted for the pixel refresh reminder (saved in the care state file; default: main monitor)
RefreshTrackedMonitors(newList := unset) {
    global CareStateIniPath, IniPath
    static list := ""
    if IsSet(newList) {
        list := newList
        text := ""
        for i in list {
            text .= (text = "" ? "" : ",") i
        }
        try IniWrite(text, CareStateIniPath, "Care", "TrackedMonitors")
    } else if !IsObject(list) {
        list := []
        text := ""
        try text := IniRead(CareStateIniPath, "Care", "TrackedMonitors", "")
        for part in StrSplit(text, ",", " ") {
            if IsInteger(part) {
                list.Push(Integer(part))
            }
        }
    }
    count := GetDetectedMonitorCount()
    ; [oled-track] the saved ticks (main monitor when nothing is saved yet) plus every screen marked OLED,
    ; minus the screens the user has unticked
    want := Map()
    for i in list {
        want[i] := true
    }
    if !list.Length {
        want[MonitorGetPrimary()] := true
    }
    out := []
    Loop count {
        id := MonSwHardwareId(A_Index)
        oled := "0", off := "0"
        try oled := IniRead(IniPath, "MonitorOled", id, "0")
        try off := IniRead(CareStateIniPath, "Care", "TrackOff_" id, "0")
        if (off != "1" && (want.Has(A_Index) || oled = "1")) {
            out.Push(A_Index)
        }
    }
    return out.Length ? out : [MonitorGetPrimary()]
}

; The "Tracked monitors" button of the open Settings window (so Apply can refresh its text)
RefreshTrackButton(btn := unset) {
    static ref := 0
    if IsSet(btn) {
        ref := btn
    }
    return ref
}

; [oled-track] ticks changed in the open Settings window that Apply has not saved yet (monitor number -> ticked)
RefreshTrackPending() {
    static m := Map()
    return m
}

; What the button and its menu show: the saved ticks with the unsaved changes on top
TrackedShown() {
    saved := Map()
    for i in RefreshTrackedMonitors() {
        saved[i] := true
    }
    pend := RefreshTrackPending()
    out := []
    Loop GetDetectedMonitorCount() {
        if (pend.Has(A_Index) ? pend[A_Index] : saved.Has(A_Index)) {
            out.Push(A_Index)
        }
    }
    return out
}

RefreshTrackedLabel() {
    text := ""
    for i in TrackedShown() {
        text .= (text = "" ? "" : ", ") i
    }
    return "Tracked monitors: " text "  ▾"
}

ShowRefreshTrackMenu(btn) {
    m := Menu()
    Loop GetDetectedMonitorCount() {
        mon := A_Index    ; the inner for-loop below has its own A_Index
        label := "Monitor " mon " (" GetFriendlyMonitorName(mon) ")"
        m.Add(label, ToggleRefreshTrack.Bind(mon, btn))
        for i in TrackedShown() {
            if (i = mon) {
                m.Check(label)
            }
        }
    }
    m.Show()
}

ToggleRefreshTrack(idx, btn, *) {
    shown := TrackedShown()
    had := false
    for i in shown {
        if (i = idx) {
            had := true
        }
    }
    if (had && shown.Length = 1) {    ; at least one monitor stays tracked
        return
    }
    RefreshTrackPending()[idx] := !had
    btn.Text := RefreshTrackedLabel()
    MarkSettingsDirty()
}

; Apply / Save: writes the unsaved ticks. Only screens the user ticked go into the saved list, so a screen that was
; ticked just because it is marked OLED drops off again when the mark is removed.
RefreshTrackCommit() {
    global CareStateIniPath
    pend := RefreshTrackPending()
    if !pend.Count {
        return
    }
    text := ""
    try text := IniRead(CareStateIniPath, "Care", "TrackedMonitors", "")
    want := Map()
    for part in StrSplit(text, ",", " ") {
        if IsInteger(part) {
            want[Integer(part)] := true
        }
    }
    if !want.Count {
        want[MonitorGetPrimary()] := true
    }
    for idx, on in pend {
        try IniWrite(on ? "0" : "1", CareStateIniPath, "Care", "TrackOff_" MonSwHardwareId(idx))
        if on {
            want[idx] := true
        } else if want.Has(idx) {
            want.Delete(idx)
        }
    }
    list := []
    for idx, _ in want {
        list.Push(idx)
    }
    pend.Clear()
    RefreshTrackedMonitors(list)
}

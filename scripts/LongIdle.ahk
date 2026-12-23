; ==============================================================================
; LongIdle.ahk  -  Long-idle display off: picks monitors, DDC power off, wake watch
;
; Part of OLED Engine. Included by OLED_Engine.ahk (see its "FEATURE MODULES" block);
; do not run this file on its own. The code below was moved out of OLED_Engine.ahk unchanged.
;
; Functions (7):
;   CheckLongIdle, LongIdleSelectedMonitors, LongIdleSpecFromList, LongIdleDdcPower, LongIdleTurnOff,
;   LongIdleWakeWatch, LongIdleWakeAll
; Settings-window UI moved here from OLED_Engine.ahk (unchanged): BuildLongIdleCareRows
; ==============================================================================

CheckLongIdle() {
    if IsScriptWindowDrag() {    ; [smooth-2]
        return
    }
    global LongIdle_Off_Enabled, LongIdle_Off_Min, isSessionLocked, isAutomationPaused, lastCursorInputTick
    static sent := false
    if (!LongIdle_Off_Enabled || isSessionLocked || isAutomationPaused) {
        sent := false
        return
    }
    idleMs := Min(A_TimeIdle, A_TickCount - lastCursorInputTick)
    if (idleMs < Max(1, LongIdle_Off_Min) * 60000) {
        sent := false
        return
    }
    if sent {
        return
    }
   if (PresetNeverDimActive() || IsExcludedProcessRunning() || IsCompGameRunning() || GetMoviePlayingMonitorsCached().Count > 0 || GetLiveStreamMonitors().Count > 0) {
        return
    }
    sent := true
    LongIdleTurnOff()
}

; ------------------------------------------------------------------------------
; LONG-IDLE DISPLAY OFF - which monitors, and how they are switched off
;   All monitors    -> Windows' own display-off signal (Windows wakes them on the first key or mouse move)
;   Some monitors   -> a DDC/CI "power off" sent to just those monitors; they are switched back on as soon as input arrives
; Nothing here runs while the feature is off, and the wake watcher only exists while a monitor is switched off.
; ------------------------------------------------------------------------------
LongIdleSelectedMonitors() {
    global LongIdle_Off_Monitors
    count := GetDetectedMonitorCount()
    out := []
    spec := StrLower(Trim(LongIdle_Off_Monitors))
    if (spec = "" || spec = "all") {
        Loop count {
            out.Push(A_Index)
        }
        return out
    }
    seen := Map()
    for part in StrSplit(spec, [",", ";", " "], " `t") {
        if (IsInteger(part) && part >= 1 && part <= count && !seen.Has(Integer(part))) {
            seen[Integer(part)] := true
            out.Push(Integer(part))
        }
    }
    return out
}

LongIdleSpecFromList(list, count) {
    if (list.Length >= count) {
        return "all"
    }
    spec := ""
    for m in list {
        spec .= (spec = "" ? "" : ",") m
    }
    return (spec = "") ? "all" : spec
}

; Sends the DDC/CI power command (VCP code 0xD6: 1 = on, 4 = off) to one monitor. True if the monitor accepted it.
LongIdleDdcPower(monIdx, turnOn) {
    ok := false
    try {
        MonitorGet(monIdx, &l, &t, &r, &b)
        cx := (l + r) // 2
        cy := (t + b) // 2
        hMon := DllCall("user32\MonitorFromPoint", "Int64", (cx & 0xFFFFFFFF) | (cy << 32), "UInt", 2, "Ptr")
        if !hMon {
            return false
        }
        cnt := 0
        if (!DllCall("dxva2\GetNumberOfPhysicalMonitorsFromHMONITOR", "Ptr", hMon, "UInt*", &cnt, "Int") || cnt < 1) {
            return false
        }
        stride := A_PtrSize + 256            ; PHYSICAL_MONITOR is packed: handle + 128 wide chars
        pm := Buffer(cnt * stride, 0)
        if !DllCall("dxva2\GetPhysicalMonitorsFromHMONITOR", "Ptr", hMon, "UInt", cnt, "Ptr", pm, "Int") {
            return false
        }
        try {
            Loop cnt {
                hPhys := NumGet(pm, (A_Index - 1) * stride, "Ptr")
                if (DllCall("dxva2\SetVCPFeature", "Ptr", hPhys, "UChar", 0xD6, "UInt", turnOn ? 1 : 4, "Int")) {
                    ok := true
                }
            }
        } finally {
            DllCall("dxva2\DestroyPhysicalMonitors", "UInt", cnt, "Ptr", pm)    ; [fix] always release the handles, even if a call above throws
        }
    }
    return ok
}

LongIdleTurnOff(list := "") {
    global longIdleDdcOff, longIdleOffTick
    static warned := false
    if !IsObject(list) {
        list := LongIdleSelectedMonitors()
    }
    if (list.Length = 0) {
        return
    }
    if (list.Length >= GetDetectedMonitorCount()) {
        DebugLogEvent("Long idle - sending the display-off signal (all monitors)")
        try PostMessage(0x0112, 0xF170, 2, , "Program Manager")    ; WM_SYSCOMMAND, SC_MONITORPOWER, off
        return
    }
    longIdleOffTick := A_TickCount
    done := ""
    failed := ""
    for m in list {
        if LongIdleDdcPower(m, false) {
            longIdleDdcOff[m] := 0
            done .= (done = "" ? "" : ", ") m
        } else {
            failed .= (failed = "" ? "" : ", ") m
        }
    }
    if (done != "") {
        DebugLogEvent("Long idle - switched off monitor(s) " done " through DDC/CI")
    }
    if (failed != "") {
        DebugLogEvent("Long idle - monitor(s) " failed " did not accept the DDC/CI power command")
        if !warned {
            warned := true
            try TrayTip("Monitor " failed " did not accept the power-off command. Turn DDC/CI on in the monitor's own menu, or choose All monitors under OLED Care.", "OLED Engine", 2)
        }
    }
    if (longIdleDdcOff.Count > 0) {
        SetTimer(LongIdleWakeWatch, 250)
    }
}

; Runs only while a monitor is switched off: the first input after that moment switches everything back on
LongIdleWakeWatch() {
    if IsScriptWindowDrag() {    ; [smooth-2]
        return
    }
    global longIdleDdcOff, longIdleOffTick, lastCursorInputTick
    if (longIdleDdcOff.Count = 0) {
        SetTimer(LongIdleWakeWatch, 0)
        return
    }
    retry := false
    for m, fails in longIdleDdcOff {
        if (fails > 0) {
            retry := true
            break
        }
    }
    elapsedSinceOff := A_TickCount - longIdleOffTick
    if (!retry && elapsedSinceOff < 1500) {
        return
    }
    ; Wait for DDC to settle, but count physical input since the command.
    ; Ignore timer resets from a display change during that interval.
    if (retry || A_TimeIdlePhysical < elapsedSinceOff || lastCursorInputTick > longIdleOffTick + 1500) {
        LongIdleWakeAll()
    }
}
LongIdleWakeAll() {
    global longIdleDdcOff
    if (longIdleDdcOff.Count = 0) {
        return
    }
    keys := []
    for m in longIdleDdcOff {
        keys.Push(m)
    }
    for m in keys {
        if LongIdleDdcPower(m, true) {
            longIdleDdcOff.Delete(m)
        } else {
            fails := longIdleDdcOff[m] + 1
            if (fails >= 8) {
                DebugLogEvent("Long idle - monitor " m " did not answer the wake command; giving up (use its power button if it stays dark)")
                longIdleDdcOff.Delete(m)
            } else {
                longIdleDdcOff[m] := fails
            }
        }
    }
    if (longIdleDdcOff.Count = 0) {
        SetTimer(LongIdleWakeWatch, 0)
    }
}

; ------------------------------------------------------------------------------
; Moved out of OLED_Engine.ahk unchanged: settings-window code for this module
; ------------------------------------------------------------------------------
; ==============================================================================
; 10. MONITOR 1 DIM / BLACKOUT OVERLAY
; ==============================================================================
;   -> this section now lives in: scripts\MonitorOverlays.ahk
; ==============================================================================
; 11. DESKTOP ICONS SMOOTH FADE (SYS-LISTVIEW32 LAYERED ALPHA)
; ==============================================================================
;   -> this section now lives in: scripts\DesktopIcons.ahk
; ==============================================================================
; 12. MONITORS 2 TO 5 SMOOTH DIM / BLACKOUT OVERLAYS (PER-MONITOR ALPHA SUPPORT)
; ==============================================================================
;   -> this section now lives in: scripts\MonitorOverlays.ahk
; ==============================================================================
; 13. SYSTEM CURSOR & DISPLAY / GAMEPAD / CLEANUP HELPERS
; ==============================================================================
;   -> this section now lives in: scripts\AppLifecycle.ahk, scripts\Monitors.ahk, scripts\Wake.ahk, scripts\Cursor.ahk
; ==============================================================================
; 14. TASKBAR AUTO-HIDE, LONG-IDLE DISPLAY OFF, PRESETS
; ==============================================================================
; GUI -> logic: long-idle display-off rows on the OLED Care tab. Logic: LongIdle.ahk (presets ini via Presets.ahk)
; Builds the two "turn displays off after long idle" rows on the OLED Care tab (checkbox + number with a min / hr unit, then the monitor picker).
; The setting is still stored in MINUTES (LongIdle_Off_Min), so LongIdle.ahk and the presets file are unchanged; hr is only a display unit.
; Changes are saved at once to the presets file, exactly like the Presets tab's old Extras box did.
BuildLongIdleCareRows(g, dark, y1, y2) {
    global LongIdle_Off_Enabled, LongIdle_Off_Min, SettingsLayout
    lay := SettingsLayout
    monCount := GetDetectedMonitorCount()
    ui := Map("busy", false)
    pickedSet := Map()
    for m in LongIdleSelectedMonitors() {
        pickedSet[m] := true
    }

    ; Show whole hours when the stored minutes divide evenly by 60 (60, 120, ...), otherwise show minutes
    useHours := (LongIdle_Off_Min >= 60 && Mod(LongIdle_Off_Min, 60) = 0)
    chkLong := g.AddCheckbox("x42 y" (y1 + 3) " w262 Checked" LongIdle_Off_Enabled, "Turn displays off after long idle")
    lblLong := g.AddText("x" lay.c2x " y" (y1 + 3) " w36 +0x100", "after")
    edtLong := g.AddEdit("x" (lay.c2x + 76) " y" y1 " w56 Number Limit4", useHours ? (LongIdle_Off_Min // 60) : LongIdle_Off_Min)
    ddlUnit := g.AddDropDownList("x" (lay.c2x + 136) " y" y1 " w64 Choose" (useHours ? 2 : 1), ["min", "hr"])

    lblMons := g.AddText("x42 y" y2 " w66 +0x100", "Monitors")
    cellW := Max(40, Min(64, Floor((lay.ir - 136 - 84 - 8) / (monCount + 1))))
    chkAll := g.AddCheckbox("x136 y" y2 " w" cellW, "All")
    monChks := []
    priIdx := MonitorGetPrimary()
    Loop monCount {
        mi := A_Index
        c := g.AddCheckbox("x" (136 + mi * cellW) " y" y2 " w" cellW, mi)
        c.Value := pickedSet.Has(mi) ? 1 : 0
        monChks.Push(c)
        RegisterTip(c, "Monitor " mi (mi = priIdx ? " [Main]" : "") " (" GetFriendlyMonitorName(mi) ").`nTick it to include this screen when the displays turn off after a long idle.")
    }
    chkAll.Value := (pickedSet.Count >= monCount) ? 1 : 0
    btnTest := g.AddButton("x" (lay.ir - 76) " y" (y2 - 2) " w76 h26", "Test")

    for c in [chkLong, lblLong, edtLong, ddlUnit, lblMons, chkAll, btnTest] {
        StyleControlTheme(c, dark, (c.Type = "Text"))
    }
    for c in monChks {
        StyleControlTheme(c, dark)
    }

    RegisterTip(chkLong, "Turns your screens completely off when you have not touched the mouse or keyboard for the time set here, so an OLED panel can rest and run its own care cycle.`nAny key press or mouse move wakes them again.`nIt is skipped while a video plays, a competitive game runs, or a never-dim app is open.")
    RegisterTip(lblLong, "How long without mouse or keyboard input before the screens turn off. Choose min or hr on the right.")
    RegisterTip(edtLong, "How long without mouse or keyboard input before the screens turn off (1 or more, whole numbers). Choose min or hr on the right.`nFor something like 90 minutes, pick min and type 90.")
    RegisterTip(ddlUnit, "Unit for the number on the left: min = minutes, hr = hours.")
    RegisterTip(lblMons, "Choose which screens turn off. Tick All for every screen, one number for a single screen, or several numbers for just those screens.")
    RegisterTip(chkAll, "Every screen turns off, using Windows' own display-off. Untick screens below to keep some of them on.")
    RegisterTip(btnTest, "Turns the chosen screens off right now so you can check it works. Press a key or move the mouse to wake them.`nScreens picked one by one need DDC/CI switched on in the monitor's own menu.")

    ReadPicks() {
        local out := []
        local i
        local c2
        for i, c2 in monChks {
            if c2.Value {
                out.Push(i)
            }
        }
        return out
    }

    SetStates() {
        local on := !!chkLong.Value
        SetControlsEnabled([lblLong, edtLong, ddlUnit, lblMons, chkAll], on)
        SetControlsEnabled(monChks, on)
    }

    Save(forceAll := false) {
        global LongIdle_Off_Enabled, LongIdle_Off_Min, LongIdle_Off_Monitors
        local v := PresetInt(edtLong.Value, 1440), missing, part, kept, m
        LongIdle_Off_Enabled := !!chkLong.Value
        ; A blank or 0 box (mid-typing) keeps the previous value, so it can never turn the screens off after 1 minute by accident
        ; The box holds minutes or hours (see the unit list); the stored value is always minutes
        if (v >= 1) {
            LongIdle_Off_Min := Min(1440, v * (ddlUnit.Value = 2 ? 60 : 1))    ; never more than 24 hours
        }
        if forceAll {
            LongIdle_Off_Monitors := "all"
        } else {
            missing := ""
            for part in StrSplit(LongIdle_Off_Monitors, [",", ";", " "], " `t") {
                if (IsInteger(part) && part > monCount) {
                    missing .= "," part
                }
            }
            if (missing = "") {
                LongIdle_Off_Monitors := LongIdleSpecFromList(ReadPicks(), monCount)
            } else {
                kept := ""
                for m in ReadPicks() {
                    kept .= "," m
                }
                LongIdle_Off_Monitors := LTrim(kept missing, ",")
            }
        }
        SetStates()
        MarkSettingsDirty()
        QueuePresetSave()
    }

    ; Put the stored value back into the box, in the unit that is currently selected
    ShowStoredIdle(*) {
        edtLong.Value := (ddlUnit.Value = 2) ? Max(1, LongIdle_Off_Min // 60) : LongIdle_Off_Min
    }

    OnPick(*) {
        local c3
        if ui["busy"] {
            return
        }
        ; At least one screen must stay ticked: if the last one was unticked, tick them all again
        if (ReadPicks().Length = 0) {
            ui["busy"] := true
            for c3 in monChks {
                c3.Value := 1
            }
            ui["busy"] := false
        }
        chkAll.Value := (ReadPicks().Length >= monCount) ? 1 : 0
        Save()
    }

    OnAll(*) {
        local c4
        if ui["busy"] {
            return
        }
        ui["busy"] := true
        for c4 in monChks {
            c4.Value := 1
        }
        chkAll.Value := 1
        ui["busy"] := false
        Save(true)
    }

    OnTest(*) {
        local picked := ReadPicks()
        if (picked.Length > 0) {
            LongIdleTurnOff(picked)
        }
    }

    chkLong.OnEvent("Click", (*) => Save())
    edtLong.OnEvent("Change", (*) => Save())
    ddlUnit.OnEvent("Change", (*) => Save())
    edtLong.OnEvent("LoseFocus", ShowStoredIdle)
    chkAll.OnEvent("Click", OnAll)
    for c in monChks {
        c.OnEvent("Click", OnPick)
    }
    btnTest.OnEvent("Click", OnTest)
    SetStates()
}
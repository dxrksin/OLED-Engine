; ==============================================================================
; HdrControl.ahk  -  Reading and switching the Windows HDR state of each monitor
;
; Part of OLED Engine. Included by OLED_Engine.ahk (see its "FEATURE MODULES" block);
; do not run this file on its own. The code below was moved out of OLED_Engine.ahk unchanged.
;
; Functions (15):
;   IsAnyExtraDisplayHdrEnabled, GetMonitorHdrInfo, QueryWindowsPrimaryHdrState, SetMonitorHdrState,
;   SetWindowsPrimaryHdrState, IsPrimaryDisplayHdrEnabled,
;   (settings-window SDR | HDR switch) EnsureHdrSwitchEntry, CreateSdrHdrSwitch, 
;   SyncHdrSwitchMaster, UpdateSdrHdrSwitchVisual, SyncLiveHdrIndicators, ToggleMonitorHdrFromSwitch,
;   ToggleActiveHdrSdrSwitch, ToggleHdrSdrMode
; ==============================================================================

IsAnyExtraDisplayHdrEnabled() {
    priIdx := MonitorGetPrimary()
    Loop GetDetectedMonitorCount() {
        if (A_Index != priIdx && GetMonitorHdrInfo(A_Index).enabled) {
            return true
        }
    }
    return false
}

IsWin11_24H2OrNewer() {
    static isNew := ""
    if (isNew = "") {
        parts := StrSplit(A_OSVersion, ".")
        isNew := (parts.Length >= 3 && IsInteger(parts[3]) && Integer(parts[3]) >= 26100) ? 1 : 0
    }
    return !!isNew
}

GetMonitorHdrInfo(monIdx) {
    monName := ""
    try monName := MonitorGetName(monIdx)
    if (monName = "") {
        return { supported: false, enabled: false }
    }

    topo := GetDisplayTopoSnapshot()
    if !topo.paths.Has(monName) {
        return { supported: false, enabled: false }
    }
    tgt := topo.paths[monName]

    ; Windows 11 24H2+ (build 26100+): GET_ADVANCED_COLOR_INFO_2 (type 15) distinguishes HDR from WCG/ACM
    if IsWin11_24H2OrNewer() {
        colorBuf2 := Buffer(36, 0)
        NumPut("UInt", 15, colorBuf2, 0)
        NumPut("UInt", 36, colorBuf2, 4)
        NumPut("UInt", tgt.tgtLow, colorBuf2, 8)
        NumPut("Int", tgt.tgtHigh, colorBuf2, 12)
        NumPut("UInt", tgt.tgtId, colorBuf2, 16)

        if (DllCall("user32\DisplayConfigGetDeviceInfo", "Ptr", colorBuf2.Ptr, "Int") = 0) {
            flags2       := NumGet(colorBuf2, 20, "UInt")
            activeMode   := NumGet(colorBuf2, 32, "UInt") ; 0=SDR, 1=WCG, 2=HDR
            hdrSupported := (flags2 & 0x10) != 0
            hdrEnabled   := hdrSupported && (activeMode = 2)    ; [fix] 0x20 is only a policy-capability bit (true on WCG / ACM too), so it is no longer used
            return { supported: hdrSupported, enabled: hdrEnabled }
        }
    }

    colorBuf    := Buffer(32, 0)
    sdrWhiteBuf := Buffer(24, 0)

    DllCall("RtlZeroMemory", "Ptr", colorBuf.Ptr, "UPtr", 32)
    NumPut("UInt", 9, colorBuf, 0)
    NumPut("UInt", 32, colorBuf, 4)
    NumPut("UInt", tgt.tgtLow, colorBuf, 8)
    NumPut("Int", tgt.tgtHigh, colorBuf, 12)
    NumPut("UInt", tgt.tgtId, colorBuf, 16)

    if (DllCall("user32\DisplayConfigGetDeviceInfo", "Ptr", colorBuf.Ptr, "Int") = 0) {
        flags         := NumGet(colorBuf, 20, "UInt")
        encoding      := NumGet(colorBuf, 24, "UInt")
        bpc           := NumGet(colorBuf, 28, "UInt")
        advSupported  := (flags & 0x1) != 0
        advEnabled    := (flags & 0x2) != 0
        forceDisabled := (flags & 0x8) != 0

        DllCall("RtlZeroMemory", "Ptr", sdrWhiteBuf.Ptr, "UPtr", 24)
        NumPut("UInt", 11, sdrWhiteBuf, 0)
        NumPut("UInt", 24, sdrWhiteBuf, 4)
        NumPut("UInt", tgt.tgtLow, sdrWhiteBuf, 8)
        NumPut("Int", tgt.tgtHigh, sdrWhiteBuf, 12)
        NumPut("UInt", tgt.tgtId, sdrWhiteBuf, 16)
        hasSdrWhiteLevel := (DllCall("user32\DisplayConfigGetDeviceInfo", "Ptr", sdrWhiteBuf.Ptr, "Int") = 0)
            && (NumGet(sdrWhiteBuf, 20, "UInt") >= 1000)

        supported := advSupported && !forceDisabled && hasSdrWhiteLevel && (bpc >= 10 || !advEnabled || (flags & 0x4) = 0)    ; [fix] encoding = 3 (YCbCr 4:2:0) is not a sign of HDR; pre-24H2 SDR can report 8 bpc while HDR-capable
        enabled   := supported && advEnabled
        return { supported: supported, enabled: enabled }
    }
    return { supported: false, enabled: false }
}

QueryWindowsPrimaryHdrState() {
    return GetMonitorHdrInfo(MonitorGetPrimary()).enabled
}

SetMonitorHdrState(monIdx, enableHdr) {
    global cachedHdrState, Active_HDR_Mode, lastHdrCheckTick, lastDisplayChangeTick
    priIdx := MonitorGetPrimary()
    curInfo := GetMonitorHdrInfo(monIdx)
    if !curInfo.supported {
        return false
    }
    lastDisplayChangeTick := A_TickCount

    targetHdr := !!enableHdr
    applied := false

    monName := ""
    try monName := MonitorGetName(monIdx)
    topo := GetDisplayTopoSnapshot()

    if (monName != "" && topo.paths.Has(monName)) {
        tgt := topo.paths[monName]
        setColorBuf := Buffer(24, 0)
        NumPut("UInt", IsWin11_24H2OrNewer() ? 16 : 10, setColorBuf, 0)
        NumPut("UInt", 24, setColorBuf, 4)
        NumPut("UInt", tgt.tgtLow, setColorBuf, 8)
        NumPut("Int", tgt.tgtHigh, setColorBuf, 12)
        NumPut("UInt", tgt.tgtId, setColorBuf, 16)
        NumPut("UInt", targetHdr ? 0x1 : 0x0, setColorBuf, 20)

        if (DllCall("user32\DisplayConfigSetDeviceInfo", "Ptr", setColorBuf.Ptr, "Int") = 0) {
            applied := true
        } else if IsWin11_24H2OrNewer() {
            NumPut("UInt", 10, setColorBuf, 0)
            if (DllCall("user32\DisplayConfigSetDeviceInfo", "Ptr", setColorBuf.Ptr, "Int") = 0) {
                applied := true
            }
        }
    }

    if (!applied && monIdx = priIdx && curInfo.enabled != targetHdr) {
        Send("{LWin down}{LAlt down}b{LAlt up}{LWin up}")
        Sleep(450)
    } else if applied {
        Sleep(300)    ; give the driver time before reading the state back
    }

    InvalidateDisplayTopoCache()
    lastDisplayChangeTick := A_TickCount
    actualHdr := GetMonitorHdrInfo(monIdx).enabled
    if (monIdx = priIdx) {
        cachedHdrState := actualHdr
        Active_HDR_Mode := actualHdr
        lastHdrCheckTick := A_TickCount
    }
    DebugLogEvent("HDR on Monitor " monIdx ": asked for " (targetHdr ? "ON" : "OFF") ", result is " (actualHdr ? "ON" : "OFF") ((actualHdr = targetHdr) ? "" : " - Windows did not apply the change"), (actualHdr = targetHdr) ? "INFO" : "WARN")
    return actualHdr
}

SetWindowsPrimaryHdrState(enableHdr) {
    return SetMonitorHdrState(MonitorGetPrimary(), enableHdr)
}

IsPrimaryDisplayHdrEnabled() {
    global cachedHdrState, lastHdrCheckTick
    if (A_TickCount - lastHdrCheckTick < 30000) {    ; [perf-1] was 5000; display changes refresh it sooner (HandleDisplayOrPowerChange)
        return cachedHdrState
    }
    lastHdrCheckTick := A_TickCount
    cachedHdrState := QueryWindowsPrimaryHdrState()
    return cachedHdrState
}

; ------------------------------------------------------------------------------
; Settings-window SDR | HDR switch and its live indicators. Moved out of OLED_Engine.ahk unchanged.
; (The switch is painted by OnSdrHdrSwitchDraw.)
; ------------------------------------------------------------------------------
EnsureHdrSwitchEntry(swCtrl, monIdx := 1, isSupported := false, isHdrOn := false, isMasterEnabled := true) {
    global HdrSwitchMap
    if !IsObject(swCtrl) {
        return ""
    }
    if !HdrSwitchMap.Has(swCtrl.Hwnd) {
        HdrSwitchMap[swCtrl.Hwnd] := {
            ctrl: swCtrl,
            monIdx: monIdx,
            supported: !!isSupported,
            enabled: !!isHdrOn,
            masterEnabled: !!isMasterEnabled,
            hot: 0,
            masterChk: ""
        }
    }
    return HdrSwitchMap[swCtrl.Hwnd]
}

; Clean segmented SDR | HDR toggle. It is a normal button that we paint ourselves (see OnSdrHdrSwitchDraw),
; so every existing Click handler keeps working.
CreateSdrHdrSwitch(guiObj, x, y, w, h, monIdx, isSupported, isHdrOn, isMasterEnabled) {
    ctrl := guiObj.AddButton("x" x " y" y " w" w " h" h, "")
    EnsureHdrSwitchEntry(ctrl, monIdx, isSupported, isHdrOn, isMasterEnabled)
    ctrl.SetFont("s8.5", "Segoe UI")
    ctrl.OnNotify(-12, OnSdrHdrSwitchDraw)
    return ctrl
}

; Greys the SDR | HDR switch out (and makes it unclickable) while that monitor's "Auto dim when idle" is off
SyncHdrSwitchMaster(swCtrl) {
    entry := EnsureHdrSwitchEntry(swCtrl)
    if !IsObject(entry) {
        return
    }
    masterOn := true
    if IsObject(entry.masterChk) {
        masterOn := !!entry.masterChk.Value
    }
    ; [no-flicker] the button is never enabled / disabled for the main toggle: it is only repainted grey, and clicks are ignored
    UpdateSdrHdrSwitchVisual(swCtrl, entry.supported, entry.enabled, masterOn)
}

UpdateSdrHdrSwitchVisual(swCtrl, isSupported, isHdrOn, isMasterEnabled) {
    entry := EnsureHdrSwitchEntry(swCtrl)
    if !IsObject(entry) {
        return
    }
    changed := (entry.supported != !!isSupported || entry.enabled != !!isHdrOn || entry.masterEnabled != !!isMasterEnabled)
    entry.supported := !!isSupported
    entry.enabled := !!isHdrOn
    entry.masterEnabled := !!isMasterEnabled
    if changed {
        RedrawNoErase(swCtrl)
    }
}

SyncLiveHdrIndicators(*) {
    if IsWindowDragActive() {    ; [smooth-1]
        return
    }
    if TabGlideActive() {    ; [glide-smooth] display-driver queries can take 100+ ms: never during a tab glide
        return
    }
    global HdrSwitchMap, SettingsGui, Active_HDR_Mode, cachedHdrState, lastHdrCheckTick
    if !IsObject(SettingsGui) || HdrSwitchMap.Count = 0 {
        return
    }
    ; [perf-1] Minimized or hidden Settings: nothing is visible, so do not query the display driver
    try {
        if (WinGetMinMax("ahk_id " SettingsGui.Hwnd) = -1 || !DllCall("IsWindowVisible", "Ptr", SettingsGui.Hwnd, "Int")) {
            return
        }
    }
    visibleSw := []
    for hwnd, info in HdrSwitchMap {
        try {
            if DllCall("IsWindowVisible", "Ptr", info.ctrl.Hwnd, "Int") {
                visibleSw.Push(info)
            }
        }
    }
    if (visibleSw.Length = 0) {
        return    ; switches on other tabs are not visible: skip the display-driver query entirely
    }
    InvalidateDisplayTopoCache()
    priIdx := MonitorGetPrimary()
    for info in visibleSw {
        mInfo := GetMonitorHdrInfo(info.monIdx)
        masterEn := true
        if IsObject(info.masterChk) {
            masterEn := !!info.masterChk.Value
        }
        UpdateSdrHdrSwitchVisual(info.ctrl, mInfo.supported, mInfo.enabled, masterEn)
        if (info.monIdx = priIdx) {
            cachedHdrState := mInfo.enabled
            Active_HDR_Mode := mInfo.enabled
            lastHdrCheckTick := A_TickCount
BackdropCheckMonitorNow(SettingsGui.Hwnd, false)
        }
    }
}

ToggleMonitorHdrFromSwitch(monIdx, swCtrl) {
    global isTogglingHdr, SettingsGui
    if isTogglingHdr {
        return
    }
    entry := EnsureHdrSwitchEntry(swCtrl)
    if (!IsObject(entry) || !entry.supported || !entry.masterEnabled) {
        return
    }
    isTogglingHdr := true
    try {
        priIdx := MonitorGetPrimary()
        curInfo := GetMonitorHdrInfo(monIdx)
        ; [anim] slide the thumb to the new side BEFORE Windows switches: the screen blanks while it changes mode,
        ; which used to hide the whole animation. DllCall Sleep keeps timers from snapping the thumb back mid-slide.
        entry.enabled := !curInfo.enabled
        started := A_TickCount
        while (A_TickCount - started < 340) {
            DllCall("RedrawWindow", "Ptr", swCtrl.Hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x0101)
            DllCall("Sleep", "UInt", 15)
        }
        SetMonitorHdrState(monIdx, !curInfo.enabled)
        entry.enabled := GetMonitorHdrInfo(monIdx).enabled    ; if Windows refused, the thumb slides back
        if (monIdx = priIdx) {
            SetupTrayMenu()
        }
        SyncLiveHdrIndicators()
        if IsObject(SettingsGui) {
            BackdropCheckMonitorNow(SettingsGui.Hwnd, true)
        }
    } finally {
        isTogglingHdr := false
        try swCtrl.Redraw()
    }
}

ToggleActiveHdrSdrSwitch(*) {
    global SettingsGui, isTogglingHdr
    if isTogglingHdr {
        return QueryWindowsPrimaryHdrState()
    }
    isTogglingHdr := true
    try {
        nowHdr := SetWindowsPrimaryHdrState(!QueryWindowsPrimaryHdrState())
        SaveSettingsToScript()
        SetupTrayMenu()
        SyncLiveHdrIndicators()
        if IsObject(SettingsGui) {
            BackdropCheckMonitorNow(SettingsGui.Hwnd, true)
        }
        RefreshStatsGuiFields()
        return nowHdr
    } finally {
        isTogglingHdr := false
    }
}

ToggleHdrSdrMode(*) {
    global OLED_HDR_SDR_Mode_Enabled, lastHdrCheckTick
    OLED_HDR_SDR_Mode_Enabled := !OLED_HDR_SDR_Mode_Enabled
    lastHdrCheckTick := 0
    SaveSettingsToScript()
    SetupTrayMenu()
    RefreshStatsGuiFields()
}
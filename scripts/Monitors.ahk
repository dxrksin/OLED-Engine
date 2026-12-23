; ==============================================================================
; Monitors.ahk  -  Monitor count / topology cache, friendly names, refresh rate, point-on-monitor tests, display & power change handling
;
; Part of OLED Engine. Included by OLED_Engine.ahk (see its "FEATURE MODULES" block);
; do not run this file on its own. The code below was moved out of OLED_Engine.ahk unchanged.
;
; Functions (30):
;   GetDetectedMonitorCount, InvalidateDisplayTopoCache, GetDisplayTopoSnapshot, GetFriendlyMonitorName,
;   GetMonitorRefreshRate, GetMonitorHoverInfo, GetExtraMonitorAtPoint, IsPointOnPrimaryMonitor,
;   IsPointOnExtraMonitor, OnDisplayOrPowerChange, HandleDisplayOrPowerChange,
;   BuildPrimaryMonitorTab (the Monitor 1 settings tab layout),
;   Live Status box on the Monitor tabs: GetLiveStatusSnapshot, LiveStatusSep, LiveCap, LiveAppName, LiveWhy,
;   GetLiveStatusParts, GetLiveStatusLines, SetLiveText, StepLiveFade, AddLiveStatusBox, ApplyLiveStatusLines, ApplyLiveBar, LiveBarTick,
;   GetSnapExePath, GetExeIconHandle, AnyMonitorAutoEnabled, LiveStatusOffLines, StartLiveStatusTimer,
;   StopLiveStatusTimer, SyncLiveStatusBoxes
; Settings-window UI moved here from OLED_Engine.ahk (unchanged): GentleTip
; ==============================================================================

GetDetectedMonitorCount() {
    global MAX_MONITORS
    return Max(1, Min(MAX_MONITORS, MonitorGetCount()))
}

InvalidateDisplayTopoCache() {
    global cachedDisplayTopo, lastDisplayTopoTick, lastHdrCheckTick
    cachedDisplayTopo := ""
    lastDisplayTopoTick := 0
    lastHdrCheckTick := 0
}

GetDisplayTopoSnapshot() {
    global cachedDisplayTopo, lastDisplayTopoTick
    if (IsObject(cachedDisplayTopo) && (A_TickCount - lastDisplayTopoTick < 1500)) {
        return cachedDisplayTopo
    }

    friendlyByGdi := Map()
    pathByGdi     := Map()

    numPaths := 0
    numModes := 0
    queryOk := false
    pathsBuf := 0
    Loop 3 {
        if (DllCall("user32\GetDisplayConfigBufferSizes", "UInt", 2, "UInt*", &numPaths, "UInt*", &numModes, "Int") != 0 || numPaths <= 0) {
            break
        }
        pathsBuf := Buffer(numPaths * 72, 0)
        modesBuf := Buffer(numModes * 64, 0)
        rc := DllCall("user32\QueryDisplayConfig", "UInt", 2, "UInt*", &numPaths, "Ptr", pathsBuf.Ptr, "UInt*", &numModes, "Ptr", modesBuf.Ptr, "Ptr", 0, "Int")
        if (rc = 0) {
            queryOk := true
            break
        }
        if (rc != 122) {    ; ERROR_INSUFFICIENT_BUFFER: retry if display count grew mid-call
            break
        }
    }
    if queryOk {
            srcNameBuf := Buffer(84, 0)
            tgtNameBuf := Buffer(420, 0)

            Loop numPaths {
                offset := (A_Index - 1) * 72
                pathFlags := NumGet(pathsBuf, offset + 68, "UInt")
                if !(pathFlags & 0x1) {
                    continue
                }
                srcAdapterLow  := NumGet(pathsBuf, offset + 0, "UInt")
                srcAdapterHigh := NumGet(pathsBuf, offset + 4, "Int")
                srcId          := NumGet(pathsBuf, offset + 8, "UInt")

                DllCall("RtlZeroMemory", "Ptr", srcNameBuf.Ptr, "UPtr", 84)
                NumPut("UInt", 1, srcNameBuf, 0)
                NumPut("UInt", 84, srcNameBuf, 4)
                NumPut("UInt", srcAdapterLow, srcNameBuf, 8)
                NumPut("Int", srcAdapterHigh, srcNameBuf, 12)
                NumPut("UInt", srcId, srcNameBuf, 16)

                if (DllCall("user32\DisplayConfigGetDeviceInfo", "Ptr", srcNameBuf.Ptr, "Int") = 0) {
                    gdiName := StrGet(srcNameBuf.Ptr + 20, 32, "UTF-16")
                    if (gdiName != "") {
                        tgtAdapterLow  := NumGet(pathsBuf, offset + 20, "UInt")
                        tgtAdapterHigh := NumGet(pathsBuf, offset + 24, "Int")
                        tgtId          := NumGet(pathsBuf, offset + 28, "UInt")

                        if !pathByGdi.Has(gdiName) {
                            pathByGdi[gdiName] := {
                                tgtLow: tgtAdapterLow,
                                tgtHigh: tgtAdapterHigh,
                                tgtId: tgtId
                            }
                        }

                        if !friendlyByGdi.Has(gdiName) {
                            DllCall("RtlZeroMemory", "Ptr", tgtNameBuf.Ptr, "UPtr", 420)
                            NumPut("UInt", 2, tgtNameBuf, 0)
                            NumPut("UInt", 420, tgtNameBuf, 4)
                            NumPut("UInt", tgtAdapterLow, tgtNameBuf, 8)
                            NumPut("Int", tgtAdapterHigh, tgtNameBuf, 12)
                            NumPut("UInt", tgtId, tgtNameBuf, 16)

                            if (DllCall("user32\DisplayConfigGetDeviceInfo", "Ptr", tgtNameBuf.Ptr, "Int") = 0) {
                                friendly := Trim(StrGet(tgtNameBuf.Ptr + 36, 64, "UTF-16"))
                                if (friendly != "") {
                                    friendlyByGdi[gdiName] := friendly
                                }
                            }
                        }
                    }
                }
            }
    }

    snap := { friendly: friendlyByGdi, paths: pathByGdi }
    if (queryOk && pathByGdi.Count > 0) {
        cachedDisplayTopo := snap
        lastDisplayTopoTick := A_TickCount
    }
    return snap
}

GetFriendlyMonitorName(monIdx) {
    gdiName := ""
    try gdiName := MonitorGetName(monIdx)
    if (gdiName = "") {
        return "Display " monIdx
    }

    topo := GetDisplayTopoSnapshot()
    if topo.friendly.Has(gdiName) {
        return topo.friendly[gdiName]
    }

    try {
        monDev := Buffer(840, 0)
        NumPut("UInt", 840, monDev, 0)
        if DllCall("user32\EnumDisplayDevicesW", "Str", gdiName, "UInt", 0, "Ptr", monDev.Ptr, "UInt", 0, "Int") {
            monStr := Trim(StrGet(monDev.Ptr + 68, 128, "UTF-16"))
            if (monStr != "" && monStr != "Generic PnP Monitor" && monStr != "Generic Monitor") {
                return monStr
            }
        }
    }
    return StrReplace(gdiName, "\\.\", "")
}

GetMonitorRefreshRate(monIdx) {
    gdiName := ""
    try gdiName := MonitorGetName(monIdx)
    if (gdiName = "") {
        return 0
    }
    dm := Buffer(220, 0)
    NumPut("UShort", 220, dm, 68)
    if DllCall("user32\EnumDisplaySettingsW", "Str", gdiName, "Int", -1, "Ptr", dm.Ptr, "Int") {
        return NumGet(dm, 184, "UInt")
    }
    return 0
}

GetMonitorHoverInfo(monIdx) {
    priIdx := MonitorGetPrimary()
    name := GetFriendlyMonitorName(monIdx)
    MonitorGet(monIdx, &l, &t, &r, &b)
    w := Abs(r - l)
    h := Abs(b - t)
    hz := GetMonitorRefreshRate(monIdx)
    role := (monIdx = priIdx) ? "Primary" : "Secondary"
    hzStr := (hz > 0) ? (" @ " hz " Hz") : ""
    return "Monitor " monIdx " (" role "): " name " — " w "x" h hzStr
}

GetExtraMonitorAtPoint(x, y) {
    priIdx := MonitorGetPrimary()
    Loop GetDetectedMonitorCount() {
        if (A_Index = priIdx) {
            continue
        }
        try {
            MonitorGet(A_Index, &mLeft, &mTop, &mRight, &mBottom)
            if (x >= mLeft && x < mRight && y >= mTop && y < mBottom) {
                return A_Index
            }
        }
    }
    return 0
}


IsPointOnExtraMonitor(x, y) {
    return (GetExtraMonitorAtPoint(x, y) > 0)
}
RegisterDisplayPowerHook() {
    global displayPowerGuid, displayPowerHandle
    displayPowerGuid := Buffer(16)
    ; GUID_CONSOLE_DISPLAY_STATE reports the actual power state, including wake.
    DllCall("ole32\CLSIDFromString", "WStr", "{6FE69556-704A-47A0-8F24-C28D936FDA47}", "Ptr", displayPowerGuid, "HRESULT")
    displayPowerHandle := DllCall("RegisterPowerSettingNotification", "Ptr", A_ScriptHwnd, "Ptr", displayPowerGuid, "UInt", 0, "Ptr")
}

UnregisterDisplayPowerHook() {
    global displayPowerHandle
    if (IsSet(displayPowerHandle) && displayPowerHandle) {
        DllCall("UnregisterPowerSettingNotification", "Ptr", displayPowerHandle)
        displayPowerHandle := 0
    }
}

UpdateDisplayPowerState(ptr) {
    global displayPowerGuid, displaysOff
    ; A WM_POWERBROADCAST message can also be sent with an invalid pointer.
    data := Buffer(24)
    if (!ptr || !IsSet(displayPowerGuid)
        || !DllCall("ReadProcessMemory", "Ptr", -1, "Ptr", ptr, "Ptr", data, "UPtr", data.Size, "Ptr", 0)) {
        return
    }
    if (NumGet(data, 16, "UInt") = 4 && DllCall("ntdll\RtlCompareMemory", "Ptr", data, "Ptr", displayPowerGuid, "UPtr", 16, "UPtr") = 16) {
        displaysOff := NumGet(data, 20, "UInt") = 0
    }
}

OnDisplayOrPowerChange(wParam, lParam, msg, hwnd) {
    global lastDisplayChangeTick
    if (msg = 0x0218 && wParam = 0x8013) {    ; PBT_POWERSETTINGCHANGE
        UpdateDisplayPowerState(lParam)
        return
    }
    ; Only resume events need a topology refresh.
    if (msg = 0x0218 && wParam != 0x7 && wParam != 0x12) {
        return
    }
    lastDisplayChangeTick := A_TickCount
    if (msg = 0x0218) {
        ResetAllIdleTimers()    ; time spent asleep is not idle time
        PowerResumeFlag(true)
    }
    SetTimer(HandleDisplayOrPowerChange, -500)               ; a burst of messages becomes one handler run
SetTimer(() => (IsObject(SettingsGui) ? BackdropCheckMonitorNow(SettingsGui.Hwnd, true) : 0), -150)
}

; Set by a resume from sleep; read (and cleared) by the handler below
PowerResumeFlag(set) {
    static pending := false
    if set {
        return pending := true
    }
    was := pending, pending := false
    return was
}
HandleDisplayOrPowerChange() {
    global isManualBlackoutOn, isManualPrimaryDimOn, isAutoPrimaryDimmed, isAutoExtraDimmed, isManualExtraDimOn
    global manualExtraMonSet, cachedHdrState, Active_HDR_Mode, lastHdrCheckTick, lastConnectedMonitorCount, lastPrimaryMonitorIdx, SettingsGui, SettingsActiveTab
    global lastDisplayChangeTick
    static lastSig := ""

    InvalidateDisplayTopoCache()
    newHdr := QueryWindowsPrimaryHdrState()
    newMonCount := GetDetectedMonitorCount()
    newPriIdx := MonitorGetPrimary()

    ; Some monitors re-announce the same setup again and again (VRR / HDR handshakes). If nothing really changed, leave everything alone.
    sig := newMonCount "|" (newHdr ? "1" : "0") "|p" newPriIdx
    Loop newMonCount {
        try {
            MonitorGet(A_Index, &l, &t, &r, &b)
            sig .= "|" l "," t "," r "," b
        }
        try sig .= (GetMonitorHdrInfo(A_Index).enabled ? "h" : "s")    ; HDR / SDR of every monitor, not only Monitor 1
    }
    resumed := PowerResumeFlag(false)
    if (sig = lastSig && !resumed) {
        return
    }
    lastSig := sig
    if resumed {
        ResetAllIdleTimers()    ; time spent asleep is not idle time (also covers a resume whose display message arrived late)
    }
    primaryChanged := (IsSet(lastPrimaryMonitorIdx) && lastPrimaryMonitorIdx > 0 && lastPrimaryMonitorIdx != newPriIdx)
    lastPrimaryMonitorIdx := newPriIdx
    if (primaryChanged || newMonCount < lastConnectedMonitorCount) {
        ; A monitor was unplugged or another one became the Windows primary: a held Peek would put back dims for the old layout
        CancelPeekState()
    }

    cachedHdrState := newHdr
    Active_HDR_Mode := newHdr
    lastHdrCheckTick := A_TickCount
    lastDisplayChangeTick := A_TickCount
    DebugLogEvent("Display setup changed - " newMonCount " monitor(s) connected, Monitor " newPriIdx " (primary) is in " (newHdr ? "HDR" : "SDR") " mode")

    if (isManualBlackoutOn || isManualPrimaryDimOn || isAutoPrimaryDimmed) {
        PositionPrimaryOverlay()
        if !isManualBlackoutOn {
            StartPrimaryOverlayFade(GetActivePrimaryDimAlpha())
        }
    }
    ; Forget dims of monitors that are gone, and of the monitor that just became the Windows primary
    ; (the primary is handled by Monitor 1's own state, not by the extra-monitor set)
    global extraMonDimmedSet, extraMonPreDimSet
    pruned := false
    for monIdx in extraMonDimmedSet.Clone() {
        if (monIdx > newMonCount || monIdx = newPriIdx) {
            extraMonDimmedSet.Delete(monIdx)
            pruned := true
        }
    }
    if (extraMonDimmedSet.Count = 0) {
        isAutoExtraDimmed := false
    }
    for monIdx in extraMonPreDimSet.Clone() {
        if (monIdx > newMonCount || monIdx = newPriIdx) {
            extraMonPreDimSet.Delete(monIdx)
            pruned := true
        }
    }
    for monIdx in manualExtraMonSet.Clone() {
        if (monIdx > newMonCount || monIdx = newPriIdx) {
            manualExtraMonSet.Delete(monIdx)
            pruned := true
        }
    }
    if (newMonCount <= 1) {
        isAutoExtraDimmed  := false
        isManualExtraDimOn := false
        manualExtraMonSet  := Map()
        extraMonDimmedSet  := Map()
        extraMonPreDimSet  := Map()
        StartExtraFade(0)
    } else if (isAutoExtraDimmed || isManualExtraDimOn || manualExtraMonSet.Count > 0 || extraMonPreDimSet.Count > 0) {
        StartExtraFade(GetActiveExtraDimAlpha())
    } else if pruned {
        StartExtraFade(0)
    }
    RearmManualWakeAnchors()
    RegisterAllHotkeys()
    SetupTrayMenu()
    SyncLiveHdrIndicators()

    if (newMonCount != lastConnectedMonitorCount || primaryChanged) {
        lastConnectedMonitorCount := newMonCount
        if IsObject(SettingsGui) {
            savedTab := SettingsActiveTab
            CloseSettingsGui()
            OpenSettingsGui(savedTab)
        }
    }
}

; ------------------------------------------------------------------------------
; Monitor 1 settings tab (tab 1). Moved out of OpenSettingsGui in OLED_Engine.ahk unchanged, wrapped in a function.
; Returns the controls the Apply handler in OpenSettingsGui reads. Matching Monitor 2+ layout: BuildExtraMonitorTab (MonitorTabs.ahk).
; ------------------------------------------------------------------------------
BuildPrimaryMonitorTab(g, tabs, lay, priIdx, priHdrInfo, liveHdr) {
    tipDesktopSec  := "Idle delay (in seconds) before dimming or blacking out when on the Windows Desktop, browsing, or using regular apps."
    tipNormGameSec := "Idle delay (in seconds) before dimming or blacking out while playing a standard fullscreen or borderless game."
    tipCompGameSec := "Idle delay (in seconds) before dimming or blacking out while a game in your Competitive Games list is running."
    tipPausedSec   := "Idle delay (in seconds) before dimming or blacking out when a video player (MPC-HC, Stremio, VLC, mpv, etc.) is paused. Fullscreen/maximized browser videos (such as YouTube) on Monitor 1 do not dim while playing, and windowed videos are detected through the display-on request Windows exposes."
    tipDimLevel    := "Controls screen darkness when idle: 0% turns dimming off, while 100% is pure black (#000000) pixel-off blackout."
    tipFadeSpeed   := "Controls how smoothly the screen fades in and out (in milliseconds). Set to 0 ms for an instant switch."

    tabs.UseTab(1)

            chkPriAuto := g.AddCheckbox("x" lay.bx " y43 h26 w" (lay.bw - 180) " Checked" Primary_Auto_Enabled, "Auto dim when idle")
    StyleControlTheme(chkPriAuto, UI_Dark_Mode)
    chkPriAuto.SetFont("s9.5 bold " (UI_Dark_Mode ? "cFFFFFF" : "c000000"), "Segoe UI")
    MakeMasterSwitch(chkPriAuto, "Manual only", , lay.bw)
    RegisterTip(chkPriAuto, "Master toggle for automatic idle dimming on Monitor 1. When OFF, only manual dim / blackout (hotkey or tray) works and the Dim Level below still applies to it.")
    ddlPriWake := AddWakeDropdown(g, lay, UI_Dark_Mode, MonitorGetPrimary(), "Monitor 1")

    boxHdrMode := AddSectionBox(g, lay.bx, 72, lay.bw, 56, "HDR && Display Mode", UI_Dark_Mode)
    chkHdrSdr := g.AddCheckbox("x" lay.ix " y94 w" lay.colW " Checked" (priHdrInfo.supported && OLED_HDR_SDR_Mode_Enabled), "Separate HDR/SDR profiles")
    StyleControlTheme(chkHdrSdr, UI_Dark_Mode)
    RegisterTip(chkHdrSdr, priHdrInfo.supported ? "Uses separate idle delays and dim levels depending on whether Windows HDR is currently ON or OFF." : "Monitor 1 does not support HDR.")


    swPriHdr := CreateSdrHdrSwitch(g, lay.c2x + 96, 91, 128, 24, priIdx, priHdrInfo.supported, liveHdr, true)
    EnsureHdrSwitchEntry(swPriHdr).masterChk := chkPriAuto
    RegisterTip(swPriHdr, priHdrInfo.supported ? "Click to toggle between SDR and HDR for Monitor 1." : "Monitor 1 does not support HDR.")

    txtHdrStatus := g.AddText("x" lay.c2x " y95 w90 +0x100", "Windows HDR")
    StyleControlTheme(txtHdrStatus, UI_Dark_Mode)
    RegisterTip(txtHdrStatus, priHdrInfo.supported ? "The HDR mode Windows is using on Monitor 1 right now." : "Monitor 1 does not support HDR.")

    if priHdrInfo.supported {
        swPriHdr.OnEvent("Click", (*) => ToggleMonitorHdrFromSwitch(priIdx, swPriHdr))
    } else {
        chkHdrSdr.Enabled := false
        txtHdrStatus.Enabled := false
    }

    priSepInitial := priHdrInfo.supported && OLED_HDR_SDR_Mode_Enabled
    boxTimers := AddSectionBox(g, lay.bx, 136, lay.bw, 92, priSepInitial ? "SDR Idle Delay  (0 = Disabled)" : "Idle Delay  (0 = Disabled)", UI_Dark_Mode)
    t1 := g.AddText("x" lay.ix " y160 w" lay.lblW " +0x100", "Desktop (s)")
    edtSdrDesk := g.AddEdit("x" lay.e1 " y157 w" lay.edW " Number")
    udSdrDesk := g.AddUpDown("+0x80 Range0-3600", Primary_SDR_Desktop_Sec)
    RegisterTip(t1, tipDesktopSec " Set to 0 to disable.")
    RegisterTip(edtSdrDesk, tipDesktopSec " Set to 0 to disable.")

    t2 := g.AddText("x" lay.c2x " y160 w" lay.lblW " +0x100", "Standard Game (s)")
    edtSdrNorm := g.AddEdit("x" (lay.ir - lay.edW) " y157 w" lay.edW " Number")
    udSdrNorm := g.AddUpDown("+0x80 Range0-3600", Primary_SDR_Normal_Sec)
    RegisterTip(t2, tipNormGameSec " Set to 0 to disable.")
    RegisterTip(edtSdrNorm, tipNormGameSec " Set to 0 to disable.")

    t3 := g.AddText("x" lay.ix " y190 w" lay.lblW " +0x100", "Competitive Game (s)")
    edtSdrComp := g.AddEdit("x" lay.e1 " y187 w" lay.edW " Number")
    udSdrComp := g.AddUpDown("+0x80 Range0-3600", Primary_SDR_Comp_Sec)
    RegisterTip(t3, tipCompGameSec " Set to 0 to disable.")
    RegisterTip(edtSdrComp, tipCompGameSec " Set to 0 to disable.")

    t4 := g.AddText("x" lay.c2x " y190 w" lay.lblW " +0x100", "Paused Video (s)")
    edtSdrPause := g.AddEdit("x" (lay.ir - lay.edW) " y187 w" lay.edW " Number")
    udSdrPause := g.AddUpDown("+0x80 Range0-3600", Primary_SDR_Paused_Sec)
    RegisterTip(t4, tipPausedSec " Set to 0 to disable.")
    RegisterTip(edtSdrPause, tipPausedSec " Set to 0 to disable.")

    boxHdr := AddSectionBox(g, lay.bx, 236, lay.bw, 92, "HDR Idle Delay  (0 = Disabled)", UI_Dark_Mode)
    t5 := g.AddText("x" lay.ix " y260 w" lay.lblW " +0x100", "Desktop (s)")
    edtHdrDesk := g.AddEdit("x" lay.e1 " y257 w" lay.edW " Number")
    udHdrDesk := g.AddUpDown("+0x80 Range0-3600", Primary_HDR_Desktop_Sec)
    RegisterTip(t5, tipDesktopSec " Set to 0 to disable.")
    RegisterTip(edtHdrDesk, tipDesktopSec " Set to 0 to disable.")

    t6 := g.AddText("x" lay.c2x " y260 w" lay.lblW " +0x100", "Standard Game (s)")
    edtHdrNorm := g.AddEdit("x" (lay.ir - lay.edW) " y257 w" lay.edW " Number")
    udHdrNorm := g.AddUpDown("+0x80 Range0-3600", Primary_HDR_Normal_Sec)
    RegisterTip(t6, tipNormGameSec " Set to 0 to disable.")
    RegisterTip(edtHdrNorm, tipNormGameSec " Set to 0 to disable.")

    t7 := g.AddText("x" lay.ix " y290 w" lay.lblW " +0x100", "Competitive Game (s)")
    edtHdrComp := g.AddEdit("x" lay.e1 " y287 w" lay.edW " Number")
    udHdrComp := g.AddUpDown("+0x80 Range0-3600", Primary_HDR_Comp_Sec)
    RegisterTip(t7, tipCompGameSec " Set to 0 to disable.")
    RegisterTip(edtHdrComp, tipCompGameSec " Set to 0 to disable.")

    t8 := g.AddText("x" lay.c2x " y290 w" lay.lblW " +0x100", "Paused Video (s)")
    edtHdrPause := g.AddEdit("x" (lay.ir - lay.edW) " y287 w" lay.edW " Number")
    udHdrPause := g.AddUpDown("+0x80 Range0-3600", Primary_HDR_Paused_Sec)
    RegisterTip(t8, tipPausedSec " Set to 0 to disable.")
    RegisterTip(edtHdrPause, tipPausedSec " Set to 0 to disable.")

    boxDim := AddSectionBox(g, lay.bx, 336, lay.bw, 166, "Dim Level && Fade Speed  (0% = Disabled)", UI_Dark_Mode)
    priDiv1 := g.AddText("x" lay.ix " y418 w" lay.iw " h2 0x10")      ; divider: dim levels | fade speed
    priDiv2 := g.AddText("x" lay.ix " y452 w" lay.iw " h2 0x10")      ; divider: settings | action buttons
    t9 := g.AddText("x" lay.ix " y362 w" lay.dLblW " +0x100", priSepInitial ? "SDR Dim Level" : "Dim Level")
    sldPriDark := g.AddSlider("x" lay.dSldX " y360 w" lay.dSldW " NoTicks ToolTip +AltSubmit Range0-100", Primary_Dim_Percent)
    txtPriDark := g.AddText("x" lay.dPctX " y362 w44 +0x100", Primary_Dim_Percent "%")
    txtPriSdrBlk := g.AddText("x" lay.dChkX " y362 w" lay.dChkW " +0x100", "Blackout")
    txtPriSdrBlk.SetFont("s8 italic", "Segoe UI")
    RegisterTip(t9, tipDimLevel)
    RegisterTip(sldPriDark, tipDimLevel)

    t10 := g.AddText("x" lay.ix " y394 w" lay.dLblW " +0x100", "HDR Dim Level")
    sldPriHdrDark := g.AddSlider("x" lay.dSldX " y392 w" lay.dSldW " NoTicks ToolTip +AltSubmit Range0-100", Primary_HDR_Dim_Percent)
    txtPriHdrDark := g.AddText("x" lay.dPctX " y394 w44 +0x100", Primary_HDR_Dim_Percent "%")
    txtPriHdrBlk := g.AddText("x" lay.dChkX " y394 w" lay.dChkW " +0x100", "Blackout")
    txtPriHdrBlk.SetFont("s8 italic", "Segoe UI")
    RegisterTip(t10, tipDimLevel)
    RegisterTip(sldPriHdrDark, tipDimLevel)

    t11 := g.AddText("x" lay.ix " y426 w" lay.dLblW " +0x100", "Fade Speed")
    sldPriFade := g.AddSlider("x" lay.dSldX " y424 w" lay.dSldW " NoTicks ToolTip +AltSubmit Range0-2000", Primary_Fade_Ms)
    txtPriFade := g.AddText("x" lay.dPctX " y426 w52 +0x100", Primary_Fade_Ms " ms")
    RegisterTip(t11, tipFadeSpeed)
    RegisterTip(sldPriFade, tipFadeSpeed)
    chkPriGentle := g.AddCheckbox("x" lay.dChkX " y425 w" (lay.dChkW + 8) " Checked" GetGentleDim(priIdx), "Gentle")
    RegisterTip(chkPriGentle, GentleTip("Monitor 1"))

    btnTestPri := g.AddButton("x" lay.ix " y462 w132 h26", "Test Dim (3s)")
    RegisterTip(btnTestPri, "Previews Monitor 1's current Dim Level and Fade Speed for 3 seconds.")
    btnTestPri.OnEvent("Click", (*) => PreviewPrimaryDim(sldPriDark.Value, sldPriHdrDark.Value, sldPriFade.Value, QueryWindowsPrimaryHdrState(), priHdrInfo.supported && !!chkHdrSdr.Value))

    btnResetPri := g.AddButton("x" (lay.ir - lay.rstW) " y462 w" lay.rstW " h26", "Reset Defaults")
    RegisterTip(btnResetPri, "Restores Monitor 1 delays, dim levels, fade speed, and HDR options to their default values.")
    AddLiveStatusBox(g, UI_Dark_Mode, priIdx, true, 1)

    prevPriSdrVal := (Primary_Dim_Percent < 100) ? Primary_Dim_Percent : 75
    prevPriHdrVal := (Primary_HDR_Dim_Percent < 100) ? Primary_HDR_Dim_Percent : 75

    sldPriDark.OnEvent("Change", (*) => (
        txtPriDark.Text := sldPriDark.Value "%",
        FadeHint(txtPriSdrBlk, sldPriDark.Value = 100),
        (sldPriDark.Value < 100) ? (prevPriSdrVal := sldPriDark.Value) : 0,
        SliderRedrawNoErase(sldPriDark),
        MarkSettingsDirty()
    ))

    sldPriHdrDark.OnEvent("Change", (*) => (
        txtPriHdrDark.Text := sldPriHdrDark.Value "%",
        FadeHint(txtPriHdrBlk, sldPriHdrDark.Value = 100),
        (sldPriHdrDark.Value < 100) ? (prevPriHdrVal := sldPriHdrDark.Value) : 0,
        SliderRedrawNoErase(sldPriHdrDark),
        MarkSettingsDirty()
    ))
    sldPriFade.OnEvent("Change", (*) => (txtPriFade.Text := sldPriFade.Value " ms", SliderRedrawNoErase(sldPriFade), MarkSettingsDirty()))

    hdrOnlyCtrls := [boxHdr, t5, edtHdrDesk, udHdrDesk, t6, edtHdrNorm, udHdrNorm, t7, edtHdrComp, udHdrComp, t8, edtHdrPause, udHdrPause, t10, sldPriHdrDark, txtPriHdrDark, txtPriHdrBlk, priDiv1]
    allMainCtrls := [
        boxHdrMode, btnResetPri, boxTimers,
        t1, edtSdrDesk, udSdrDesk, t2, edtSdrNorm, udSdrNorm,
        t3, edtSdrComp, udSdrComp, t4, edtSdrPause, udSdrPause,
        boxHdr, t5, edtHdrDesk, udHdrDesk, t6, edtHdrNorm, udHdrNorm,
        t7, edtHdrComp, udHdrComp, t8, edtHdrPause, udHdrPause, boxDim,
        t9, sldPriDark, txtPriDark, txtPriSdrBlk, t10, sldPriHdrDark, txtPriHdrDark, txtPriHdrBlk,
        t11, sldPriFade, txtPriFade, btnTestPri, chkPriGentle
    ]
    if priHdrInfo.supported {
        allMainCtrls.Push(chkHdrSdr)
        allMainCtrls.Push(swPriHdr)
        allMainCtrls.Push(txtHdrStatus)
    }

    ; Controls that only matter for AUTOMATIC dimming. Dim level / fade / HDR options stay usable for manual dim.
    autoOnlyMain := [
        boxTimers, t1, edtSdrDesk, udSdrDesk, t2, edtSdrNorm, udSdrNorm,
        t3, edtSdrComp, udSdrComp, t4, edtSdrPause, udSdrPause,
        boxHdr, t5, edtHdrDesk, udHdrDesk, t6, edtHdrNorm, udHdrNorm,
        t7, edtHdrComp, udHdrComp, t8, edtHdrPause, udHdrPause, chkPriGentle
    ]

    for c in allMainCtrls {
        if !HdrSwitchMap.Has(c.Hwnd) {
            StyleControlTheme(c, UI_Dark_Mode)
        }
        if (c.Type = "Edit") {
            c.OnEvent("Change", MarkSettingsDirty)
        } else if (c.Type = "CheckBox") {
            c.OnEvent("Click", MarkSettingsDirty)
        }
    }
    for c in [txtPriSdrBlk, txtPriHdrBlk] {
        StyleControlTheme(c, UI_Dark_Mode, true)    ; muted
    }
    FadeHint(txtPriSdrBlk, Primary_Dim_Percent = 100, false)
    FadeHint(txtPriHdrBlk, Primary_HDR_Dim_Percent = 100, false)

    ApplyProfileLayout(*) {
        ox := 0, oy := 0
        try {
            boxHdrMode.GetPos(&bx, &by)
            ox := bx - lay.bx
            oy := by - 72
        }
        DllCall("SendMessage", "Ptr", g.Hwnd, "UInt", 0x000B, "Ptr", 0, "Ptr", 0)
        sep := priHdrInfo.supported && !!chkHdrSdr.Value
        boxTimers.Text := sep ? "SDR Idle Delay  (0 = Disabled)" : "Idle Delay  (0 = Disabled)"
        t9.Text := sep ? "SDR Dim Level" : "Dim Level"
        for hc in hdrOnlyCtrls {
            hc.Visible := sep
        }
        rstX := lay.ir - lay.rstW
        if sep {
            boxDim.Move(lay.bx + ox, 336 + oy, lay.bw, 166)
            t9.Move(lay.ix + ox, 362 + oy)
            sldPriDark.Move(lay.dSldX + ox, 360 + oy, lay.dSldW, 24)
            txtPriDark.Move(lay.dPctX + ox, 362 + oy)
            txtPriSdrBlk.Move(lay.dChkX + ox, 362 + oy)
            t10.Move(lay.ix + ox, 394 + oy)
            sldPriHdrDark.Move(lay.dSldX + ox, 392 + oy, lay.dSldW, 24)
            txtPriHdrDark.Move(lay.dPctX + ox, 394 + oy)
            txtPriHdrBlk.Move(lay.dChkX + ox, 394 + oy)
            priDiv1.Move(lay.ix + ox, 418 + oy)
            t11.Move(lay.ix + ox, 426 + oy)
            sldPriFade.Move(lay.dSldX + ox, 424 + oy, lay.dSldW, 24)
            txtPriFade.Move(lay.dPctX + ox, 426 + oy)
            chkPriGentle.Move(lay.dChkX + ox, 425 + oy)
            priDiv2.Move(lay.ix + ox, 452 + oy)
            btnTestPri.Move(lay.ix + ox, 462 + oy)
            btnResetPri.Move(rstX + ox, 462 + oy)
        } else {
            boxDim.Move(lay.bx + ox, 236 + oy, lay.bw, 134)
            t9.Move(lay.ix + ox, 262 + oy)
            sldPriDark.Move(lay.dSldX + ox, 260 + oy, lay.dSldW, 24)
            txtPriDark.Move(lay.dPctX + ox, 262 + oy)
            txtPriSdrBlk.Move(lay.dChkX + ox, 262 + oy)
            t11.Move(lay.ix + ox, 294 + oy)
            sldPriFade.Move(lay.dSldX + ox, 292 + oy, lay.dSldW, 24)
            txtPriFade.Move(lay.dPctX + ox, 294 + oy)
            chkPriGentle.Move(lay.dChkX + ox, 293 + oy)
            priDiv2.Move(lay.ix + ox, 320 + oy)
            btnTestPri.Move(lay.ix + ox, 330 + oy)
            btnResetPri.Move(rstX + ox, 330 + oy)
        }
        DllCall("SendMessage", "Ptr", g.Hwnd, "UInt", 0x000B, "Ptr", 1, "Ptr", 0)
        DllCall("RedrawWindow", "Ptr", g.Hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x0485)
        MarkSettingsDirty()
    }

    btnResetPri.OnEvent("Click", (*) => ( chkPriAuto.Value := 1,
        ddlPriWake.Value := 3,
        chkHdrSdr.Value := priHdrInfo.supported ? 1 : 0,
        udSdrDesk.Value := 23,
        udSdrNorm.Value := 35,
        udSdrComp.Value := 45,
        udSdrPause.Value := 10,
        udHdrDesk.Value := 15,
        udHdrNorm.Value := 23,
        udHdrComp.Value := 23,
        udHdrPause.Value := 10,
        sldPriDark.Value := 100,
        txtPriDark.Text := "100%",
        FadeHint(txtPriSdrBlk, true),
        sldPriHdrDark.Value := 100,
        txtPriHdrDark.Text := "100%",
        FadeHint(txtPriHdrBlk, true),
        sldPriFade.Value := 350,
        txtPriFade.Text := "350 ms",
        chkPriGentle.Value := 0,
        SetControlsEnabled(allMainCtrls, true),
        ApplyProfileLayout(),
        swEntry := EnsureHdrSwitchEntry(swPriHdr, priIdx, priHdrInfo.supported, liveHdr, true),
        UpdateSdrHdrSwitchVisual(swPriHdr, priHdrInfo.supported, IsObject(swEntry) ? swEntry.enabled : liveHdr, true),
        SetControlsEnabled(autoOnlyMain, !!chkPriAuto.Value),
        SyncHdrSwitchMaster(swPriHdr),
        MarkSettingsDirty()
    ))

    syncMainAutoState(*) {
        SetControlsEnabled(autoOnlyMain, !!chkPriAuto.Value)
        SyncHdrSwitchMaster(swPriHdr)
        MarkSettingsDirty()
    }
    chkHdrSdr.OnEvent("Click", ApplyProfileLayout)
    chkPriAuto.OnEvent("Click", syncMainAutoState)

    ApplyProfileLayout()
    SetControlsEnabled(autoOnlyMain, !!Primary_Auto_Enabled)
    SyncHdrSwitchMaster(swPriHdr)

    return {chkPriAuto: chkPriAuto
        , ddlPriWake: ddlPriWake
        , chkPriGentle: chkPriGentle
        , hdrSupported: priHdrInfo.supported
        , chkHdrSdr: chkHdrSdr
        , sldPriDark: sldPriDark
        , sldPriHdrDark: sldPriHdrDark
        , sldPriFade: sldPriFade
        , edtSdrDesk: edtSdrDesk
        , edtSdrNorm: edtSdrNorm
        , edtSdrComp: edtSdrComp
        , edtSdrPause: edtSdrPause
        , edtHdrDesk: edtHdrDesk
        , edtHdrNorm: edtHdrNorm
        , edtHdrComp: edtHdrComp
        , edtHdrPause: edtHdrPause}
}

; ---- Live Status box (Monitor tabs) -------------------------------------------
; Settings is the active window while it is open, so the foreground app is always "OLED Engine". In that
; case the first normal window behind it is used, which is the app the engine would see if Settings were closed.

; [live-tidy] The one separator used between the two halves of every Live Status line (the countdown prefix measures it too)
LiveStatusSep() {
    return "   |   "
}

; [live-case] Live Status / tray wording: first letter of a text upper case ("never while video plays" -> "Never while video plays")
LiveCap(s) {
    if (s = "") {
        return s
    }
    return StrUpper(SubStr(s, 1, 1)) SubStr(s, 2)
}

; [live-case] Process name for display: no ".exe", known apps get their proper name, any other all-lower-case name gets a capital ("brave.exe" -> "Brave")
LiveAppName(exe) {
    name := RegExReplace(exe, "i)\.exe$")
    known := Map()
    known.CaseSense := "Off"
    known.Set("vlc", "VLC", "mpv", "MPV", "mpc-hc", "MPC-HC", "mpc-hc64", "MPC-HC", "mpc-be", "MPC-BE", "mpc-be64", "MPC-BE"
        , "obs64", "OBS", "obs32", "OBS", "msedge", "Edge", "chrome", "Chrome", "firefox", "Firefox", "brave", "Brave", "browser", "Yandex", "duckduckgo", "DuckDuckGo", "librewolf", "LibreWolf", "palemoon", "Pale Moon"
        , "seamonkey", "SeaMonkey", "qqbrowser", "QQ Browser", "ucbrowser", "UC Browser", "360chrome", "360 Browser")
    if known.Has(name) {
        return known[name]
    }
    return (name == StrLower(name)) ? LiveCap(name) : name
}

; [live-case] A "why" text that may name processes ("brave.exe (running)" -> "Brave (running)"), first letter upper case
LiveWhy(s) {
    out := ""
    pos := 1
    while RegExMatch(s, "i)[\w\-]+\.exe", &m, pos) {
        out .= SubStr(s, pos, m.Pos - pos) LiveAppName(m[0])
        pos := m.Pos + m.Len
    }
    return LiveCap(out SubStr(s, pos))
}

; [live-grid] Returns the Live Status parts for one monitor as an object: now (activity + app), after (the idle delay or why it never dims),
; state, countdown (seconds to the next dim, -1 for none) and icon (exe path of the app named in "now", "" for none).
GetLiveStatusPartsFull(monIdx, isPrimary) {
    global Primary_Auto_Enabled, isAutomationPaused, isManualBlackoutOn, isManualPrimaryDimOn, isAutoPrimaryDimmed, Debug_Log_Enabled
    global manualExtraMonSet, isManualExtraDimOn, extraMonDimmedSet, lastPrimaryActiveTick, lastExtraActiveTick, extraMonLastActiveTick
    global primaryPreDimAlpha, extraMonPreDimSet, Never_Dim_On_Share, LIVE_COUNTDOWN_HOLD_MS

    ; Each monitor reports ITS OWN top window (never Monitor 1's / the foreground app's)
    info := GetMonitorContextInfo(monIdx)
    ctx  := info.ctx
    snap := info.snap
    movieMons := Map()
    try movieMons := GetMoviePlayingMonitorsCached()

    if isPrimary {
        autoOn := !!Primary_Auto_Enabled
        alpha  := GetActivePrimaryDimAlpha()
    } else {
        autoOn := !!GetExtraMonSetting(monIdx, "Auto")
        alpha  := GetEffectiveExtraMonAlpha(monIdx)
    }
    if (movieMons.Has(monIdx) && ctx != "movie_paused") {
        ctx := "movie_playing"
    }
    sec := isPrimary ? GetPrimaryTimeoutSeconds(ctx) : GetEffectiveExtraMonTimeoutSec(monIdx, ctx)
    streamMons := Map()
    try streamMons := GetLiveStreamMonitors()
    streamAwake := Never_Dim_On_Share && (ctx = "live_stream" || streamMons.Has(monIdx))    ; [live-stream-label]

    if !autoOn {
        delayTxt := "Never (auto dim off)"
    } else if (alpha <= 0) {
        delayTxt := "Never (dim level 0%)"
    } else if streamAwake {
        delayTxt := "Never while live stream is on"
    } else if (ctx = "movie_playing") {
        delayTxt := "Never while video plays"
    } else if (sec <= 0) {
        delayTxt := "Never (delay is 0)"
    } else {
        delayTxt := sec " s idle"
        ; [live-gentle] Gentle dim is on for this monitor: say so, in the same " · " style as the rest of the box
        if (GetGentleDim(monIdx) && (isPrimary || GetWakeMode(monIdx) != 2)) {
            delayTxt .= " · Gentle"
        }
    }

    appTxt := ""
    iconPath := ""    ; [live-icon] exe of the app shown in the "Now:" text, "" when no app is named
    if (info.carried = -1) {
        appTxt := " · Game running"
    } else if (info.carried > 0) {
        appTxt := " · Game on Monitor " info.carried
    } else if (ctx != "desktop" && IsObject(snap) && snap.exe != "") {
        ; [live-mode] say how the window is shown: "Video playing · brave (fullscreen)"
        modeTxt := ""
        try {
            if IsWindowFullscreenOnMonitor(snap.hwnd, monIdx) {
                modeTxt := "Fullscreen"
            } else if IsWindowMaximizedOnMonitor(snap.hwnd, monIdx) {
                modeTxt := "Maximized"
            }
        }
        appTxt := " · " LiveAppName(snap.exe) (modeTxt != "" ? " (" modeTxt ")" : "")
        iconPath := GetSnapExePath(snap)
    }
    nowTxt := (ctx = "live_stream" ? "Live stream" : LiveCap(FriendlyCtx(ctx))) appTxt

    monManual := isPrimary ? (isManualBlackoutOn || isManualPrimaryDimOn) : (isManualExtraDimOn || manualExtraMonSet.Has(monIdx))
    if isAutomationPaused {
        state := "Dimming paused"
        if (pauseResumeAtTick > 0) {
            state .= LiveStatusSep() "Resumes in " Max(1, Ceil((pauseResumeAtTick - A_TickCount) / 60000)) " min"
        }
    } else if IsExcludedProcessRunning() {
        blocker := PresetNeverDimActive() ? "Preset active" : (NeverDim.Why != "" ? LiveWhy(NeverDim.Why) : "App running")
        state := "Never dim: " blocker
    } else if (streamAwake && !monManual) {
        state := "Never dim: live stream"
    } else if isPrimary {
        state := isManualBlackoutOn ? "Blackout (manual)" : (isManualPrimaryDimOn ? "Dimmed (manual)" : (isAutoPrimaryDimmed ? "Dimmed (idle)" : (primaryPreDimAlpha > 0 ? "Gentle" : "Active")))
    } else {
        state := (isManualExtraDimOn || manualExtraMonSet.Has(monIdx)) ? "Dimmed (manual)" : (extraMonDimmedSet.Has(monIdx) ? "Dimmed (idle)" : (extraMonPreDimSet.Has(monIdx) ? "Gentle" : "Active"))
    }
    ; [glide-smooth] only says WHETHER a countdown applies; the countdown itself is worked out fresh on every call by LiveCountdownParts
    cdOk := ((state = "Active" || state = "Gentle") && autoOn && alpha > 0 && ctx != "movie_playing" && !streamAwake && sec > 0)
    return { now: nowTxt, after: delayTxt, state: state, cdOk: cdOk, sec: sec, icon: iconPath }
}

; [glide-smooth] The countdown number and the bar fraction: cheap arithmetic on the last-activity ticks, no window or media scans.
; (Same maths as before, moved out of GetLiveStatusPartsFull.)
LiveCountdownParts(monIdx, isPrimary, cdOk, sec) {
    global lastPrimaryActiveTick, lastExtraActiveTick, extraMonLastActiveTick, LIVE_COUNTDOWN_HOLD_MS
    countdown := -1    ; seconds left, or -1 when there is no countdown
    frac := -1         ; share of the delay still left (1 = just active, 0 = dims now), -1 when there is no countdown; drives the bar
    total := 0         ; the delay in seconds that share belongs to
    held := false      ; [live-hold] true while input happened within the last LIVE_COUNTDOWN_HOLD_MS
    if cdOk {
        lastTick := isPrimary ? lastPrimaryActiveTick : (extraMonLastActiveTick.Has(monIdx) ? extraMonLastActiveTick[monIdx] : lastExtraActiveTick)
        elapsedMs := A_TickCount - lastTick
        if (elapsedMs < LIVE_COUNTDOWN_HOLD_MS) {
            elapsedMs := 0
            held := true
        }
        countdown := Max(0, Ceil(sec - elapsedMs / 1000))
        frac := Min(1.0, Max(0.0, (sec - elapsedMs / 1000) / sec))
        total := sec
    }
    return {countdown: countdown, frac: frac, total: total, held: held}
}

; [glide-smooth] The Live Status box asked for everything (window scan, media check, app icon, never-dim check) every 100 ms.
; The text parts are now worked out at most every 400 ms per monitor; the countdown and bar stay exact because they are cheap.
GetLiveStatusParts(monIdx, isPrimary, cachedOnly := false) {
    static cache := Map()
    now := A_TickCount
    base := ""
    if cache.Has(monIdx) {
        c := cache[monIdx]
        if ((cachedOnly || now - c.tick < 400) && c.primary = !!isPrimary) {
            base := c.base
        }
    }
    if !IsObject(base) {
        if cachedOnly {    ; [live-instant] nothing cached yet: the next timer tick fills it
            return ""
        }
        base := GetLiveStatusPartsFull(monIdx, isPrimary)
        cache[monIdx] := {tick: now, primary: !!isPrimary, base: base}
    }
    cd := LiveCountdownParts(monIdx, isPrimary, base.cdOk, base.sec)
    return { now: base.now, after: base.after, state: base.state, countdown: cd.countdown, frac: cd.frac, total: cd.total, held: cd.held, icon: base.icon }
}

; Old two-line form of the same information (kept for anything else that still asks for it, e.g. diagnostics)
GetLiveStatusLines(monIdx, isPrimary) {
    p := GetLiveStatusParts(monIdx, isPrimary)
    line2 := "State: " p.state (p.countdown >= 0 ? LiveStatusSep() "Dims in " p.countdown " s" : "")
    return ["Now: " p.now LiveStatusSep() "Dims after: " p.after, line2, p.countdown, p.icon]
}

; [live-fade] Changes a Live Status text. When the text really changes, the new text eases in from the background colour
; (OnCtlColor reads LiveFadeMap) instead of snapping. Not used for the first fill, for the off-mode message or for the countdown.
SetLiveText(ctrl, txt, fade := true) {
    global LiveFadeMap, LiveFadeStart, LIVE_FADE_MS, LIVE_FADE_START, LiveNoFade
    if (ctrl.Text = txt) {
        return
    }
    if (fade && !LiveNoFade && LIVE_FADE_MS > 0 && ctrl.Text != "" && txt != "") {
        LiveFadeMap[ctrl.Hwnd] := LIVE_FADE_START    ; set before the text changes, so the repaint already uses the starting colour
        LiveFadeStart[ctrl.Hwnd] := A_TickCount
        ctrl.Text := txt
        SetTimer(StepLiveFade, 16)
    } else {
        ctrl.Text := txt
    }
}

; Runs only while a fade is going (about 10 steps), then switches itself off. Time based, so a busy moment just skips frames.
StepLiveFade() {
    global LiveFadeMap, LiveFadeStart, LIVE_FADE_MS, LIVE_FADE_START
    if IsWindowDragActive() {
        return
    }
    now := A_TickCount
    finished := []
    for hwnd, startTick in LiveFadeStart {
        p := Min(1.0, (now - startTick) / LIVE_FADE_MS)
        eased := p * p * (3 - 2 * p)
        LiveFadeMap[hwnd] := LIVE_FADE_START + ((1.0 - LIVE_FADE_START) * eased)
        DllCall("InvalidateRect", "Ptr", hwnd, "Ptr", 0, "Int", 1)
        if (p >= 1.0) {
            finished.Push(hwnd)
        }
    }
    for hwnd in finished {
        LiveFadeStart.Delete(hwnd)
        LiveFadeMap.Delete(hwnd)
        DllCall("InvalidateRect", "Ptr", hwnd, "Ptr", 0, "Int", 1)
    }
    if (LiveFadeStart.Count = 0) {
        SetTimer(StepLiveFade, 0)
    }
}

AddLiveStatusBox(g, darkMode, monIdx, isPrimary, tabIdx) {
    global SettingsLayout, LiveStatusRefs, LiveMutedMap, ThemeAccentRgb
    lay := SettingsLayout
    box := AddSectionBox(g, lay.bx, 510, lay.bw, 90, "Live Status", darkMode)
    RegisterGroupTitleTip(box, 110, "What OLED Engine is doing for this monitor right now, refreshed every second.`n`n"
        . "Now: the activity it detects (Desktop, Video playing / paused, Game, Competitive game), with the app and its icon. While Settings is open it looks at the app behind this window.`n"
        . "Dims after: the idle time that applies to that activity (or why it never dims).`n"
        . "State: Active, Gentle dim (the heads-up before a full dim), Dimmed (idle or manual), Blackout, or why dimming is paused.`n"
        . "Dims in: the live countdown to the next dim, shown in red for the last 3 seconds.`n`n"
        . "The bar under the grid drains with that countdown: accent colour normally, amber during a gentle dim, red for the last 3 seconds.")
    ; [live-grid] Two aligned columns. Left: Now / State. Right: Dims after / Dims in. Labels are muted, values are normal text.
    leftW  := Round(lay.iw * 0.6)
    lblW   := 44                      ; width of the "Now" / "State" label column
    rx     := lay.ix + leftW          ; right column: label x
    rvx    := rx + 72                 ; right column: value x
    lvx    := lay.ix + lblW           ; left column: value x
    lvW    := leftW - lblW - 12
    rvW    := lay.ir - rvx
    lblNow   := g.AddText("x" lay.ix " y534 w" (lblW - 4) " +0x100", "Now")
    lblState := g.AddText("x" lay.ix " y558 w" (lblW - 4) " +0x100", "State")
    lblAfter := g.AddText("x" rx " y534 w68 +0x100", "Dims after")
    lblIn    := g.AddText("x" rx " y558 w68 +0x100 Hidden", "Dims in")
    t1 := g.AddText("x" lvx " y534 w" lvW " +0x100 +0x4000", "")     ; Now (+0x4000 = trim with ... instead of overflowing)
    t2 := g.AddText("x" lvx " y558 w" lvW " +0x100 +0x4000", "")     ; State
    t4 := g.AddText("x" rvx " y534 w" rvW " +0x100 +0x4000", "")     ; Dims after
    t3 := g.AddText("x" rvx " y558 w80 +0x100 Hidden", "")           ; Dims in (own control so the seconds can turn red at 3 s or less)
    for c in [lblNow, lblState, lblAfter, lblIn, t1, t2, t3, t4] {
        StyleControlTheme(c, darkMode)
    }
    for c in [lblNow, lblState, lblAfter, lblIn] {
        LiveMutedMap[c.Hwnd] := true    ; painted in the muted theme colour by OnCtlColor
    }
    ; [live-icon] small app icon in front of the Now text (SS_ICON static; the icon itself is set with STM_SETIMAGE)
    pic := g.AddText("x" lvx " y535 w16 h16 +0x3 Hidden", "")
    ; [live-bar] countdown bar: one empty text control that LiveBarTick paints itself (anti-aliased, double-buffered)
    bar := g.AddText("x" lay.ix " y584 w" lay.iw " h6 +0x100", "")
    RegisterTip(bar, "Drains from right to left until this monitor dims.")
    ref := { t1: t1, t2: t2, t3: t3, t4: t4, lblNow: lblNow, lblState: lblState, lblAfter: lblAfter, lblIn: lblIn, pic: pic,
             picShown: false, iconPath: "", iconW: 20, ix: lay.ix, fullW: lay.iw, lvx: lvx, lvW: lvW,
             t3shown: false, offMode: false, mon: monIdx, primary: isPrimary, tab: tabIdx,
             bar: bar, bpw: 0, bph: 0, bf0: -1, bt0: 0, bsec: 0, bshow: 0.0, bcol: ThemeAccentRgb, bcolTgt: ThemeAccentRgb, btrack: -1, bdrawn: false, blast: 0, bhold: false, bcatch: false }
    LiveStatusRefs.Push(ref)
    try {
        lines := AnyMonitorAutoEnabled() ? GetLiveStatusParts(monIdx, isPrimary) : LiveStatusOffLines()
        ApplyLiveStatusLines(ref, lines)
    }
}

; Writes the Live Status grid. "lines" is the object from GetLiveStatusParts, or the two plain sentences from LiveStatusOffLines (an Array),
; which are shown full width without labels. The countdown ("Dims in") only shows while one runs; its seconds turn red at 3 s or less (LiveCountdownRedMap).
ApplyLiveStatusLines(ref, lines) {
    global LiveCountdownRedMap
    if (lines is Array) {
        if !ref.offMode {
            ref.offMode := true
            for c in [ref.lblNow, ref.lblState, ref.lblAfter, ref.lblIn, ref.t3, ref.t4, ref.pic, ref.bar] {
                c.Visible := false
            }
            ref.picShown := false
            ref.iconPath := ""
            ref.t3shown := false
            ref.bdrawn := false
            LiveCountdownRedMap[ref.t3.Hwnd] := false
            ref.t1.Move(ref.ix, , ref.fullW)
            ref.t2.Move(ref.ix, , ref.fullW)
        }
        SetLiveText(ref.t1, lines[1], false)
        SetLiveText(ref.t2, lines[2], false)
        return
    }
    if ref.offMode {
        ref.offMode := false
        for c in [ref.lblNow, ref.lblState, ref.lblAfter, ref.t4, ref.bar] {
            c.Visible := true
        }
        ref.t1.Move(ref.lvx, , ref.lvW)
        ref.t2.Move(ref.lvx, , ref.lvW)
    }
    ; [live-icon] icon of the app named in Now (the text shifts right to make room); hidden when there is none
    hIcon := (lines.icon != "") ? GetExeIconHandle(lines.icon) : 0
    if hIcon {
        if (ref.iconPath != lines.icon) {
            SendMessage(0x172, 1, hIcon, ref.pic)    ; STM_SETIMAGE, IMAGE_ICON (does not take ownership: the icon stays in the cache)
            ref.iconPath := lines.icon
        }
        if !ref.picShown {
            ref.t1.Move(ref.lvx + ref.iconW, , ref.lvW - ref.iconW)
            ref.pic.Visible := true
            ref.picShown := true
        }
    } else if ref.picShown {
        ref.pic.Visible := false
        ref.picShown := false
        ref.iconPath := ""
        ref.t1.Move(ref.lvx, , ref.lvW)
    }
    SetLiveText(ref.t1, lines.now)
    SetLiveText(ref.t2, lines.state)
    SetLiveText(ref.t4, lines.after)
    if (lines.countdown >= 0) {
        LiveCountdownRedMap[ref.t3.Hwnd] := (lines.countdown <= 3)    ; set before the text changes, so the repaint already uses the right colour
        numTxt := lines.countdown " s"
        if (ref.t3.Text != numTxt) {
            ref.t3.Text := numTxt
        }
        if !ref.t3shown {
            ref.lblIn.Visible := true
            ref.t3.Visible := true
            ref.t3shown := true
        }
    } else if ref.t3shown {
        LiveCountdownRedMap[ref.t3.Hwnd] := false
        ref.lblIn.Visible := false
        ref.t3.Visible := false
        ref.t3shown := false
    }
    ApplyLiveBar(ref, lines)
}

; [live-bar] Takes the newest numbers for the bar. LiveBarTick (every ~16 ms) does the drawing and extrapolates between updates,
; so the bar stays smooth however often the Live Status text refreshes.
; Colour: red at 3 s or less (same rule as the number), amber while a gentle dim is under way, otherwise the accent colour.
ApplyLiveBar(ref, lines) {
    global ThemeAccentRgb
    if (lines.countdown >= 0 && lines.frac >= 0 && lines.total > 0) {
        ref.bf0 := lines.frac
        ref.bt0 := A_TickCount
        ref.bsec := lines.total
        if (ref.bhold && !lines.held) {
            ref.bcatch := true    ; [live-hold] the hold just ended: ease down the last fraction of a second instead of snapping
        }
        ref.bhold := lines.held
    } else {
        ref.bf0 := -1
        ref.bhold := false
    }
    if (lines.countdown >= 0 && lines.countdown <= 3) {
        ref.bcolTgt := 0xFF4D4F
    } else if (lines.state = "Gentle") {
        ref.bcolTgt := 0xF59E0B
    } else {
        ref.bcolTgt := ThemeAccentRgb
    }
}

; Colour of the empty part of the bar: a soft step away from the window background
LiveBarTrackRgb() {
    global UI_Dark_Mode
    return MixRgb(PaintBgRgb(), UI_Dark_Mode ? 0xFFFFFF : 0x000000, 0.15)
}

; Runs the bar timer only while a Live Status box can be seen (called from SyncLiveStatusBoxes / StopLiveStatusTimer)
LiveBarTimer(on) {
    static running := false
    on := !!on
    if (on = running) {
        return
    }
    running := on
    SetTimer(LiveBarTick, on ? 16 : 0)
}

LiveBarTick() {
    static last := 0
    global SettingsGui, SettingsTabsCtrl, LiveStatusRefs, LiveStatusFast
    if !IsObject(SettingsGui) {
        return
    }
    if !LiveStatusFast {
        for ref in LiveStatusRefs {
            ref.bdrawn := false    ; repaint from scratch when the box is visible again
        }
        last := 0
        return
    }
    if IsWindowDragActive() {
        last := 0
        return
    }
    curTab := 0
    try curTab := SettingsTabsCtrl.Value
    now := A_TickCount
    dt := last ? Min(100, now - last) : 16
    last := now
    for ref in LiveStatusRefs {
        if (ref.tab != curTab) {
            ref.bdrawn := false
            continue
        }
        if ref.offMode {
            continue
        }
        try LiveBarStep(ref, now, dt)
    }
}

; One frame for one bar: where the fill should be right now, eased towards it, plus the eased colour. Draws only when something changed.
LiveBarStep(ref, now, dt) {
    tgt := 0.0
    if (ref.bf0 >= 0 && ref.bsec > 0) {
        tgt := ref.bhold ? ref.bf0 : Max(0.0, ref.bf0 - (now - ref.bt0) / 1000 / ref.bsec)    ; [live-hold] no extrapolated drain while input is recent
    }
    shown := ref.bshow
    if (shown < tgt || shown - tgt > 0.04 || ref.bcatch) {    ; a refill (activity) or a sudden drop: ease; the normal slow drain follows the clock exactly
        shown += (tgt - shown) * (1 - Exp(-dt / 70))
        if (Abs(tgt - shown) < 0.0005) {
            shown := tgt
            ref.bcatch := false
        }
    } else {
        shown := tgt
    }
    col := ref.bcol
    if (col != ref.bcolTgt) {
        nxt := MixRgb(col, ref.bcolTgt, 1 - Exp(-dt / 80))
        col := (nxt = col) ? ref.bcolTgt : nxt
    }
    track := LiveBarTrackRgb()
    if (ref.bdrawn && Abs(shown - ref.bshow) * (ref.bpw ? ref.bpw : 300) < 0.2 && col = ref.bcol && track = ref.btrack && now - ref.blast < 250) {
        return
    }
    ref.bshow := shown
    ref.bcol := col
    ref.btrack := track
    ref.bdrawn := true
    ref.blast := now
    LiveBarDraw(ref)
}

; Paints the bar into the control's own DC from an off-screen bitmap in one blit (no flicker, nothing to erase).
; GDI+ gives smooth pill ends and sub-pixel fill width; without GDI+ it falls back to plain rectangles.
LiveBarDraw(ref) {
    hwnd := ref.bar.Hwnd
    if !ref.bpw {
        rc := Buffer(16, 0)
        DllCall("GetClientRect", "Ptr", hwnd, "Ptr", rc)
        ref.bpw := NumGet(rc, 8, "Int")
        ref.bph := NumGet(rc, 12, "Int")
    }
    w := ref.bpw
    h := ref.bph
    if (w < 4 || h < 2) {
        return
    }
    hdc := DllCall("GetDC", "Ptr", hwnd, "Ptr")
    if !hdc {
        return
    }
    hMem := DllCall("CreateCompatibleDC", "Ptr", hdc, "Ptr")
    hBmp := DllCall("CreateCompatibleBitmap", "Ptr", hdc, "Int", w, "Int", h, "Ptr")
    old := DllCall("SelectObject", "Ptr", hMem, "Ptr", hBmp, "Ptr")
    bg := PaintBgRgb()
    fillW := w * ref.bshow
    if LiveBarGdip() {
        gfx := 0
        DllCall("gdiplus\GdipCreateFromHDC", "Ptr", hMem, "Ptr*", &gfx)
        if gfx {
            DllCall("gdiplus\GdipSetSmoothingMode", "Ptr", gfx, "Int", 4)    ; anti-aliased
            DllCall("gdiplus\GdipGraphicsClear", "Ptr", gfx, "UInt", 0xFF000000 | bg)
            LiveBarPill(gfx, w, h, 0xFF000000 | ref.btrack)
            if (fillW >= 1) {
                LiveBarPill(gfx, fillW, h, 0xFF000000 | ref.bcol)
            }
            DllCall("gdiplus\GdipDeleteGraphics", "Ptr", gfx)
        }
    } else {
        rc := Buffer(16, 0)
        for part in [[0, w, bg], [0, w, ref.btrack], [0, Round(fillW), ref.bcol]] {
            NumPut("Int", part[1], "Int", 0, "Int", part[2], "Int", h, rc)
            br := DllCall("CreateSolidBrush", "UInt", RgbToBgr(part[3]), "Ptr")
            DllCall("FillRect", "Ptr", hMem, "Ptr", rc, "Ptr", br)
            DllCall("DeleteObject", "Ptr", br)
        }
    }
    DllCall("BitBlt", "Ptr", hdc, "Int", 0, "Int", 0, "Int", w, "Int", h, "Ptr", hMem, "Int", 0, "Int", 0, "UInt", 0x00CC0020)    ; SRCCOPY
    DllCall("SelectObject", "Ptr", hMem, "Ptr", old)
    DllCall("DeleteObject", "Ptr", hBmp)
    DllCall("DeleteDC", "Ptr", hMem)
    DllCall("ReleaseDC", "Ptr", hwnd, "Ptr", hdc)
}

; A pill (rounded on both ends, as high as it is) of the given width at the left edge
LiveBarPill(gfx, w, h, argb) {
    br := 0
    DllCall("gdiplus\GdipCreateSolidFill", "UInt", argb, "Ptr*", &br)
    if !br {
        return
    }
    if (w <= h) {
        DllCall("gdiplus\GdipFillEllipse", "Ptr", gfx, "Ptr", br, "Float", 0, "Float", 0, "Float", w, "Float", h)
    } else {
        path := 0
        DllCall("gdiplus\GdipCreatePath", "Int", 0, "Ptr*", &path)
        DllCall("gdiplus\GdipAddPathArc", "Ptr", path, "Float", 0, "Float", 0, "Float", h, "Float", h, "Float", 90, "Float", 180)
        DllCall("gdiplus\GdipAddPathArc", "Ptr", path, "Float", w - h, "Float", 0, "Float", h, "Float", h, "Float", 270, "Float", 180)
        DllCall("gdiplus\GdipClosePathFigure", "Ptr", path)
        DllCall("gdiplus\GdipFillPath", "Ptr", gfx, "Ptr", br, "Ptr", path)
        DllCall("gdiplus\GdipDeletePath", "Ptr", path)
    }
    DllCall("gdiplus\GdipDeleteBrush", "Ptr", br)
}

; Starts GDI+ once for the bar (own token, kept for the life of the script); False when it cannot start
LiveBarGdip() {
    static token := 0, tried := false
    if !tried {
        tried := true
        DllCall("LoadLibrary", "Str", "gdiplus")
        si := Buffer(24, 0)
        NumPut("UInt", 1, si, 0)
        if (DllCall("gdiplus\GdiplusStartup", "Ptr*", &token, "Ptr", si, "Ptr", 0) != 0) {
            token := 0
        }
    }
    return token != 0
}
; [live-icon] Full path of the exe behind a foreground-window snapshot ("" when Windows will not tell, e.g. some elevated apps)
GetSnapExePath(snap) {
    static pathCache := Map()    ; window + process id -> exe path, so Windows is not asked again every second
    key := snap.hwnd "|" snap.pid
    if pathCache.Has(key) {
        return pathCache[key]
    }
    path := ""
    try path := WinGetProcessPath("ahk_id " snap.hwnd)
    if (path = "") {
        try path := ProcessGetPath(snap.pid)
    }
    if (path != "") {
        if (pathCache.Count > 128) {
            pathCache := Map()
        }
        pathCache[key] := path
    }
    return path
}

; [live-icon] Small icon handle for an exe, cached per path (the handles live as long as the script, one per app ever shown)
GetExeIconHandle(path) {
    static cache := Map()
    if (path = "") {
        return 0
    }
    if cache.Has(path) {
        return cache[path]
    }
    hSmall := 0
    try {
        hLarge := 0
        DllCall("shell32\ExtractIconExW", "Str", path, "Int", 0, "Ptr*", &hLarge, "Ptr*", &hSmall, "UInt", 1, "UInt")
        if hLarge {
            DllCall("DestroyIcon", "Ptr", hLarge)
        }
    }
    if !hSmall {    ; no icon resource in the exe: ask the shell (gives the generic app icon)
        try {
            sfi := Buffer(A_PtrSize + 8 + 520 + 160 + 8, 0)
            DllCall("shell32\SHGetFileInfoW", "Str", path, "UInt", 0, "Ptr", sfi, "UInt", sfi.Size, "UInt", 0x101, "UPtr")    ; SHGFI_ICON | SHGFI_SMALLICON
            hSmall := NumGet(sfi, 0, "Ptr")
        }
    }
    if hSmall {
        cache[path] := hSmall
    }
    return hSmall
}

; True when at least one detected monitor has "Auto dim when idle" turned on
AnyMonitorAutoEnabled() {
    global Primary_Auto_Enabled
    if Primary_Auto_Enabled {
        return true
    }
    priIdx := MonitorGetPrimary()
    Loop GetDetectedMonitorCount() {
        if (A_Index != priIdx && GetExtraMonSetting(A_Index, "Auto")) {
            return true
        }
    }
    return false
}

; What the Live Status boxes show while it is switched off
LiveStatusOffLines() {
    return ["Live Status is off", "Turn on auto dim on a monitor to use it (saves CPU)."]
}

; [live-fast] The Live Status timer runs fast only while it can be seen. Hidden / minimized it just re-checks visibility once a
; second; on a tab without a Live Status box it re-checks every 250 ms (so a switch to a Monitor tab is picked up quickly).
StartLiveStatusTimer() {
    global LiveStatusPeriodMs, LIVE_STATUS_FAST_MS
    LiveStatusPeriodMs := LIVE_STATUS_FAST_MS
    SetTimer(SyncLiveStatusBoxes, LIVE_STATUS_FAST_MS)
}

StopLiveStatusTimer() {
    global LiveStatusPeriodMs, LiveStatusFast
    SetTimer(SyncLiveStatusBoxes, 0)
    LiveStatusPeriodMs := 0
    LiveStatusFast := false
    LiveBarTimer(false)
}

; [live-instant] Keeps the cache of the Live Status boxes on the OTHER tabs fresh (about once a second), so a tab switch can fill its box at once.
LiveStatusWarm(curTab) {
    static last := 0
    global LiveStatusRefs
    now := A_TickCount
    if (now - last < 1000) {
        return
    }
    last := now
    if !AnyMonitorAutoEnabled() {
        return
    }
    for ref in LiveStatusRefs {
        if (ref.tab = curTab) {
            continue
        }
        try {
            p := GetLiveStatusParts(ref.mon, ref.primary)
            if (IsObject(p) && p.icon != "") {
                GetExeIconHandle(p.icon)    ; first-time icon extraction happens here, not during a tab switch
            }
        }
    }
}

; [live-instant] Called right after a tab switch: fills the Live Status box of the new tab from the cached text (cheap, no scans),
; draws its bar once and starts the bar timer, so the line is there immediately instead of after the next timer tick.
LiveStatusApplyNow() {
    global SettingsGui, SettingsTabsCtrl, LiveStatusRefs, LiveStatusFast, LiveNoFade
    try {
        if (!IsObject(SettingsGui) || !IsObject(SettingsTabsCtrl) || LiveStatusRefs.Length = 0) {
            return
        }
        curTab := SettingsTabsCtrl.Value
        mine := []
        for ref in LiveStatusRefs {
            if (ref.tab = curTab) {
                mine.Push(ref)
            }
        }
        if (mine.Length = 0) {
            return
        }
        LiveStatusFast := true
        LiveBarTimer(true)
        LiveNoFade := true
        try {
            if !AnyMonitorAutoEnabled() {
                off := LiveStatusOffLines()
                for ref in mine {
                    try ApplyLiveStatusLines(ref, off)
                }
            } else {
                for ref in mine {
                    lines := GetLiveStatusParts(ref.mon, ref.primary, true)
                    if !IsObject(lines) {
                        lines := GetLiveStatusParts(ref.mon, ref.primary)    ; nothing cached yet: work it out once, right now
                    }
                    if IsObject(lines) {
                        try ApplyLiveStatusLines(ref, lines)
                        if !ref.offMode {
                            ref.bdrawn := false
                            try LiveBarStep(ref, A_TickCount, 16)
                        }
                    }
                }
            }
        } finally {
            LiveNoFade := false
        }
    }
}

SyncLiveStatusBoxes(*) {
    if IsWindowDragActive() {    ; [smooth-1]
        return
    }
    if TabGlideActive() {    ; [glide-smooth] the tab pill is gliding: skip this tick
        return
    }
    global SettingsGui, SettingsTabsCtrl, LiveStatusRefs, LiveStatusFast, LiveStatusPeriodMs
    global LIVE_STATUS_FAST_MS, LIVE_STATUS_TAB_MS, LIVE_STATUS_IDLE_MS, LIVE_STATUS_BG_MS
    if (!IsObject(SettingsGui) || LiveStatusRefs.Length = 0) {
        StopLiveStatusTimer()
        return
    }
    ; Settings minimized or hidden: nothing is visible, so skip all work
    visible := true
    try {
        if (WinGetMinMax("ahk_id " SettingsGui.Hwnd) = -1 || !DllCall("IsWindowVisible", "Ptr", SettingsGui.Hwnd, "Int")) {
            visible := false
        }
    }
    curTab := 0
    try curTab := SettingsTabsCtrl.Value
    onLiveTab := false
    if visible {
        for ref in LiveStatusRefs {
            if (ref.tab = curTab) {
                onLiveTab := true
                break
            }
        }
    }
    LiveStatusFast := (visible && onLiveTab)
    LiveBarTimer(LiveStatusFast)
    wantMs := !visible ? LIVE_STATUS_IDLE_MS : (onLiveTab ? (WinActive("ahk_id " SettingsGui.Hwnd) ? LIVE_STATUS_FAST_MS : LIVE_STATUS_BG_MS) : LIVE_STATUS_TAB_MS)
    if (wantMs != LiveStatusPeriodMs) {
        LiveStatusPeriodMs := wantMs
        SetTimer(SyncLiveStatusBoxes, wantMs)
    }
    if visible {
        LiveStatusWarm(curTab)    ; [live-instant]
    }
    if (!visible || !onLiveTab) {
        return
    }
      if !AnyMonitorAutoEnabled() {
        off := LiveStatusOffLines()
        for ref in LiveStatusRefs {
            if (ref.tab = curTab)
                try ApplyLiveStatusLines(ref, off)
        }
        return
    }
    curTab := 0
    try curTab := SettingsTabsCtrl.Value
    for ref in LiveStatusRefs {
        if (ref.tab != curTab) {
            continue
        }
        try {
            lines := GetLiveStatusParts(ref.mon, ref.primary)
            ApplyLiveStatusLines(ref, lines)
        }
    }
}

; ------------------------------------------------------------------------------
; Moved out of OLED_Engine.ahk unchanged: settings-window code for this module
; ------------------------------------------------------------------------------
GentleTip(monLabel) {
    return "Gentle: a few seconds before " monLabel " dims fully, the screen drops partway as a heads-up. Move the mouse and it comes straight back, so nothing is lost. Works with Auto dim, so it is only available while Auto dim is on."
}

; Moved out of OLED_Engine.ahk unchanged: GetExtraMonitorIndices, GetExtraMonTrayLabel
; Monitor numbers of every connected monitor except the primary one (2, 3, 4... on a normal setup)
GetExtraMonitorIndices() {
    out := []
    priIdx := MonitorGetPrimary()
    Loop GetDetectedMonitorCount() {
        if (A_Index != priIdx) {
            out.Push(A_Index)
        }
    }
    return out
}

; "Dim / Blackout Monitor 3 (PgDn)": the tray row for one extra monitor, with that monitor's hotkey when it has one
GetExtraMonTrayLabel(monIdx) {
    hkDisp := ""
    try hkDisp := FormatHotkeyForDisplay(GetMonitorHotkeyVar(monIdx))
    return (hkDisp != "") ? ("Dim / Blackout Monitor " monIdx " (" hkDisp ")") : ("Dim / Blackout Monitor " monIdx)
}
; [hint-fade] Shows / hides a small muted note with a quick fade (OnCtlColor reads LiveFadeMap). It repaints only when the
; state actually changes, so dragging a slider does not keep redrawing the note, and it runs at once instead of on a timer.
FadeHint(ctrl, show, animate := false) {    ; instant: a timer fade lags while the slider is held
    global LiveFadeMap, LiveMutedMap
    static jobs := Map(), running := false
    hwnd := ctrl.Hwnd
    target := show ? 1.0 : 0.0
    LiveMutedMap[hwnd] := true
    if (!animate || !LiveFadeMap.Has(hwnd)) {    ; while the tab is built: set at once
        LiveFadeMap[hwnd] := target
        if jobs.Has(hwnd) {
            jobs.Delete(hwnd)
        }
        DllCall("RedrawWindow", "Ptr", hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x0105)
        return
    }
    if (LiveFadeMap[hwnd] = target && !jobs.Has(hwnd)) {
        return
    }
    jobs[hwnd] := target
    if !running {    ; [no-stutter] a timer steps the fade, so slider drags are never blocked
        running := true
        SetTimer(Step, 15)
    }

    Step() {
        done := []
        for h, goal in jobs {
            now := LiveFadeMap[h]
            now := (goal > now) ? Min(goal, now + 0.2) : Max(goal, now - 0.2)
            LiveFadeMap[h] := now
            DllCall("RedrawWindow", "Ptr", h, "Ptr", 0, "Ptr", 0, "UInt", 0x0105)
            if (now = goal || !DllCall("IsWindow", "Ptr", h)) {
                done.Push(h)
            }
        }
        for h in done {
            jobs.Delete(h)
        }
        if !jobs.Count {
            running := false
            SetTimer(Step, 0)
        }
    }
}

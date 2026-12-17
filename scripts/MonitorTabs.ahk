; ==============================================================================
; MonitorTabs.ahk  -  Settings window: the Monitor 2+ tab layout
;
; Part of OLED Engine. Included by OLED_Engine.ahk (see its "FEATURE MODULES" block);
; do not run this file on its own. The code below was moved out of OLED_Engine.ahk unchanged.
;
; Functions (4):
;   BuildExtraMonitorTab, ForEachSetVisible, RefreshExtraHdrSwitchVisuals, MakeExtraMonitorHdrClickCallback
; ==============================================================================

; GUI -> logic: Monitor 2+ tabs. Same logic files as Monitor 1: IdleEngine.ahk, DimLevels.ahk, MonitorOverlays.ahk, HdrControl.ahk, Wake.ahk
BuildExtraMonitorTab(g, tabs, tabIdx, mIdx, darkMode) {
    global SettingsLayout
    lay := SettingsLayout
    tabs.UseTab(tabIdx)
    mHdr := GetMonitorHdrInfo(mIdx)
    monLabel := "Monitor " mIdx

    tipDesktopSec  := "Idle delay (in seconds) before dimming or blacking out when on the Windows Desktop, browsing, or using regular apps."
    tipNormGameSec := "Idle delay (in seconds) before dimming or blacking out while playing a standard fullscreen or borderless game."
    tipCompGameSec := "Idle delay (in seconds) before dimming or blacking out while a game in your Competitive Games list is running."
    tipPausedSec   := "Idle delay (in seconds) before dimming or blacking out when a video player (MPC-HC, Stremio, VLC, mpv, etc.) is paused."
    tipDimLevel    := "Controls screen darkness when idle: 0% turns dimming off, while 100% is pure black (#000000) pixel-off blackout."
    tipBlackoutChk := "Quick toggle that sets Dim Level to 100% pure black (#000000) blackout when checked."
    tipFadeSpeed   := "Controls how smoothly the screen fades in and out (in milliseconds). Set to 0 ms for an instant switch."

    autoInit     := GetExtraMonSetting(mIdx, "Auto")
    hdrSdrInit   := mHdr.supported && GetExtraMonSetting(mIdx, "HdrSdrMode")
    compSdrInit  := mHdr.supported && GetExtraMonSetting(mIdx, "CompAutoSdr")
    sdrDeskInit  := GetExtraMonSetting(mIdx, "SdrDesk")
    sdrNormInit  := GetExtraMonSetting(mIdx, "SdrNorm")
    sdrCompInit  := GetExtraMonSetting(mIdx, "SdrComp")
    sdrPauseInit := GetExtraMonSetting(mIdx, "SdrPause")
    hdrDeskInit  := GetExtraMonSetting(mIdx, "HdrDesk")
    hdrNormInit  := GetExtraMonSetting(mIdx, "HdrNorm")
    hdrCompInit  := GetExtraMonSetting(mIdx, "HdrComp")
    hdrPauseInit := GetExtraMonSetting(mIdx, "HdrPause")
    dimPctInit   := GetExtraMonSetting(mIdx, "DimPercent")
    hdrDimInit   := GetExtraMonSetting(mIdx, "HdrDimPercent")
    fadeMsInit   := GetExtraMonSetting(mIdx, "FadeMs")

         chkAuto := g.AddCheckbox("x" lay.bx " y46 w" (lay.bw - 8 - 296) " Checked" autoInit, "Auto dim " monLabel " when idle   (off = manual only)")
    StyleControlTheme(chkAuto, darkMode)
    chkAuto.SetFont("s9.5 bold " (darkMode ? "cFFFFFF" : "c000000"), "Segoe UI")
    RegisterTip(chkAuto, "Master toggle for automatic idle dimming on " monLabel ". When OFF, only manual dim / blackout (hotkey or tray) works and the Dim Level below still applies to it.")
    ddlWake := AddWakeDropdown(g, lay, darkMode, mIdx, monLabel)
    chkWakeAll := AddWakeAllCheckbox(g, lay, darkMode)

    boxHdrMode := AddSectionBox(g, lay.bx, 72, lay.bw, 84, "HDR && Display Mode", darkMode)
    chkHdrSdr := g.AddCheckbox("x" lay.ix " y94 w" lay.colW " Checked" hdrSdrInit, "Separate HDR/SDR profiles")
    StyleControlTheme(chkHdrSdr, darkMode)
    RegisterTip(chkHdrSdr, mHdr.supported ? ("Uses separate idle delays and dim levels on " monLabel " depending on whether HDR is ON or OFF.") : (monLabel " does not support HDR."))

    chkCompSdr := g.AddCheckbox("x" lay.c2x " y94 w" lay.colW " Checked" compSdrInit, "Auto-SDR in competitive games")
    StyleControlTheme(chkCompSdr, darkMode)
    RegisterTip(chkCompSdr, mHdr.supported ? ("Automatically switches " monLabel " from HDR to SDR when a competitive game launches.") : (monLabel " does not support HDR."))

    swMon := CreateSdrHdrSwitch(g, lay.ix, 122, 98, 24, mIdx, mHdr.supported, mHdr.enabled, true)
    EnsureHdrSwitchEntry(swMon).masterChk := chkAuto
    RegisterTip(swMon, mHdr.supported ? ("Click to toggle between SDR and HDR for " monLabel ".") : (monLabel " does not support HDR."))

    statusStr := mHdr.supported ? (monLabel " output is " (mHdr.enabled ? "HDR" : "SDR")) : (monLabel " does not support HDR")
    txtMonHdr := g.AddText("x" (lay.ix + 106) " y126 w" (lay.iw - 106) " +0x100", statusStr)
    StyleControlTheme(txtMonHdr, darkMode, true)
    RegisterTip(txtMonHdr, GetMonitorHoverInfo(mIdx))
    BindSdrHdrStatusCtrl(swMon, txtMonHdr)

    if mHdr.supported {
        swMon.OnEvent("Click", MakeExtraMonitorHdrClickCallback(mIdx, swMon, txtMonHdr))
    } else {
        chkHdrSdr.Enabled := false
        chkCompSdr.Enabled := false
        txtMonHdr.Enabled := false
    }

    boxTimers := AddSectionBox(g, lay.bx, 164, lay.bw, 92, hdrSdrInit ? "SDR Idle Delay  (0 = Disabled)" : "Idle Delay  (0 = Disabled)", darkMode)
    t1 := g.AddText("x" lay.ix " y188 w" lay.lblW " +0x100", "Desktop (s)")
    edtSdrDesk := g.AddEdit("x" lay.e1 " y185 w" lay.edW " Number")
    udSdrDesk := g.AddUpDown("+0x80 Range0-3600", sdrDeskInit)
    RegisterTip(t1, tipDesktopSec " Set to 0 to disable.")
    RegisterTip(edtSdrDesk, tipDesktopSec " Set to 0 to disable.")

    t2 := g.AddText("x" lay.c2x " y188 w" lay.lblW " +0x100", "Standard Game (s)")
    edtSdrNorm := g.AddEdit("x" lay.e2 " y185 w" lay.edW " Number")
    udSdrNorm := g.AddUpDown("+0x80 Range0-3600", sdrNormInit)
    RegisterTip(t2, tipNormGameSec " Set to 0 to disable.")
    RegisterTip(edtSdrNorm, tipNormGameSec " Set to 0 to disable.")

    t3 := g.AddText("x" lay.ix " y218 w" lay.lblW " +0x100", "Competitive Game (s)")
    edtSdrComp := g.AddEdit("x" lay.e1 " y215 w" lay.edW " Number")
    udSdrComp := g.AddUpDown("+0x80 Range0-3600", sdrCompInit)
    RegisterTip(t3, tipCompGameSec " Set to 0 to disable.")
    RegisterTip(edtSdrComp, tipCompGameSec " Set to 0 to disable.")

    t4 := g.AddText("x" lay.c2x " y218 w" lay.lblW " +0x100", "Paused Video (s)")
    edtSdrPause := g.AddEdit("x" lay.e2 " y215 w" lay.edW " Number")
    udSdrPause := g.AddUpDown("+0x80 Range0-3600", sdrPauseInit)
    RegisterTip(t4, tipPausedSec " Set to 0 to disable.")
    RegisterTip(edtSdrPause, tipPausedSec " Set to 0 to disable.")

    boxHdr := AddSectionBox(g, lay.bx, 264, lay.bw, 92, "HDR Idle Delay  (0 = Disabled)", darkMode)
    t5 := g.AddText("x" lay.ix " y288 w" lay.lblW " +0x100", "Desktop (s)")
    edtHdrDesk := g.AddEdit("x" lay.e1 " y285 w" lay.edW " Number")
    udHdrDesk := g.AddUpDown("+0x80 Range0-3600", hdrDeskInit)
    RegisterTip(t5, tipDesktopSec " Set to 0 to disable.")
    RegisterTip(edtHdrDesk, tipDesktopSec " Set to 0 to disable.")

    t6 := g.AddText("x" lay.c2x " y288 w" lay.lblW " +0x100", "Standard Game (s)")
    edtHdrNorm := g.AddEdit("x" lay.e2 " y285 w" lay.edW " Number")
    udHdrNorm := g.AddUpDown("+0x80 Range0-3600", hdrNormInit)
    RegisterTip(t6, tipNormGameSec " Set to 0 to disable.")
    RegisterTip(edtHdrNorm, tipNormGameSec " Set to 0 to disable.")

    t7 := g.AddText("x" lay.ix " y318 w" lay.lblW " +0x100", "Competitive Game (s)")
    edtHdrComp := g.AddEdit("x" lay.e1 " y315 w" lay.edW " Number")
    udHdrComp := g.AddUpDown("+0x80 Range0-3600", hdrCompInit)
    RegisterTip(t7, tipCompGameSec " Set to 0 to disable.")
    RegisterTip(edtHdrComp, tipCompGameSec " Set to 0 to disable.")

    t8 := g.AddText("x" lay.c2x " y318 w" lay.lblW " +0x100", "Paused Video (s)")
    edtHdrPause := g.AddEdit("x" lay.e2 " y315 w" lay.edW " Number")
    udHdrPause := g.AddUpDown("+0x80 Range0-3600", hdrPauseInit)
    RegisterTip(t8, tipPausedSec " Set to 0 to disable.")
    RegisterTip(edtHdrPause, tipPausedSec " Set to 0 to disable.")

    boxDim := AddSectionBox(g, lay.bx, 364, lay.bw, 166, "Dim Level && Fade Speed  (0% = Disabled)", darkMode)
    div1 := g.AddText("x" lay.ix " y446 w" lay.iw " h2 0x10")
    div2 := g.AddText("x" lay.ix " y480 w" lay.iw " h2 0x10")
    t9 := g.AddText("x" lay.ix " y390 w" lay.dLblW " +0x100", hdrSdrInit ? "SDR Dim Level" : "Dim Level")
    sldDark := g.AddSlider("x" lay.dSldX " y388 w" lay.dSldW " NoTicks ToolTip +AltSubmit Range0-100", dimPctInit)
    txtDark := g.AddText("x" lay.dPctX " y390 w44 +0x100", dimPctInit "%")
    chkBlk  := g.AddCheckbox("x" lay.dChkX " y389 w" lay.dChkW " Checked" (dimPctInit = 100), "Blackout")
    RegisterTip(t9, tipDimLevel)
    RegisterTip(sldDark, tipDimLevel)
    RegisterTip(chkBlk, tipBlackoutChk)

    t10 := g.AddText("x" lay.ix " y422 w" lay.dLblW " +0x100", "HDR Dim Level")
    sldHdrDark := g.AddSlider("x" lay.dSldX " y420 w" lay.dSldW " NoTicks ToolTip +AltSubmit Range0-100", hdrDimInit)
    txtHdrDark := g.AddText("x" lay.dPctX " y422 w44 +0x100", hdrDimInit "%")
    chkHdrBlk  := g.AddCheckbox("x" lay.dChkX " y421 w" lay.dChkW " Checked" (hdrDimInit = 100), "Blackout")
    RegisterTip(t10, tipDimLevel)
    RegisterTip(sldHdrDark, tipDimLevel)
    RegisterTip(chkHdrBlk, tipBlackoutChk)

    t11 := g.AddText("x" lay.ix " y454 w" lay.dLblW " +0x100", "Fade Speed")
    sldFade := g.AddSlider("x" lay.dSldX " y452 w" lay.dSldW " NoTicks ToolTip +AltSubmit Range0-2000", fadeMsInit)
    txtFade := g.AddText("x" lay.dPctX " y454 w52 +0x100", fadeMsInit " ms")
    RegisterTip(t11, tipFadeSpeed)
    RegisterTip(sldFade, tipFadeSpeed)
    chkGentle := g.AddCheckbox("x" (lay.dChkX + 2) " y453 w" (lay.dChkW + 8) " Checked" GetGentleDim(mIdx), "Gentle dim")
    RegisterTip(chkGentle, GentleTip(monLabel))

    btnTest := g.AddButton("x" lay.ix " y490 w132 h26", "Test Dim (3s)")
    RegisterTip(btnTest, "Previews " monLabel "'s current Dim Level and Fade Speed for 3 seconds.")
    btnTest.OnEvent("Click", (*) => PreviewSingleExtraMonitor(mIdx, sldDark.Value, sldHdrDark.Value, sldFade.Value, mHdr.supported && !!chkHdrSdr.Value))

    btnReset := g.AddButton("x" (lay.ir - lay.rstW) " y490 w" lay.rstW " h26", "Reset Defaults")
    RegisterTip(btnReset, "Restores " monLabel " delays, dim levels, fade speed, and HDR options to their default values.")
    AddLiveStatusBox(g, darkMode, mIdx, false, tabIdx)

    prevSdrVal := (dimPctInit < 100) ? dimPctInit : 73
    prevHdrVal := (hdrDimInit < 100) ? hdrDimInit : 73

    sldDark.OnEvent("Change", (*) => (
        txtDark.Text := sldDark.Value "%",
        chkBlk.Value := (sldDark.Value = 100) ? 1 : 0,
        (sldDark.Value < 100) ? (prevSdrVal := sldDark.Value) : 0,
        SliderRedrawNoErase(sldDark),
        MarkSettingsDirty()
    ))
    chkBlk.OnEvent("Click", (*) => (
        newVal := chkBlk.Value ? 100 : prevSdrVal,
        sldDark.Value := newVal,
        txtDark.Text := newVal "%",
        SliderRedrawNoErase(sldDark),
        MarkSettingsDirty()
    ))

    sldHdrDark.OnEvent("Change", (*) => (
        txtHdrDark.Text := sldHdrDark.Value "%",
        chkHdrBlk.Value := (sldHdrDark.Value = 100) ? 1 : 0,
        (sldHdrDark.Value < 100) ? (prevHdrVal := sldHdrDark.Value) : 0,
        SliderRedrawNoErase(sldHdrDark),
        MarkSettingsDirty()
    ))
    chkHdrBlk.OnEvent("Click", (*) => (
        newVal := chkHdrBlk.Value ? 100 : prevHdrVal,
        sldHdrDark.Value := newVal,
        txtHdrDark.Text := newVal "%",
        SliderRedrawNoErase(sldHdrDark),
        MarkSettingsDirty()
    ))
    sldFade.OnEvent("Change", (*) => (txtFade.Text := sldFade.Value " ms", SliderRedrawNoErase(sldFade), MarkSettingsDirty()))

    hdrOnlyCtrls := [boxHdr, t5, edtHdrDesk, udHdrDesk, t6, edtHdrNorm, udHdrNorm, t7, edtHdrComp, udHdrComp, t8, edtHdrPause, udHdrPause, t10, sldHdrDark, txtHdrDark, chkHdrBlk, div1]
    allCtrls := [
        boxHdrMode, btnReset, boxTimers,
        t1, edtSdrDesk, udSdrDesk, t2, edtSdrNorm, udSdrNorm,
        t3, edtSdrComp, udSdrComp, t4, edtSdrPause, udSdrPause,
        boxHdr, t5, edtHdrDesk, udHdrDesk, t6, edtHdrNorm, udHdrNorm,
        t7, edtHdrComp, udHdrComp, t8, edtHdrPause, udHdrPause, boxDim,
        t9, sldDark, txtDark, chkBlk, t10, sldHdrDark, txtHdrDark, chkHdrBlk,
        t11, sldFade, txtFade, btnTest, chkGentle
    ]
    if mHdr.supported {
        allCtrls.Push(chkHdrSdr)
        allCtrls.Push(chkCompSdr)
        allCtrls.Push(swMon)
        allCtrls.Push(txtMonHdr)
    }

    autoOnlyCtrls := [
        boxTimers, t1, edtSdrDesk, udSdrDesk, t2, edtSdrNorm, udSdrNorm,
        t3, edtSdrComp, udSdrComp, t4, edtSdrPause, udSdrPause,
        boxHdr, t5, edtHdrDesk, udHdrDesk, t6, edtHdrNorm, udHdrNorm,
        t7, edtHdrComp, udHdrComp, t8, edtHdrPause, udHdrPause, chkGentle
    ]

    for c in allCtrls {
        if !HdrSwitchMap.Has(c.Hwnd) {
            StyleControlTheme(c, darkMode, (c = txtMonHdr))
        }
        if (c.Type = "Edit") {
            c.OnEvent("Change", MarkSettingsDirty)
        } else if (c.Type = "CheckBox") {
            c.OnEvent("Click", MarkSettingsDirty)
        }
    }

    applyLayout(*) {
        ox := 0, oy := 0
        try {
            boxTimers.GetPos(&bx, &by)
            ox := bx - lay.bx
            oy := by - 164
        }
        DllCall("SendMessage", "Ptr", g.Hwnd, "UInt", 0x000B, "Ptr", 0, "Ptr", 0)
        sep := mHdr.supported && !!chkHdrSdr.Value
        boxTimers.Text := sep ? "SDR Idle Delay  (0 = Disabled)" : "Idle Delay  (0 = Disabled)"
        t9.Text := sep ? "SDR Dim Level" : "Dim Level"
        ForEachSetVisible(hdrOnlyCtrls, sep)
        rstX := lay.ir - lay.rstW
        if sep {
            boxDim.Move(lay.bx + ox, 364 + oy, lay.bw, 166)
            t9.Move(lay.ix + ox, 390 + oy), sldDark.Move(lay.dSldX + ox, 388 + oy, lay.dSldW, 24), txtDark.Move(lay.dPctX + ox, 390 + oy), chkBlk.Move(lay.dChkX + ox, 389 + oy)
            t10.Move(lay.ix + ox, 422 + oy), sldHdrDark.Move(lay.dSldX + ox, 420 + oy, lay.dSldW, 24), txtHdrDark.Move(lay.dPctX + ox, 422 + oy), chkHdrBlk.Move(lay.dChkX + ox, 421 + oy)
            div1.Move(lay.ix + ox, 446 + oy), t11.Move(lay.ix + ox, 454 + oy), sldFade.Move(lay.dSldX + ox, 452 + oy, lay.dSldW, 24), txtFade.Move(lay.dPctX + ox, 454 + oy), chkGentle.Move(lay.dChkX + 2 + ox, 453 + oy)
            div2.Move(lay.ix + ox, 480 + oy), btnTest.Move(lay.ix + ox, 490 + oy), btnReset.Move(rstX + ox, 490 + oy)
        } else {
            boxDim.Move(lay.bx + ox, 264 + oy, lay.bw, 134)
            t9.Move(lay.ix + ox, 290 + oy), sldDark.Move(lay.dSldX + ox, 288 + oy, lay.dSldW, 24), txtDark.Move(lay.dPctX + ox, 290 + oy), chkBlk.Move(lay.dChkX + ox, 289 + oy)
            t11.Move(lay.ix + ox, 322 + oy), sldFade.Move(lay.dSldX + ox, 320 + oy, lay.dSldW, 24), txtFade.Move(lay.dPctX + ox, 322 + oy), chkGentle.Move(lay.dChkX + 2 + ox, 321 + oy)
            div2.Move(lay.ix + ox, 348 + oy), btnTest.Move(lay.ix + ox, 358 + oy), btnReset.Move(rstX + ox, 358 + oy)
        }
        DllCall("SendMessage", "Ptr", g.Hwnd, "UInt", 0x000B, "Ptr", 1, "Ptr", 0)
        DllCall("RedrawWindow", "Ptr", g.Hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x0181)
        MarkSettingsDirty()
    }

    btnReset.OnEvent("Click", (*) => (
        chkAuto.Value := 1,
        ddlWake.Value := 1,
        chkHdrSdr.Value := 0,
        chkCompSdr.Value := 0,
        udSdrDesk.Value := 15, udSdrNorm.Value := 5, udSdrComp.Value := 5, udSdrPause.Value := 10,
        udHdrDesk.Value := 15, udHdrNorm.Value := 5, udHdrComp.Value := 5, udHdrPause.Value := 10,
        sldDark.Value := 73, txtDark.Text := "73%", chkBlk.Value := 0,
        sldHdrDark.Value := 73, txtHdrDark.Text := "73%", chkHdrBlk.Value := 0,
        sldFade.Value := 300, txtFade.Text := "300 ms", chkGentle.Value := 0,
        chkWakeAll.Value := 0, SyncWakeAllChecks(chkWakeAll),
        SetControlsEnabled(allCtrls, true),
        curInfo := GetMonitorHdrInfo(mIdx),
        UpdateSdrHdrSwitchVisual(swMon, curInfo.supported, curInfo.enabled, true),
        applyLayout(),
        SetControlsEnabled(autoOnlyCtrls, !!chkAuto.Value),
        SyncHdrSwitchMaster(swMon),
        MarkSettingsDirty()
    ))

    chkHdrSdr.OnEvent("Click", applyLayout)
    chkAuto.OnEvent("Click", (*) => (SetControlsEnabled(autoOnlyCtrls, !!chkAuto.Value), SyncHdrSwitchMaster(swMon), MarkSettingsDirty()))

    applyLayout()
    SetControlsEnabled(autoOnlyCtrls, !!autoInit)
    SyncHdrSwitchMaster(swMon)

    return {
        chkAuto: chkAuto, ddlWake: ddlWake, chkHdrSdr: chkHdrSdr, chkCompSdr: chkCompSdr,
        edtSdrDesk: edtSdrDesk, edtSdrNorm: edtSdrNorm, edtSdrComp: edtSdrComp, edtSdrPause: edtSdrPause,
        edtHdrDesk: edtHdrDesk, edtHdrNorm: edtHdrNorm, edtHdrComp: edtHdrComp, edtHdrPause: edtHdrPause,
        sldDark: sldDark, sldHdrDark: sldHdrDark, sldFade: sldFade, chkGentle: chkGentle, chkWakeAll: chkWakeAll
    }
}

ForEachSetVisible(ctrlList, vis) {
    for c in ctrlList {
        try c.Visible := vis
    }
}

RefreshExtraHdrSwitchVisuals(swList, isMasterEnabled) {
    for swCtrl in swList {
        entry := EnsureHdrSwitchEntry(swCtrl)
        if IsObject(entry) {
            UpdateSdrHdrSwitchVisual(swCtrl, entry.supported, entry.enabled, isMasterEnabled)
        }
    }
}

MakeExtraMonitorHdrClickCallback(monIdx, swCtrl, statusCtrl) {
    return (*) => ToggleMonitorHdrFromSwitch(monIdx, swCtrl, statusCtrl)
}
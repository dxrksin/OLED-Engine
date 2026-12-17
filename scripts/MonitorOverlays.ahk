; ==============================================================================
; MonitorOverlays.ahk  -  The black overlay windows: Monitor 1 and Monitors 2-5 dim / blackout, fades, manual blackout
;
; Part of OLED Engine. Included by OLED_Engine.ahk (see its "FEATURE MODULES" block);
; do not run this file on its own. The code below was moved out of OLED_Engine.ahk unchanged.
;
; Functions (13):
;   SetManualBlackout, StartPrimaryOverlayFade, StepPrimaryOverlayFade, ApplyPrimaryOverlayAlpha,
;   PositionPrimaryOverlay, StartExtraFade, ExtraEntryAlpha, StepExtraFade, FinishExtraFade,
;   ApplyExtraDimmerScaledAlphas, ExtraOverlayFailsafe, EnsureExtraDimmerGuis, DestroyExtraDimmerGuis
; Settings-window UI moved here from OLED_Engine.ahk (unchanged): PreviewPrimaryDim, EndPrimaryPreview, PreviewSingleExtraMonitor, EndExtraPreview
; ==============================================================================

SetManualBlackout(enable) {
    global isManualBlackoutOn, isManualPrimaryDimOn, isAutoPrimaryDimmed

    if enable {
        isManualBlackoutOn   := true
        isManualPrimaryDimOn := false
        isAutoPrimaryDimmed  := false
        ArmManualPrimaryWake()

        StartPrimaryOverlayFade(255)
        UpdateCursorVisibility()
        NotifyDimEvent()
        LogPrimaryDim("manual blackout (hotkey / tray)")
    } else {
        isManualBlackoutOn   := false
        isManualPrimaryDimOn := false
        isAutoPrimaryDimmed  := false
        StartPrimaryOverlayFade(0)
        UpdateCursorVisibility()
    }
    SetupTrayMenu()
}

StartPrimaryOverlayFade(alphaTarget, customFadeMs := -1) {
    global isPeekActive, peekBypass
    if (isPeekActive && !peekBypass) {    ; [peek] only Peek may touch the overlays while its key is held
        DebugLogEvent("Peek: blocked Monitor 1 overlay change (target " alphaTarget ")")
        return
    }
    global targetPrimaryAlpha, currentPrimaryAlpha, PrimaryOverlayGui, Primary_Fade_Ms
    global primaryFadeActive, primaryFadeFrom, primaryFadeStartTick, primaryFadeMs

    newTarget := Max(0, Min(255, Integer(alphaTarget)))
    fadeDuration := (customFadeMs >= 0) ? customFadeMs : Primary_Fade_Ms
    ; [wake-fast] dimming keeps the Fade Speed you set; fading back UP to clear (waking) is capped at WAKE_FADE_MS
    if (customFadeMs < 0 && newTarget < currentPrimaryAlpha) {
        fadeDuration := Min(fadeDuration, WAKE_FADE_MS)
    }

    if (fadeDuration > 0 && newTarget = targetPrimaryAlpha && (primaryFadeActive || currentPrimaryAlpha = newTarget)) {
        return
    }
    if (fadeDuration <= 0 && newTarget = currentPrimaryAlpha && !primaryFadeActive) {
        targetPrimaryAlpha := newTarget
        return
    }

   targetPrimaryAlpha := newTarget
    if (targetPrimaryAlpha > 0) {
        if (currentPrimaryAlpha = 0) {
            WinSetTransparent(0, PrimaryOverlayGui.Hwnd)
        }
        PositionPrimaryOverlay()
        SyncWakeHooks()
    }

    if (fadeDuration <= 0) {
        SetTimer(primaryFadeTimerFn, 0)
        primaryFadeActive := false
        currentPrimaryAlpha := targetPrimaryAlpha
        ApplyPrimaryOverlayAlpha()
        return
    }

    primaryFadeFrom      := currentPrimaryAlpha
    primaryFadeStartTick := A_TickCount
    primaryFadeMs        := fadeDuration
    primaryFadeActive    := true
    SetTimer(primaryFadeTimerFn, 15)
}

; Fade progress comes from the clock, not from counting timer ticks, so it stays smooth even if a tick is late
StepPrimaryOverlayFade() {
    global currentPrimaryAlpha, targetPrimaryAlpha, primaryFadeActive, primaryFadeFrom, primaryFadeStartTick, primaryFadeMs

    progress := Min(1.0, (A_TickCount - primaryFadeStartTick) / primaryFadeMs)
    eased := progress * progress * (3 - 2 * progress)
    currentPrimaryAlpha := Round(primaryFadeFrom + (targetPrimaryAlpha - primaryFadeFrom) * eased)
    if (progress >= 1.0) {
        SetTimer(primaryFadeTimerFn, 0)
        primaryFadeActive := false
        currentPrimaryAlpha := targetPrimaryAlpha
    }
    ApplyPrimaryOverlayAlpha()
}

ApplyPrimaryOverlayAlpha() {
    global currentPrimaryAlpha, targetPrimaryAlpha, PrimaryOverlayGui
    if (currentPrimaryAlpha = 0 && targetPrimaryAlpha = 0) {
        PrimaryOverlayGui.Hide()
        SyncWakeHooks()
    } else {
        WinSetTransparent(currentPrimaryAlpha, PrimaryOverlayGui.Hwnd)
    }
}

PositionPrimaryOverlay() {
    global PrimaryOverlayGui
    priIdx := MonitorGetPrimary()
    MonitorGet(priIdx, &mLeft, &mTop, &mRight, &mBottom)
    w := mRight - mLeft
    h := mBottom - mTop
    if (w > 0 && h > 0) {
        ; Click-only wake: absorb clicks/hover on the blacked-out screen instead of passing them through
        try PrimaryOverlayGui.Opt(GetWakeMode(priIdx) = 2 ? "-E0x20" : "+E0x20")
        PrimaryOverlayGui.Show("x" mLeft " y" mTop " w" w " h" h " NA")
        RaiseOverlayTopmost(PrimaryOverlayGui.Hwnd)
    }
}

; [fullscreen-fix] Show() alone does not lift an already-topmost overlay above a fullscreen game that is also topmost. Re-asserting HWND_TOPMOST
; (no activate / move / resize) runs only when a dim starts, so it costs nothing while gaming.
RaiseOverlayTopmost(hwnd) {
    DllCall("SetWindowPos", "Ptr", hwnd, "Ptr", -1, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x0053)    ; SWP_NOSIZE | SWP_NOMOVE | SWP_NOACTIVATE | SWP_SHOWWINDOW
}

StartExtraFade(alphaTarget, customFadeMs := -1, previewMonIdx := 0) {
    global isPeekActive, peekBypass
    if (isPeekActive && !peekBypass) {    ; [peek] only Peek may touch the overlays while its key is held
        DebugLogEvent("Peek: blocked extra overlay change (target " alphaTarget ")")
        return
    }
    global targetExtraAlpha, currentExtraAlpha, ExtraDimmerGuis
    global extraFadeTimerFn, extraFadeProgress

    if IsObject(extraFadeTimerFn) {
        SetTimer(extraFadeTimerFn, 0)
        extraFadeTimerFn := ""
    }

    targetExtraAlpha := Max(0, Min(255, Integer(alphaTarget)))

    if (targetExtraAlpha > 0) {
        EnsureExtraDimmerGuis(previewMonIdx)
        for entry in ExtraDimmerGuis {
            if (IsObject(entry) && !entry.removing)
                RaiseOverlayTopmost(entry.gui.Hwnd)    ; [fullscreen-fix]
        }
        SyncWakeHooks()
    }

    ; [extra-fade-fix] Every overlay now carries its OWN start alpha, end alpha, duration and start time. The old version shared one
    ; "is a fade needed" flag, one progress clock and one read-back of the window's alpha between all monitors, so a monitor whose
    ; overlay was already part-way (the Gentle pre-dim) or just created could be pinned straight to its final alpha with no fade.
    now := A_TickCount
    anyFade := false
    for entry in ExtraDimmerGuis {
        if !IsObject(entry) {
            continue
        }
        fromA := ExtraEntryAlpha(entry)
        if (targetExtraAlpha = 0 || (entry.HasProp("removing") && entry.removing)) {
            toA := 0
        } else {
            toA := (previewMonIdx = entry.monIdx) ? targetExtraAlpha : ExtraMonOverlayAlpha(entry.monIdx)
        }
        toA := Max(0, Min(255, Integer(toA)))
        fadeMs := (customFadeMs >= 0) ? customFadeMs : GetExtraMonSetting(entry.monIdx, "FadeMs")
        if (customFadeMs < 0 && toA < fromA) {    ; [wake-fast] waking is capped at WAKE_FADE_MS
            fadeMs := Min(fadeMs, WAKE_FADE_MS)
        }
        entry.fadeFromAlpha := fromA
        entry.fadeToAlpha   := toA
        entry.fadeMs        := fadeMs
        entry.fadeStart     := now
        if (fromA != toA && fadeMs > 0) {
            anyFade := true
        }
    }

    if !anyFade {
        FinishExtraFade()
        return
    }

    extraFadeProgress := 0.0
    extraFadeTimerFn  := StepExtraFade
    SetTimer(extraFadeTimerFn, 15)
    StepExtraFade()    ; first step now, so the fade starts on this very tick instead of 15 ms later
}

; The alpha an extra-monitor overlay is showing right now (tracked by this script; falls back to reading the window)
ExtraEntryAlpha(entry) {
    if (entry.HasProp("curA") && IsInteger(entry.curA)) {
        return Max(0, Min(255, Integer(entry.curA)))
    }
    curWinAlpha := ""
    try curWinAlpha := WinGetTransparent(entry.gui.Hwnd)
    if !IsInteger(curWinAlpha) {
        curWinAlpha := 0
    }
    return Max(0, Min(255, Integer(curWinAlpha)))
}

; Fade progress comes from the clock, per overlay, so each monitor fades over its own Fade Speed
StepExtraFade() {
    global currentExtraAlpha, targetExtraAlpha, extraFadeProgress, extraFadeTimerFn, ExtraDimmerGuis

    now := A_TickCount
    allDone := true
    maxA := 0
    minProgress := 1.0
    for entry in ExtraDimmerGuis {
        if (!IsObject(entry) || !entry.HasProp("fadeStart")) {
            continue
        }
        dur := entry.fadeMs
        p := (dur <= 0) ? 1.0 : Max(0.0, Min(1.0, (now - entry.fadeStart) / dur))
        if (p < 1.0) {
            allDone := false
            minProgress := Min(minProgress, p)
        }
        eased := p * p * (3 - 2 * p)
        a := Round(entry.fadeFromAlpha + ((entry.fadeToAlpha - entry.fadeFromAlpha) * eased))
        a := Max(0, Min(255, a))
        if (!entry.HasProp("curA") || a != entry.curA) {
            try WinSetTransparent(a, entry.gui.Hwnd)
            entry.curA := a
        }
        maxA := Max(maxA, a)
    }
    extraFadeProgress := minProgress
    currentExtraAlpha := maxA

    if allDone {
        if IsObject(extraFadeTimerFn) {
            SetTimer(extraFadeTimerFn, 0)
            extraFadeTimerFn := ""
        }
        FinishExtraFade()
    }
}

FinishExtraFade() {
    global currentExtraAlpha, targetExtraAlpha, ExtraDimmerGuis
    if (targetExtraAlpha = 0) {
        currentExtraAlpha := 0
        DestroyExtraDimmerGuis()
        SyncWakeHooks()
        return
    }
    ; Fade finished: pin every overlay to its FINAL alpha.
    maxA := 0
    for entry in ExtraDimmerGuis {
        if (!IsObject(entry) || (entry.HasProp("removing") && entry.removing)) {
            continue
        }
        finalA := entry.HasProp("fadeToAlpha") ? entry.fadeToAlpha : GetEffectiveExtraMonAlpha(entry.monIdx)
        finalA := Max(0, Min(255, Integer(finalA)))
        entry.fadeFromAlpha := finalA
        entry.fadeToAlpha   := finalA
        entry.curA          := finalA
        maxA := Max(maxA, finalA)
        try WinSetTransparent(finalA, entry.gui.Hwnd)
    }
    currentExtraAlpha := maxA
    keep := []
    for entry in ExtraDimmerGuis {
        if !IsObject(entry) {
            continue
        }
        if (entry.HasProp("removing") && entry.removing) {
            try entry.gui.Destroy()
        } else {
            keep.Push(entry)
        }
    }
    ExtraDimmerGuis := keep
    SyncWakeHooks()
}
ApplyExtraDimmerScaledAlphas(elapsedMs, fallbackDurationMs := 1) {
    global ExtraDimmerGuis

    for entry in ExtraDimmerGuis {
        if !IsObject(entry) {
            continue
        }
        dur := entry.HasProp("fadeMs") ? entry.fadeMs : fallbackDurationMs
        p := (dur <= 0) ? 1.0 : Max(0.0, Min(1.0, elapsedMs / dur))
        eased := p * p * (3 - 2 * p)
        fromA := entry.HasProp("fadeFromAlpha") ? entry.fadeFromAlpha : 0
        toA   := entry.HasProp("fadeToAlpha")   ? entry.fadeToAlpha   : 0
        alphaNow := Round(fromA + ((toA - fromA) * eased))
        alphaNow := Max(0, Min(255, alphaNow))
        try WinSetTransparent(alphaNow, entry.gui.Hwnd)
    }
}

; Failsafe: nothing wants a secondary dimmed for 3 s but overlays are still up -> remove them
ExtraOverlayFailsafe(now) {
    global isAutoExtraDimmed, isManualExtraDimOn, manualExtraMonSet, isTestingExtraDim, ExtraDimmerGuis, currentExtraAlpha, extraMonPreDimSet
    static since := 0
    if (isAutoExtraDimmed || isManualExtraDimOn || manualExtraMonSet.Count > 0 || isTestingExtraDim || extraMonPreDimSet.Count > 0
        || (ExtraDimmerGuis.Length = 0 && currentExtraAlpha = 0)) {
        since := 0
        return
    }
    if (since = 0) {
        since := now
        return
    }
    if ((now - since) > 3000) {
        since := 0
        DebugLogEvent("Failsafe: secondary overlays were left on screen with nothing dimmed - removing")
        StartExtraFade(0, 0)
    }
}

EnsureExtraDimmerGuis(previewMonIdx := 0) {
    global ExtraDimmerGuis, manualExtraMonSet, extraMonDimmedSet, isManualExtraDimOn, isAutoExtraDimmed, extraMonPreDimSet

    desired := Map()
    monCount := GetDetectedMonitorCount()
    primaryIdx := MonitorGetPrimary()

    Loop monCount {
        mIdx := A_Index
        if (mIdx = primaryIdx) {
            continue
        }
        includeMon := (previewMonIdx = mIdx)
            || isManualExtraDimOn
            || (manualExtraMonSet.Count > 0 && manualExtraMonSet.Has(mIdx))
            || (manualExtraMonSet.Count = 0 && isAutoExtraDimmed && extraMonDimmedSet.Has(mIdx))
            || (manualExtraMonSet.Count = 0 && extraMonPreDimSet.Has(mIdx))
        if includeMon {
            desired[mIdx] := true
        }
    }

    ; Re-use overlays of monitors that stay dimmed (no flash); monitors no longer wanted fade out then get destroyed
    existing := Map()
    for entry in ExtraDimmerGuis {
        if !IsObject(entry) {
            continue
        }
        existing[entry.monIdx] := entry
        if desired.Has(entry.monIdx) {
            entry.removing := false
            try {
                entry.gui.Opt((GetWakeMode(entry.monIdx) = 2) ? "-E0x20" : "+E0x20")
                MonitorGet(entry.monIdx, &mLeft, &mTop, &mRight, &mBottom)
                entry.gui.Move(mLeft, mTop, mRight - mLeft, mBottom - mTop)
            }
        } else {
            entry.removing := true
        }
    }

    for mIdx, _ in desired {
        if existing.Has(mIdx) {
            continue
        }
        MonitorGet(mIdx, &mLeft, &mTop, &mRight, &mBottom)
                ; Click-only wake: the overlay absorbs the mouse (no hover effects / tooltips / resize cursors from the windows under it) and never takes focus
        g := Gui("-Caption +AlwaysOnTop +ToolWindow -DPIScale +E0x80000 +E0x08000000" (GetWakeMode(mIdx) = 2 ? "" : " +E0x20"), "")
        g.BackColor := "000000"
        WinSetTransparent(0, g.Hwnd)
        g.Show("x" mLeft " y" mTop " w" (mRight - mLeft) " h" (mBottom - mTop) " NA")
        ExtraDimmerGuis.Push({ monIdx: mIdx, gui: g, removing: false, curA: 0 })
    }
}

DestroyExtraDimmerGuis() {
    global ExtraDimmerGuis
    for entry in ExtraDimmerGuis {
        try {
            if IsObject(entry) {
                entry.gui.Destroy()
            }
        }
    }
    ExtraDimmerGuis := []
}

; ------------------------------------------------------------------------------
; Moved out of OLED_Engine.ahk unchanged: settings-window code for this module
; ------------------------------------------------------------------------------
PreviewPrimaryDim(sdrPercent, hdrPercent, fadeMs, isHdrNow, sepHdrSdr := "") {
    global isTestingPrimaryDim, OLED_HDR_SDR_Mode_Enabled
    static endFn := ""
    useSep := (sepHdrSdr = "") ? OLED_HDR_SDR_Mode_Enabled : !!sepHdrSdr
    pct := (!useSep || !isHdrNow) ? sdrPercent : hdrPercent
    alpha := Round(Max(0, Min(100, pct)) * 2.55)
    isTestingPrimaryDim := true
    StartPrimaryOverlayFade(alpha, fadeMs)
    UpdateCursorVisibility()
    if IsObject(endFn) {
        SetTimer(endFn, 0)
    }
    endFn := EndPrimaryPreview.Bind(fadeMs)
    SetTimer(endFn, -3000)
}

EndPrimaryPreview(fadeMs) {
    global isTestingPrimaryDim, isManualBlackoutOn, isManualPrimaryDimOn, isAutoPrimaryDimmed
    isTestingPrimaryDim := false
    if isManualBlackoutOn {
        StartPrimaryOverlayFade(255, fadeMs)
    } else if (isManualPrimaryDimOn || isAutoPrimaryDimmed) {
        StartPrimaryOverlayFade(GetActivePrimaryDimAlpha(), fadeMs)
    } else {
        StartPrimaryOverlayFade(0, fadeMs)
    }
    UpdateCursorVisibility()
    ResetAllIdleTimers()
}

PreviewSingleExtraMonitor(monIdx, sdrPercent, hdrPercent, fadeMs, sepHdrSdr) {
    global isTestingExtraDim
    static endFn := ""
    if (monIdx > GetDetectedMonitorCount() || monIdx = MonitorGetPrimary()) {
        return
    }
    pct := (!sepHdrSdr || !GetMonitorHdrInfo(monIdx).enabled) ? sdrPercent : hdrPercent
    alpha := Round(Max(0, Min(100, pct)) * 2.55)
    isTestingExtraDim := true
    StartExtraFade(alpha, fadeMs, monIdx)
    if IsObject(endFn) {
        SetTimer(endFn, 0)
    }
    endFn := EndExtraPreview.Bind(fadeMs)
    SetTimer(endFn, -3000)
}

EndExtraPreview(fadeMs) {
    global isTestingExtraDim, isManualExtraDimOn, isAutoExtraDimmed, manualExtraMonSet
    isTestingExtraDim := false
    if (isManualExtraDimOn || isAutoExtraDimmed || manualExtraMonSet.Count > 0) {
        StartExtraFade(GetActiveExtraDimAlpha(), fadeMs)
    } else {
        StartExtraFade(0, fadeMs)
    }
    ResetAllIdleTimers()
}

; ---- moved here from OLED_Engine.ahk (tray UI) ----
TogglePrimaryDimOrBlackout(*) {
    global isManualPrimaryDimOn, isManualBlackoutOn, isAutoPrimaryDimmed
    if (isManualBlackoutOn || isManualPrimaryDimOn || isAutoPrimaryDimmed) {
        if isManualBlackoutOn {
            SetManualBlackout(false)
        }
        isManualPrimaryDimOn := false
        isAutoPrimaryDimmed  := false
        StartPrimaryOverlayFade(0)
        UpdateCursorVisibility()
        NotifyWakeEvent()
        LogPrimaryWake("switched off manually (hotkey / tray)")
        ResetPrimaryIdleTimers()
        SetupTrayMenu()
        return
    }

    targetAlpha := GetActivePrimaryDimAlpha()
    if (targetAlpha >= 255) {
        SetManualBlackout(true)
    } else if (targetAlpha > 0) {
        isManualPrimaryDimOn := true
        ArmManualPrimaryWake()
        StartPrimaryOverlayFade(targetAlpha)
        UpdateCursorVisibility()
        NotifyDimEvent()
        LogPrimaryDim("manual dim (hotkey / tray)")
        SetupTrayMenu()
    }
}

ToggleSpecificExtraMonitor(monIdx) {
    global manualExtraMonSet, isManualExtraDimOn, isAutoExtraDimmed, extraMonDimmedSet, manualExtraStartTick
    if (GetDetectedMonitorCount() <= 1 || monIdx = MonitorGetPrimary()) {
        return
    }
    if (GetEffectiveExtraMonAlpha(monIdx) <= 0) {
        return
    }

    ; This monitor is manually dimmed -> wake only this monitor
    if (isManualExtraDimOn || manualExtraMonSet.Has(monIdx)) {
        WakeManualExtraMon(monIdx)
        return
    }

    ; Auto-dimmed extras -> wake them all and restart their idle timers (Monitor 1 untouched)
    if isAutoExtraDimmed {
        isAutoExtraDimmed := false
        extraMonDimmedSet := Map()
        StartExtraFade(0)
        NotifyWakeEvent()
        DebugLogEvent("Other monitors woke up - toggled with hotkey")
        ResetExtraIdleTimers()
        SetupTrayMenu()
        return
    }

    manualExtraMonSet[monIdx] := true
    DebugLogEvent("Monitor " monIdx " dimmed manually (hotkey)")
    manualExtraStartTick := A_TickCount
    ArmManualExtraMonWake(monIdx)
    StartExtraFade(GetActiveExtraDimAlpha())
    NotifyDimEvent()
    SetupTrayMenu()
}

ToggleExtraDimNow(*) {
    global isManualExtraDimOn, isAutoExtraDimmed, manualExtraMonSet, extraMonDimmedSet, manualExtraStartTick
    if (GetDetectedMonitorCount() <= 1) {
        return
    }

    if (isManualExtraDimOn || isAutoExtraDimmed || manualExtraMonSet.Count > 0) {
        isManualExtraDimOn := false
        isAutoExtraDimmed  := false
        manualExtraMonSet  := Map()
        extraMonDimmedSet  := Map()
        StartExtraFade(0)
        NotifyWakeEvent()
        ResetExtraIdleTimers()
    } else {
        targetAlpha := GetActiveExtraDimAlpha()
        if (targetAlpha > 0) {
            isManualExtraDimOn := true
            DebugLogEvent("Other monitors dimmed manually (tray)")
            manualExtraStartTick := A_TickCount
            priIdx := MonitorGetPrimary()
            Loop GetDetectedMonitorCount() {
                m := A_Index
                if (m != priIdx) {
                    ArmManualExtraMonWake(m)
                }
            }
            StartExtraFade(targetAlpha)
            NotifyDimEvent()
        }
    }
    SetupTrayMenu()
}
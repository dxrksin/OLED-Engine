; ==============================================================================
; IdleEngine.ahk  -  The main idle loop (CheckIdleActivity) that decides when each monitor dims / blacks out, and the idle timer resets
;
; Part of OLED Engine. Included by OLED_Engine.ahk (see its "FEATURE MODULES" block);
; do not run this file on its own. The code below was moved out of OLED_Engine.ahk unchanged.
;
; Functions (5):
;   ResetDimOnlyIdleTimers, CheckIdleActivity, ResetAllIdleTimers, ResetPrimaryIdleTimers,
;   ResetExtraIdleTimers
; ==============================================================================

; Like ResetAllIdleTimers, but leaves the cursor / desktop-icon hide timers alone
ResetDimOnlyIdleTimers(now := 0) {
    global lastPrimaryActiveTick, lastExtraActiveTick, prevTimeIdle, extraMonLastActiveTick, lastCursorInputTick
    if (now = 0) {
        now := A_TickCount
    }
    lastPrimaryActiveTick := now
    lastCursorInputTick   := now
    lastExtraActiveTick   := now
    prevTimeIdle          := A_TimeIdlePhysical
    Loop GetDetectedMonitorCount() {
        extraMonLastActiveTick[A_Index] := now
    }
}

; A held button or stick can leave the packet number unchanged, so the current state is read on every call and only analog noise
; is ignored (by magnitude). The &lastPackets parameter stays because Controllers.ahk (IsAnyControllerActive) still passes it.
IsGamepadDeliberate(&lastPackets) {
    static xinputDll := LoadXInputLibrary()
    static nextProbe := [0, 0, 0, 0]
    if !xinputDll {
        return false
    }
    stateBuf := Buffer(16, 0)
    active := false
    now := A_TickCount
    Loop 4 {
        i := A_Index
        if (now < nextProbe[i]) {
            continue
        }
        res := DllCall(xinputDll "\XInputGetState", "UInt", i - 1, "Ptr", stateBuf.Ptr, "UInt")
        if (res = 0) {
            lastPackets[i] := NumGet(stateBuf, 0, "UInt")
            btn := NumGet(stateBuf, 4, "UShort")
            lt := NumGet(stateBuf, 6, "UChar")
            rt := NumGet(stateBuf, 7, "UChar")
            lx := NumGet(stateBuf, 8, "Short")
            ly := NumGet(stateBuf, 10, "Short")
            rx := NumGet(stateBuf, 12, "Short")
            ry := NumGet(stateBuf, 14, "Short")
            if (btn != 0 || lt > 40 || rt > 40 || Abs(lx) > 12000 || Abs(ly) > 12000 || Abs(rx) > 12000 || Abs(ry) > 12000) {
                active := true
            }
        } else {
            nextProbe[i] := now + 3000   ; empty slot: ask again in 3 s
        }
    }
    return active
}

CheckIdleActivity(resetBaseline := false) {
    static busy := false    ; HDR switching sleeps, which lets other threads run: never start a second pass inside the first
    if (busy && !resetBaseline)
        return
    wasBusy := busy
    busy := true
    try CheckIdleActivityCore(resetBaseline)
    finally busy := wasBusy
}

CheckIdleActivityCore(resetBaseline) {
    global isPeekActive, prevTimeIdle, lastMonitorHotkeyTick, MONITOR_HOTKEY_QUIET_MS
    global prevLButtonDown, prevRButtonDown, lastWheelTick, lastMouseX, lastMouseY
    static seenWheelTick := 0, prevExtraBtnsDown := false
    if resetBaseline {
        prevTimeIdle := A_TimeIdlePhysical
        seenWheelTick := lastWheelTick
        prevLButtonDown := GetKeyState("LButton", "P")
        prevRButtonDown := GetKeyState("RButton", "P")
        prevExtraBtnsDown := GetKeyState("MButton", "P") || GetKeyState("XButton1", "P") || GetKeyState("XButton2", "P")
        pt0 := Buffer(8, 0)
        if DllCall("GetCursorPos", "Ptr", pt0.Ptr) {
            lastMouseX := NumGet(pt0, 0, "Int")
            lastMouseY := NumGet(pt0, 4, "Int")
        }
        return
    }
    if isPeekActive {    ; [peek] the Peek key is held: nothing may wake, dim or reset a timer meanwhile (Hotkeys.ahk)
        return
    }
    if IsScriptWindowDrag() {    ; [smooth-2]
        return
    }
    global isAutomationPaused, isSessionLocked, isManualBlackoutOn, isManualPrimaryDimOn, isAutoPrimaryDimmed
    global isCursorIdleHidden, areDesktopIconsHidden, isAutoExtraDimmed, isManualExtraDimOn, manualExtraMonSet
    global extraMonDimmedSet, extraMonLastActiveTick, manualExtraStartTick
    global extraMonPreDimSet, primaryPreDimAlpha
    global manualPrimaryStartTick, manualPrimaryAnchorX, manualPrimaryAnchorY
    static isCompTimerThrottled := false
    ; [click-wake] anything dimmed or blacked out (Monitor 1 too): the slow competitive-game timer is only for when nothing is dimmed
    anyDimmed := isManualExtraDimOn || isAutoExtraDimmed || manualExtraMonSet.Count > 0 || isManualBlackoutOn || isManualPrimaryDimOn || isAutoPrimaryDimmed
        || primaryPreDimAlpha > 0 || extraMonPreDimSet.Count > 0    ; [gentle-game-fix] a showing heads-up counts too

    if (IsCompGameRunning() && !anyDimmed) {
        if (!isCompTimerThrottled) {
            isCompTimerThrottled := true
            SetTimer(CheckIdleActivity, 250)
        }
    } else if (isCompTimerThrottled) {
        isCompTimerThrottled := false
        SetTimer(CheckIdleActivity, 120)
    }
    global lastPrimaryActiveTick, lastDesktopIconActiveTick, lastExtraActiveTick
    global wasOnExtraMonitor
    global lastGamepadPackets
    global Primary_Auto_Enabled, Comp_Game_Auto_SDR_Enabled, Extra_Auto_Enabled, Extra_Comp_Game_Auto_SDR, Desktop_Hide_Enabled, Desktop_Idle_Sec
    global switchedToSdrForCompGame, lastDebugStateSig
    static wasCompGameRunning := false
    global lastCursorInputTick, lastPrimaryRealInputTick, primaryAutoDimTick, lastDisplayChangeTick
    global lastCursorMoveTick, cursorAnchorX, cursorAnchorY
    global PRIMARY_POSTDIM_MS, DISPLAY_SETTLE_MS, PRIMARY_REDIM_MS, primaryLastWakeTick

    if isSessionLocked {
        ; If the unlock message was missed, the whole idle loop would stay off forever. The input desktop is only reachable when really unlocked.
        static unlockedChecks := 0
        hDesk := DllCall("OpenInputDesktop", "UInt", 0, "Int", 0, "UInt", 0x100, "Ptr")
        if hDesk {
            DllCall("CloseDesktop", "Ptr", hDesk)
            unlockedChecks += 1
        } else {
            unlockedChecks := 0
        }
        if (unlockedChecks >= 4 && A_TimeIdlePhysical < 1500) {
            unlockedChecks := 0
            isSessionLocked := false
            ResetAllIdleTimers()
            RestoreSystemCursors()
            DebugLogEvent("Session looked unlocked while still marked locked - recovered (missed unlock message)")
        } else {
            return
        }
    }

    now := A_TickCount

    ; Keep desktop icons hidden even if Explorer / WorkerW refreshes and resets their layered alpha
        SafeRun(EnforceDesktopIconAlpha.Bind(now), "icon enforce")
    SafeRun(ExtraOverlayFailsafe.Bind(now), "overlay failsafe")
    SafeRun(KeepMonitorOverlaysAboveTaskbars, "monitor overlay order")

 static extraSwitchedToSdr := Map()
    compRunningNow := IsCompGameRunning()
    if (compRunningNow && !wasCompGameRunning) {
        DebugLogEvent("Competitive game detected" (Comp_Game_Auto_SDR_Enabled ? " - switching to SDR if Monitor 1 is in HDR" : ""))
        switchedToSdrForCompGame := false
        extraSwitchedToSdr := Map()
        if (Comp_Game_Auto_SDR_Enabled && IsPrimaryDisplayHdrEnabled()) {
            SetWindowsPrimaryHdrState(false)
            switchedToSdrForCompGame := true
            SetupTrayMenu()
            SyncLiveHdrIndicators()
        }
        priIdx := MonitorGetPrimary()
        Loop GetDetectedMonitorCount() {
            if (A_Index != priIdx && GetExtraMonSetting(A_Index, "CompAutoSdr") && GetMonitorHdrInfo(A_Index).enabled) {
                SetMonitorHdrState(A_Index, false)
                extraSwitchedToSdr[A_Index] := true
            }
        }
        SyncLiveHdrIndicators()
    } else if (!compRunningNow && wasCompGameRunning) {
        DebugLogEvent("Competitive game closed")
        restoredAnyHdr := false
        if switchedToSdrForCompGame {
            switchedToSdrForCompGame := false
            SetWindowsPrimaryHdrState(true)
            restoredAnyHdr := true
        }
        if (extraSwitchedToSdr.Count > 0) {
            for mIdx, _ in extraSwitchedToSdr {
                SetMonitorHdrState(mIdx, true)
            }
            extraSwitchedToSdr := Map()
            restoredAnyHdr := true
        }
        if restoredAnyHdr {
            SetupTrayMenu()
            SyncLiveHdrIndicators()
        }
    }
    wasCompGameRunning := compRunningNow

    curX := lastMouseX
    curY := lastMouseY
    hasCursorPos := false
    pt := Buffer(8, 0)
    if DllCall("GetCursorPos", "Ptr", pt.Ptr) {
        curX := NumGet(pt, 0, "Int")
        curY := NumGet(pt, 4, "Int")
        hasCursorPos := true
    }

    lBtnDown := GetKeyState("LButton", "P")
    rBtnDown := GetKeyState("RButton", "P")
    extraBtnsDown := GetKeyState("MButton", "P") || GetKeyState("XButton1", "P") || GetKeyState("XButton2", "P")
    lJustPressed := lBtnDown && !prevLButtonDown
    rJustPressed := rBtnDown && !prevRButtonDown
    wheelNow := (lastWheelTick != seenWheelTick)    ; [wheel-wake] scrolling counts like a click: resets the timers and wakes
    seenWheelTick := lastWheelTick
    mouseClicked := lJustPressed || rJustPressed || (extraBtnsDown && !prevExtraBtnsDown) || wheelNow
    prevLButtonDown := lBtnDown
    prevRButtonDown := rBtnDown
    prevExtraBtnsDown := extraBtnsDown

curTimeIdle := A_TimeIdlePhysical
    prevIdleBefore := prevTimeIdle
    kbQuiet := (now - lastMonitorHotkeyTick) < MONITOR_HOTKEY_QUIET_MS
    inputHappened := (!kbQuiet && (curTimeIdle < prevTimeIdle)) || mouseClicked
    prevTimeIdle := curTimeIdle


if (!inputHappened && IsAnyControllerActive(&lastGamepadPackets)) {
    inputHappened := true
}
    mouseMoved := hasCursorPos && (curX != lastMouseX || curY != lastMouseY)
    onExtraNow := hasCursorPos ? IsPointOnExtraMonitor(curX, curY) : false
    activeExtraMon := hasCursorPos ? GetExtraMonitorAtPoint(curX, curY) : 0
    ; [game-pointer] mouse move / click / scroll while a game on another monitor has the foreground = the game's input; credit the game's monitor
    if (hasCursorPos && (mouseMoved || mouseClicked)) {
        gameDriftMon := GetGamePointerDriftMon(curX, curY)
        if (gameDriftMon > 0) {
            onExtraNow     := (gameDriftMon != MonitorGetPrimary())
            activeExtraMon := onExtraNow ? gameDriftMon : 0
        }
    }

    ; Display / HDR topology changes can nudge the cursor without any user input -> ignore those moves
    displaySettling := (now - lastDisplayChangeTick) < DISPLAY_SETTLE_MS
    spuriousMove    := mouseMoved && !inputHappened && displaySettling
    activity        := inputHappened || (mouseMoved && !spuriousMove)
    if activity {
        DebugLogEvent("RESET primary timer: input=" inputHappened " physIdle=" A_TimeIdlePhysical " (prev=" prevIdleBefore ") click=" mouseClicked " move=" (mouseMoved && !spuriousMove), "DEBUG")
    }

    ; Cursor-hide timer: only a real mouse move (more than 2 px from where it last counted) or a click keeps the cursor on screen.
    ; Typing, controllers, sensor jitter and background programs that poke the idle timer no longer bring it back.
    if (hasCursorPos && (Abs(curX - cursorAnchorX) > 6 || Abs(curY - cursorAnchorY) > 6)) {
        cursorAnchorX := curX
        cursorAnchorY := curY
        if !spuriousMove {
            lastCursorMoveTick := now
        }
    }
    if mouseClicked {
        lastCursorMoveTick := now
    }

    if isManualBlackoutOn {
        ; Activity on Monitors 2-5 is tracked per monitor and never wakes the Monitor 1 blackout
        if (activity && onExtraNow) {
            lastCursorInputTick := now
            lastExtraActiveTick := now
            if (activeExtraMon > 0 && activeExtraMon != MonitorGetPrimary()) {
                if (!extraMonDimmedSet.Has(activeExtraMon) || WakeEventAllowed(activeExtraMon, mouseClicked, mouseMoved && !spuriousMove)) {
                    extraMonLastActiveTick[activeExtraMon] := now
                }
            }
        }
ProcessManualExtraWake(now, hasCursorPos, curX, curY, activeExtraMon, mouseClicked, mouseMoved && !spuriousMove)
        ProcessManualPrimaryWake(now, hasCursorPos, curX, curY, onExtraNow, inputHappened, mouseClicked)
        if hasCursorPos {
            lastMouseX := curX
            lastMouseY := curY
        }
        wasOnExtraMonitor := onExtraNow
        ; [hide-fix-4] This branch used to return before the idle hide ran, so the desktop icons (and the idle cursor hide)
        ; were never handled during a manual blackout. Run it here too, unless automation is paused.
        if !isAutomationPaused {
            RunDesktopHideLogic(now)
        }
        ; [blackout-fix] Monitors 2+ keep their own auto-dim (and gentle heads-up) while Monitor 1 is blacked out
        if (!isAutomationPaused && !IsExcludedProcessRunning()) {
            blkSnap := GetForegroundWindowSnapshot()
            blkCtx  := GetAllMonitorContexts(blkSnap)
            for strMon, _ in GetLiveStreamMonitors() {
                if (strMon != MonitorGetPrimary()) {
                    lastExtraActiveTick := now
                    extraMonLastActiveTick[strMon] := now
                }
            }
            for blkMon, _ in GetMoviePlayingMonitorsCached() {    ; a playing video keeps its own monitor awake, same as the normal path
                if (blkMon != MonitorGetPrimary() && !(blkCtx.Has(blkMon) && blkCtx[blkMon].ctx = "movie_paused")) {
                    lastExtraActiveTick := now
                    extraMonLastActiveTick[blkMon] := now
                }
            }
            RunExtraAutoDim(now, blkSnap, compRunningNow, displaySettling)
        }
        UpdateCursorVisibility()
        return
    }

    desktopClickedNow := hasCursorPos && IsDesktopClick(lJustPressed, false, rJustPressed, false, curX, curY)
    if (desktopClickedNow && areDesktopIconsHidden) {
        lastDesktopIconActiveTick := now
        RestoreDesktopIconsImmediate()
    }

    kbOnly := inputHappened && !mouseMoved && !mouseClicked
    kbPoint := (kbOnly && GetForegroundWindowPoint(&kbPx, &kbPy))
    if activity {
        lastCursorInputTick  := now

        if kbPoint {
            ; [kb-wake] typing counts for the monitor holding the active window, not the one under the mouse pointer
            if IsPointOnExtraMonitor(kbPx, kbPy) {
                lastExtraActiveTick := now
                kbMon := GetExtraMonitorAtPoint(kbPx, kbPy)
                if (kbMon > 0 && kbMon != MonitorGetPrimary()) {
                    extraMonLastActiveTick[kbMon] := now
                }
            } else {
                lastPrimaryActiveTick    := now
                lastPrimaryRealInputTick := now
            }
        } else if (onExtraNow || wasOnExtraMonitor) {
            lastExtraActiveTick := now
                        if (activeExtraMon > 0 && activeExtraMon != MonitorGetPrimary()) {
                ; A dimmed monitor only counts input of the type its Wake dropdown allows
                if (!extraMonDimmedSet.Has(activeExtraMon) || WakeEventAllowed(activeExtraMon, mouseClicked, mouseMoved && !spuriousMove)) {
                    extraMonLastActiveTick[activeExtraMon] := now
                }
            }
            if (!onExtraNow && wasOnExtraMonitor && !inputHappened) {
                lastPrimaryActiveTick    := now
                lastPrimaryRealInputTick := now
            }
        } else {
            lastPrimaryActiveTick    := now
            lastPrimaryRealInputTick := now
        }
    }

    if hasCursorPos {
        lastMouseX := curX
        lastMouseY := curY
    }
    wasOnExtraMonitor := onExtraNow
    UpdateCursorVisibility()

; Per-monitor manual wake: each dimmed monitor only wakes from mouse move/click on that monitor
    ProcessManualExtraWake(now, hasCursorPos, curX, curY, activeExtraMon, mouseClicked, mouseMoved && !spuriousMove)
    manualPrimaryBlocking := ProcessManualPrimaryWake(now, hasCursorPos, curX, curY, onExtraNow, inputHappened, mouseClicked)
    if (manualPrimaryBlocking && (isAutomationPaused || IsExcludedProcessRunning())) {
        return
    }

    if isAutomationPaused {
        return
    }

    if IsExcludedProcessRunning() {
        ; Never dim keeps the SCREENS from dimming. Hiding the cursor / desktop icons on idle keeps running.
        ; [never-dim-hide] Presets AND Never Dim apps only keep the screens from dimming. They no longer stop the idle
        ; cursor / desktop-icon hide (ResetAllIdleTimers used to reset the icon timer every tick, so icons never hid).
        ResetDimOnlyIdleTimers(now)
        RunDesktopHideLogic(now)
        ClearPrimaryPreDim()
        if isAutoPrimaryDimmed {
            isAutoPrimaryDimmed := false
            if (!isManualBlackoutOn && !isManualPrimaryDimOn) {
                StartPrimaryOverlayFade(0)
            }
            UpdateCursorVisibility()
        }
        if (isAutoExtraDimmed || extraMonDimmedSet.Count > 0 || extraMonPreDimSet.Count > 0) {
            isAutoExtraDimmed := false
            extraMonDimmedSet := Map()
            extraMonPreDimSet := Map()
            if (!isManualExtraDimOn && manualExtraMonSet.Count = 0) {
                StartExtraFade(0)
            }
        }
        return
    }

    snap := GetForegroundWindowSnapshot()
    monCtxMap := GetAllMonitorContexts(snap)
    priCtx := GetPrimaryContext(snap)
    extSummary := MonCtxSummary()

    hdrNow := IsPrimaryDisplayHdrEnabled()
    stateSig := priCtx "/" extSummary "/" (hdrNow ? "1" : "0")
    if (stateSig != lastDebugStateSig) {
        lastDebugStateSig := stateSig
        DebugLogEvent("Activity changed - Monitor 1: " FriendlyCtx(priCtx) " | other monitors: " extSummary " | HDR: " OnOff(hdrNow) " | foreground app: " (snap.exe != "" ? snap.exe : "none"))
    }

    movieMons := GetMoviePlayingMonitorsCached()
    priIdx := MonitorGetPrimary()

    streamMons := GetLiveStreamMonitors()
    if (priCtx = "movie_playing" || priCtx = "live_stream" || streamMons.Has(priIdx) || (movieMons.Has(priIdx) && priCtx != "movie_paused")) {
        lastPrimaryActiveTick     := now
    }
    for strMon, _ in streamMons {
        if (strMon = priIdx) {
            lastPrimaryActiveTick := now
        } else {
            lastExtraActiveTick := now
            extraMonLastActiveTick[strMon] := now
        }
    }
    for monIdx, _ in movieMons {
        ; A monitor whose own window is a PAUSED video must not be kept awake by a stale "playing" reading
        if (monCtxMap.Has(monIdx) && monCtxMap[monIdx].ctx = "movie_paused") {
            continue
        }
        if (monIdx = priIdx) {
            lastPrimaryActiveTick     := now
            ; [video-icon-fix] same as above for the other-monitor loop: video must not hold the desktop icons visible
        } else {
            lastExtraActiveTick := now
            extraMonLastActiveTick[monIdx] := now
        }
    }

    RunDesktopHideLogic(now)

  if !manualPrimaryBlocking {
    ; Windows native taskbar auto-hide is controlled via SyncWindowsTaskbarAutoHide()
    activePrimaryAlphaCap := GetActivePrimaryDimAlpha()
    priTimeoutSec := GetPrimaryTimeoutSeconds(priCtx)
    if (!Primary_Auto_Enabled || activePrimaryAlphaCap = 0 || priTimeoutSec <= 0) {
        ClearPrimaryPreDim()
        if isAutoPrimaryDimmed {
            isAutoPrimaryDimmed := false
            if (!isManualBlackoutOn && !isManualPrimaryDimOn) {
                StartPrimaryOverlayFade(0)
            }
            UpdateCursorVisibility()
            SetupTrayMenu()
        }
    } else if !isManualPrimaryDimOn {
        primaryIdleLimitMs := priTimeoutSec * 1000
        primaryIdleElapsed := now - lastPrimaryActiveTick
        displaySettling    := (now - lastDisplayChangeTick) < DISPLAY_SETTLE_MS

        if (primaryIdleElapsed >= primaryIdleLimitMs) {
            ; Do not start a dim in the middle of a display / HDR transition
            if (!isAutoPrimaryDimmed && !displaySettling && (now - primaryLastWakeTick) > PRIMARY_REDIM_MS) {
                isAutoPrimaryDimmed := true
                primaryPreDimAlpha  := 0
                primaryAutoDimTick  := now
                StartPrimaryOverlayFade(activePrimaryAlphaCap)
                UpdateCursorVisibility()
                NotifyDimEvent()
                LogPrimaryDim("no activity for " Round(primaryIdleElapsed / 1000) "s (" FriendlyCtx(priCtx) ")", true)
                SetupTrayMenu()
            }
        } else if isAutoPrimaryDimmed {
            ; Wake only on activity that happened AFTER the dim. A longer timeout after a context change,
            ; a stale timer, or a display / HDR transition alone must not wake (or bounce) Monitor 1.
            postDimSettling := (now - primaryAutoDimTick) < PRIMARY_POSTDIM_MS
            realWake        := (lastPrimaryRealInputTick > primaryAutoDimTick)
           mediaWake       := (priCtx = "movie_playing" || priCtx = "live_stream")
            timerWake       := (lastPrimaryActiveTick > primaryAutoDimTick) && !displaySettling
            ; Move / Click modes are handled by the 40 ms wake poll (TriggerInstantWake); only Both wakes here from any input
            inputWakeOk := (GetWakeMode(MonitorGetPrimary()) = 3) && (realWake || timerWake)
            if (!postDimSettling && (inputWakeOk || mediaWake)) {
                isAutoPrimaryDimmed := false
                StartPrimaryOverlayFade(0)
                UpdateCursorVisibility()
                NotifyWakeEvent()
                LogPrimaryWake(realWake ? "keyboard / mouse / controller input" : (mediaWake ? "a video started playing" : "activity on Monitor 1"))
                SetupTrayMenu()
            }
        } else {
            ; [gentle] heads-up: a few seconds before the full dim the screen drops partway. Any activity resets the idle timer,
            ; which takes the pre-dim straight back out (the wake poll does it within ~40 ms).
            ; [gentle-game-fix] Works in every situation, including while a competitive game is running minimized / on the desktop (it used to be skipped whenever the game process existed).
            preMs := GetGentleDim(MonitorGetPrimary()) ? Min(GENTLE_LEAD_MS, primaryIdleLimitMs // 2) : 0
            if (preMs > 0 && primaryIdleElapsed >= primaryIdleLimitMs - preMs && !displaySettling) {
                primaryPreDimAlpha := Max(1, Round(activePrimaryAlphaCap * GENTLE_LEVEL))
                StartPrimaryOverlayFade(primaryPreDimAlpha)
            } else {
                ClearPrimaryPreDim()
            }
        }
    }

    }
    snap := IsSet(snap) ? snap : GetForegroundWindowSnapshot()
    compRunningNow := IsSet(compRunningNow) ? compRunningNow : IsCompGameRunning()
    displaySettling := (now - lastDisplayChangeTick) < DISPLAY_SETTLE_MS

    RunExtraAutoDim(now, snap, compRunningNow, displaySettling)
}

; [blackout-fix] Auto-dim / gentle heads-up for Monitors 2-5. Moved out of CheckIdleActivity so it also runs while Monitor 1 is in a
; manual blackout (that branch returns early and used to skip this, so Monitors 2+ never dimmed during a blackout).
RunExtraAutoDim(now, snap, compRunningNow, displaySettling) {
    global isAutoExtraDimmed, isManualExtraDimOn, manualExtraMonSet, extraMonDimmedSet, extraMonPreDimSet
    global extraMonLastActiveTick, lastExtraActiveTick, isManualPrimaryDimOn
    monCount := GetDetectedMonitorCount()
    priIdx := MonitorGetPrimary()
    if (monCount > 1 && IsAnyExtraMonAutoEnabled() && !isManualExtraDimOn && manualExtraMonSet.Count = 0) {
        desiredDimSet := Map()
        desiredPreSet := Map()
        Loop monCount {
            mIdx := A_Index
            if (mIdx = priIdx || !GetExtraMonSetting(mIdx, "Auto")) {
                continue
            }
            if (GetEffectiveExtraMonAlpha(mIdx) <= 0) {
                continue
            }
            mTimeoutSec := GetEffectiveExtraMonTimeoutSec(mIdx, GetMonitorContext(mIdx, snap))
            if (mTimeoutSec <= 0) {
                continue
            }
            if !extraMonLastActiveTick.Has(mIdx) {
                extraMonLastActiveTick[mIdx] := lastExtraActiveTick
            }
            mTimeoutMs := mTimeoutSec * 1000
            mElapsed := now - extraMonLastActiveTick[mIdx]
            if (mElapsed >= mTimeoutMs) {
                desiredDimSet[mIdx] := true
            } else if (GetGentleDim(mIdx) && !displaySettling && GetWakeMode(mIdx) != 2    ; [gentle-game-fix] no longer skipped while a game runs
                && mElapsed >= mTimeoutMs - Min(GENTLE_LEAD_MS, mTimeoutMs // 2)) {
                ; [gentle] heads-up (skipped on click-only monitors: their overlay would swallow the click)
                desiredPreSet[mIdx] := true
            }
        }

        changedSet := (desiredDimSet.Count != extraMonDimmedSet.Count)
        if !changedSet {
            for k, _ in desiredDimSet {
                if !extraMonDimmedSet.Has(k) {
                    changedSet := true
                    break
                }
            }
        }

        preChanged := !SameKeySet(desiredPreSet, extraMonPreDimSet)
       if (changedSet || preChanged) {
            wasAnyDim := isAutoExtraDimmed
            if changedSet {
                DebugLogEvent(desiredDimSet.Count > 0 ? ("Idle - dimming " MonListText(desiredDimSet)) : "Activity - other monitors woke up")
                extraMonDimmedSet := desiredDimSet
                isAutoExtraDimmed := (desiredDimSet.Count > 0)
            }
            extraMonPreDimSet := desiredPreSet
            if (isAutoExtraDimmed || extraMonPreDimSet.Count > 0) {
                StartExtraFade(GetActiveExtraDimAlpha())
                if (isAutoExtraDimmed && !wasAnyDim) {
                    NotifyDimEvent()
                }
            } else {
                StartExtraFade(0)
                if wasAnyDim {
                    NotifyWakeEvent()
                }
            }
            if changedSet {
                SetupTrayMenu()
            }
        }
    } else {
        if (extraMonPreDimSet.Count > 0) {    ; [gentle] the auto-dim conditions ended (auto turned off, manual dim started...): drop any heads-up
            extraMonPreDimSet := Map()
            StartExtraFade((isAutoExtraDimmed || isManualExtraDimOn || manualExtraMonSet.Count > 0) ? GetActiveExtraDimAlpha() : 0)
        }
        if (isAutoExtraDimmed && (monCount <= 1 || !IsAnyExtraMonAutoEnabled())) {
            isAutoExtraDimmed := false
            extraMonDimmedSet := Map()
            if (!isManualExtraDimOn && manualExtraMonSet.Count = 0) {
                StartExtraFade(0)
            }
            SetupTrayMenu()
        }
    }
}

ResetAllIdleTimers(now := 0) {
    global lastPrimaryActiveTick, lastDesktopIconActiveTick, lastExtraActiveTick, prevTimeIdle, extraMonLastActiveTick, lastCursorInputTick, lastCursorMoveTick
    if (now = 0) {
        now := A_TickCount
    }
    lastPrimaryActiveTick     := now
    lastCursorInputTick       := now
    lastCursorMoveTick        := now
    lastDesktopIconActiveTick := now
    lastExtraActiveTick       := now
    prevTimeIdle              := A_TimeIdlePhysical
    Loop GetDetectedMonitorCount() {
        extraMonLastActiveTick[A_Index] := now
    }
}

; Resets only Monitor 1 / cursor / desktop-icon idle timers (Monitors 2-5 untouched)
ResetPrimaryIdleTimers(now := 0) {
    global lastPrimaryActiveTick, lastDesktopIconActiveTick, prevTimeIdle, lastCursorInputTick, lastCursorMoveTick
    if (now = 0) {
        now := A_TickCount
    }
    lastPrimaryActiveTick     := now
    lastCursorInputTick       := now
    lastCursorMoveTick        := now
    lastDesktopIconActiveTick := now
    prevTimeIdle              := A_TimeIdlePhysical
}

; Resets only Monitors 2-5 idle timers (Monitor 1 / icons untouched)
ResetExtraIdleTimers(now := 0) {
    global lastExtraActiveTick, extraMonLastActiveTick
    if (now = 0) {
        now := A_TickCount
    }
    lastExtraActiveTick := now
    Loop GetDetectedMonitorCount() {
        extraMonLastActiveTick[A_Index] := now
    }
}

; Moved out of OLED_Engine.ahk unchanged: SameKeySet
SameKeySet(a, b) {
    if (a.Count != b.Count) {
        return false
    }
    for k, _ in a {
        if !b.Has(k) {
            return false
        }
    }
    return true
}

; ---- moved here from OLED_Engine.ahk (tray UI) ----
; "Pause Dimming" submenu: pick how long. While paused it also offers "Resume dimming now".
RefreshTrayPauseMenu() {
    global TrayPauseMenu, isAutomationPaused, pauseResumeAtTick
    TrayPauseMenu.Delete()
    if isAutomationPaused {
        resumeLbl := "Resume dimming now"
        if (pauseResumeAtTick > 0) {
            resumeLbl .= "  (resumes in " Max(1, Ceil((pauseResumeAtTick - A_TickCount) / 60000)) " min)"
        }
        TrayPauseMenu.Add(resumeLbl, (*) => ResumeDimmingNow())
        TrayPauseMenu.Add()
    }
    TrayPauseMenu.Add("5 minutes", TrayPauseFor.Bind(5))
    TrayPauseMenu.Add("15 minutes", TrayPauseFor.Bind(15))
    TrayPauseMenu.Add("30 minutes", TrayPauseFor.Bind(30))
    TrayPauseMenu.Add("1 hour", TrayPauseFor.Bind(60))
}

; Pauses dimming now and resumes it by itself after the chosen minutes (picking another length while paused restarts the clock)
TrayPauseFor(mins, *) {
    global isAutomationPaused, pauseResumeAtTick
    if !isAutomationPaused {
        ToggleAutomationPause()
    }
    pauseResumeAtTick := A_TickCount + mins * 60000
    SetTimer(TimedPauseExpired, -mins * 60000)
    DebugLogEvent("Dimming paused from the tray for " mins " min")
    UpdateTrayRefreshVisuals()
}

TimedPauseExpired() {
    global isAutomationPaused
    if isAutomationPaused {
        DebugLogEvent("Timed pause ended - dimming resumed")
        ToggleAutomationPause()
    }
}

ResumeDimmingNow(*) {
    global isAutomationPaused
    if isAutomationPaused {
        ToggleAutomationPause()
    }
}

ToggleAutomationPause(*) {
    global extraMonDimmedSet, isManualExtraDimOn, primaryPreDimAlpha
    global isAutomationPaused, isAutoPrimaryDimmed, isManualBlackoutOn, isManualPrimaryDimOn, isAutoExtraDimmed, manualExtraMonSet, extraMonPreDimSet, pauseResumeAtTick
    enteringPause := !isAutomationPaused
    if enteringPause {
        CancelPeekState()    ; entering pause during a held Peek must not flash saved overlays back ON
    } else {
        PeekEnd()
    }
    isAutomationPaused := enteringPause
    pauseResumeAtTick := 0    ; any timed pause is over (TrayPauseFor sets a new end time right after this)
    SetTimer(TimedPauseExpired, 0)

    if isAutomationPaused {
        isAutoPrimaryDimmed := false
        primaryPreDimAlpha  := 0
        if (!isManualBlackoutOn && !isManualPrimaryDimOn) {
            StartPrimaryOverlayFade(0)
        }
        if (isAutoExtraDimmed || extraMonDimmedSet.Count > 0 || extraMonPreDimSet.Count > 0) {
            isAutoExtraDimmed := false
            extraMonDimmedSet := Map()
            extraMonPreDimSet := Map()
            if (!isManualExtraDimOn && manualExtraMonSet.Count = 0) {
                StartExtraFade(0)
            }
        }
        SetCursorIdleHidden(false)
        SetDesktopIconsTarget(true)
        UpdateCursorVisibility()
    } else {
        ResetAllIdleTimers()
    }
    SetupTrayMenu()
    UpdateTrayRefreshVisuals()
}

ToggleAutoDimMaster(*) {
    global Primary_Auto_Enabled, SettingsGui, SettingsActiveTab
    turnOn := !(Primary_Auto_Enabled || IsAnyExtraMonAutoEnabled())
    Primary_Auto_Enabled := turnOn
    priIdx := MonitorGetPrimary()
    Loop GetDetectedMonitorCount() {
        if (A_Index != priIdx) {
            SetExtraMonSetting(A_Index, "Auto", turnOn)
        }
    }
    ResetAllIdleTimers()
    SaveSettingsToScript()
    SetupTrayMenu()
    if IsObject(SettingsGui) {
        savedTab := SettingsActiveTab
        CloseSettingsGui()
        OpenSettingsGui(savedTab)
    }
}

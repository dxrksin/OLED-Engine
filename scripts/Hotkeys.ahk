; ==============================================================================
; Hotkeys.ahk  -  Per-monitor hotkeys and the utility hotkeys (restore cursor / diagnostics / dev reload)
;
; Part of OLED Engine. Included by OLED_Engine.ahk (see its "FEATURE MODULES" block);
; do not run this file on its own. The code below was moved out of OLED_Engine.ahk unchanged.
;
; Functions (15, plus BuildHotkeysTab, the Hotkeys tab layout moved here from OpenSettingsGui() in OLED_Engine.ahk):
;   GetMonitorHotkeyVar, SetMonitorHotkeyVar, GetUtilityHotkeyVar, SetUtilityHotkeyVar,
;   FormatHotkeyForDisplay, UnregisterAllMonitorHotkeys, RegisterAllMonitorHotkeys,
;   MakeMonitorHotkeyCallback, HandleMonitorHotkeyAction, IsMonitorDimmedNow, MakeMonitorGroupCallback,
;   HandleMonitorGroupHotkeyAction, NormalizeUtilityHotkey, RegisterUtilityHotkeys
;
; [shared-hotkeys] The same key can now be given to several monitors: it toggles all of them together.
; A dedicated "Toggle All Monitors" hotkey (Util_ToggleAll_Hotkey) toggles every connected monitor with one key.
;
; NOTE: this file ends with two start-up lines (RegisteredUtilityHotkeys := [] and RegisterUtilityHotkeys()).
;       Keep it the LAST include in OLED_Engine.ahk so they run after the start-up block, as before.
; ==============================================================================

; Hotkeys for Monitors 6 and up
MoreMonitorHotkeys() {
    static m := Map()
    return m
}

GetMonitorHotkeyVar(monIdx) {
    global Mon1_Hotkey, Mon2_Hotkey, Mon3_Hotkey, Mon4_Hotkey, Mon5_Hotkey
    switch monIdx {
        case 1: return Mon1_Hotkey
        case 2: return Mon2_Hotkey
        case 3: return Mon3_Hotkey
        case 4: return Mon4_Hotkey
        case 5: return Mon5_Hotkey
        default: return MoreMonitorHotkeys().Get(monIdx, "")
    }
}

SetMonitorHotkeyVar(monIdx, hkStr) {
    global Mon1_Hotkey, Mon2_Hotkey, Mon3_Hotkey, Mon4_Hotkey, Mon5_Hotkey
    cleanHk := Trim(hkStr)
    switch monIdx {
        case 1: Mon1_Hotkey := cleanHk
        case 2: Mon2_Hotkey := cleanHk
        case 3: Mon3_Hotkey := cleanHk
        case 4: Mon4_Hotkey := cleanHk
        case 5: Mon5_Hotkey := cleanHk
        default: MoreMonitorHotkeys()[monIdx] := cleanHk
    }
}

GetUtilityHotkeyVar(key) {
    global Util_CursorRestore_Hotkey, Util_Diagnostics_Hotkey, Util_DevReload_Hotkey, Util_Peek_Hotkey, Util_ToggleAll_Hotkey, Util_OpenSettings_Hotkey
    switch key {
        case "ToggleAll":     return Util_ToggleAll_Hotkey
        case "OpenSettings":  return Util_OpenSettings_Hotkey
        case "CursorRestore": return Util_CursorRestore_Hotkey
        case "Diagnostics":   return Util_Diagnostics_Hotkey
        case "DevReload":     return Util_DevReload_Hotkey
        case "Peek":          return Util_Peek_Hotkey
    }
    return ""
}

SetUtilityHotkeyVar(key, hk) {
    global Util_CursorRestore_Hotkey, Util_Diagnostics_Hotkey, Util_DevReload_Hotkey, Util_Peek_Hotkey, Util_ToggleAll_Hotkey, Util_OpenSettings_Hotkey
    hk := Trim(hk)
    switch key {
        case "ToggleAll":     Util_ToggleAll_Hotkey := hk
        case "OpenSettings":  Util_OpenSettings_Hotkey := hk
        case "CursorRestore": Util_CursorRestore_Hotkey := hk
        case "Diagnostics":   Util_Diagnostics_Hotkey := hk
        case "DevReload":     Util_DevReload_Hotkey := hk
        case "Peek":          Util_Peek_Hotkey := hk
    }
}

FormatHotkeyForDisplay(hkStr) {
    if (hkStr = "") {
        return ""
    }
    s := hkStr
    s := StrReplace(s, "+", "Shift+")
    s := StrReplace(s, "^", "Ctrl+")
    s := StrReplace(s, "!", "Alt+")
    s := StrReplace(s, "#", "Win+")
    return s
}

UnregisterAllMonitorHotkeys() {
    global RegisteredHotkeysList
    for item in RegisteredHotkeysList {
        try Hotkey(item.hk, item.fn, "Off")
    }
    RegisteredHotkeysList := []
}

UnregisterAllUtilityHotkeys() {
    global RegisteredUtilityHotkeys, RegisteredPeekHotkey, RegisteredPeekUpHotkey
    if !IsSet(RegisteredUtilityHotkeys) {
        RegisteredUtilityHotkeys := []
    }
    if !IsSet(RegisteredPeekHotkey) {
        RegisteredPeekHotkey := ""
    }
    if !IsSet(RegisteredPeekUpHotkey) {
        RegisteredPeekUpHotkey := ""
    }
    for item in RegisteredUtilityHotkeys {
        try Hotkey(item.hk, item.fn, "Off")
    }
    RegisteredUtilityHotkeys := []
    if (RegisteredPeekHotkey != "") {
        try Hotkey(RegisteredPeekHotkey, "Off")
        RegisteredPeekHotkey := ""
    }
    if (RegisteredPeekUpHotkey != "") {
        try Hotkey(RegisteredPeekUpHotkey, "Off")
        RegisteredPeekUpHotkey := ""
    }
}

RegisterAllMonitorHotkeys() {
    global RegisteredHotkeysList, MAX_MONITORS
    UnregisterAllMonitorHotkeys()

    ; [shared-hotkeys] Group monitors by hotkey: one key shared by several monitors is registered ONCE and toggles all of
    ; them (registering the same key twice would just replace the first monitor). The "Toggle All Monitors" key joins the
    ; same grouping, so if it matches a monitor key it simply wins and toggles everything.
    groups := Map()
    order := []
    monCount := GetDetectedMonitorCount()
    Loop Min(MAX_MONITORS, monCount) {
        idx := A_Index
        hkStr := NormalizeUtilityHotkey(Trim(GetMonitorHotkeyVar(idx)))
        if (hkStr = "") {
            continue
        }
        id := StrLower(hkStr)
        if !groups.Has(id) {
            groups[id] := { hk: hkStr, idxs: [], all: false }
            order.Push(id)
        }
        groups[id].idxs.Push(idx)
    }
    allHk := NormalizeUtilityHotkey(Trim(GetUtilityHotkeyVar("ToggleAll")))
    if (allHk != "") {
        id := StrLower(allHk)
        if !groups.Has(id) {
            groups[id] := { hk: allHk, idxs: [], all: true }
            order.Push(id)
        }
        groups[id].all := true
    }
    for id in order {
        grp := groups[id]
        fn := MakeMonitorGroupCallback(grp)
        try {
            Hotkey(grp.hk, fn, "On")
            RegisteredHotkeysList.Push({ hk: grp.hk, fn: fn })
        }
    }
}


HandleMonitorHotkeyAction(monIdx) {
    global lastMonitorHotkeyTick
    if (monIdx > GetDetectedMonitorCount()) {
        return
    }
    lastMonitorHotkeyTick := A_TickCount    ; the keystrokes of this hotkey are not "activity" for the other monitors
    priIdx := MonitorGetPrimary()
    if (monIdx = priIdx) {
        TogglePrimaryDimOrBlackout()
    } else {
        ToggleSpecificExtraMonitor(monIdx)
    }
}

; True while this monitor is dimmed or blacked out (manually or by idle)
IsMonitorDimmedNow(monIdx) {
    global isManualBlackoutOn, isManualPrimaryDimOn, isAutoPrimaryDimmed
    global isManualExtraDimOn, extraMonDimmedSet, manualExtraMonSet
    if (monIdx = MonitorGetPrimary()) {
        return !!(isManualBlackoutOn || isManualPrimaryDimOn || isAutoPrimaryDimmed)
    }
    return !!(isManualExtraDimOn || extraMonDimmedSet.Has(monIdx) || manualExtraMonSet.Has(monIdx))
}

MakeMonitorGroupCallback(grp) {
    return (*) => HandleMonitorGroupHotkeyAction(grp)
}

; One key for one or more monitors. If any monitor of the group is dimmed, the key wakes the dimmed ones; if none is,
; it dims them all. Each monitor keeps using its own Dim Level. grp.all = every connected monitor.
HandleMonitorGroupHotkeyAction(grp) {
    global lastMonitorHotkeyTick
    monCount := GetDetectedMonitorCount()
    idxs := []
    if grp.all {
        Loop monCount {
            idxs.Push(A_Index)
        }
    } else {
        for idx in grp.idxs {
            if (idx <= monCount) {
                idxs.Push(idx)
            }
        }
    }
    if (idxs.Length = 0) {
        return
    }
    lastMonitorHotkeyTick := A_TickCount    ; the keystrokes of this hotkey are not "activity" for the other monitors
    anyDimmed := false
    for idx in idxs {
        if IsMonitorDimmedNow(idx) {
            anyDimmed := true
            break
        }
    }
    priIdx := MonitorGetPrimary()
    for idx in idxs {
        ; checked live: waking one extra monitor can wake the others too, and those must not be toggled back on
        if (IsMonitorDimmedNow(idx) != anyDimmed) {
            continue
        }
        if (idx = priIdx) {
            TogglePrimaryDimOrBlackout()
        } else {
            ToggleSpecificExtraMonitor(idx)
        }
    }
}

RegisteredUtilityHotkeys := []
RegisteredPeekHotkey := ""
RegisteredPeekUpHotkey := ""
isPeekActive := false
peekBypass := false
peekSavedPrimary := 0
peekSavedExtra := 0
peekSavedExtraState := ""
peekSavedPriState := ""

NormalizeUtilityHotkey(hk) {
    ; The Hotkey control cannot record left/right keys. Force Ctrl+Alt combos to the LEFT keys so AltGr never triggers them.
    if (InStr(hk, "^") && InStr(hk, "!")) {
        hk := RegExReplace(RegExReplace(hk, "(?<![<>])\^", "<^"), "(?<![<>])!", "<!")
    }
    return hk
}

RegisterUtilityHotkeys() {
    global RegisteredUtilityHotkeys
    for item in RegisteredUtilityHotkeys {
        try Hotkey(item.hk, item.fn, "Off")
    }
    RegisteredUtilityHotkeys := []
    list := [
        { key: "CursorRestore", def: "<^<!c", fn: (*) => (SetCursorIdleHidden(false), RestoreSystemCursors()) },
        { key: "Diagnostics",   def: "<^<!h", fn: (*) => ShowHideDiagnostics() },
        { key: "DevReload",     def: "<^<!r", fn: (*) => (DebugLogEvent("Dev reload hotkey triggered"), SafeReload()) },
        { key: "OpenSettings",  def: "<^<!s", fn: (*) => OpenSettingsGui() }    ; [hide-tray] still works while the tray icon is hidden
    ]
    for item in list {
        hk := NormalizeUtilityHotkey(Trim(GetUtilityHotkeyVar(item.key)))
        if (hk = "") {
            hk := item.def
        }
        ok := false
        try {
            Hotkey(hk, item.fn, "On")
            ok := true
        }
        if (!ok) {
            hk := item.def
            try {
                Hotkey(hk, item.fn, "On")
                ok := true
            }
        }
        RegisteredUtilityHotkeys.Push({ hk: hk, fn: item.fn, key: item.key, ok: ok })
    }
    RegisterPeekHotkey()
    try ApplyHideTrayIcon()    ; [hide-tray] the icon only hides while the Open Settings hotkey is registered
}

; Unregisters both sets first, then registers Monitor hotkeys BEFORE Utility hotkeys so a colliding monitor key
; can never overwrite or disable OpenSettings (which would lock out Settings when Hide_Tray_Icon is enabled).
RegisterAllHotkeys() {
    UnregisterAllMonitorHotkeys()
    UnregisterAllUtilityHotkeys()
    RegisterAllMonitorHotkeys()
    RegisterUtilityHotkeys()
}

; ------------------------------------------------------------------------------
; [peek] Peek hotkey: HOLD to undim every screen, release to dim again at once. No default key (empty = off).
; While the key is held the idle loop and the fast wake poll are paused (IdleEngine.ahk / Wake.ahk), so nothing wakes or
; resets a timer; on release the screens fade back to exactly what they were and the input baselines are reset, so the
; key press / mouse moves made during the peek do not count as activity.
; ------------------------------------------------------------------------------
RegisterPeekHotkey() {
    global RegisteredPeekHotkey, RegisteredPeekUpHotkey, Util_Peek_Hotkey
    if (RegisteredPeekHotkey != "") {
        try Hotkey(RegisteredPeekHotkey, "Off")
        RegisteredPeekHotkey := ""
    }
    if (RegisteredPeekUpHotkey != "") {
        try Hotkey(RegisteredPeekUpHotkey, "Off")
        RegisteredPeekUpHotkey := ""
    }
    hk := NormalizeUtilityHotkey(Trim(Util_Peek_Hotkey))
    if (hk = "") {
        return
    }
    bareKey := RegExReplace(hk, "^[~*$!^+<>#]+")
    if (bareKey = "") {
        return
    }
     downSpec := "*" hk
    try {
        Hotkey(downSpec, PeekHotkeyDown, "On")
        RegisteredPeekHotkey := downSpec
        PeekKeyName(bareKey)
    }
}

; remembers the physical key Peek is bound to (no separate Up hotkey: it fired early on key auto-repeat)
PeekKeyName(newName?) {
    static name := ""
    if IsSet(newName) {
        name := newName
    }
    return name
}

PeekHotkeyDown(*) {
    global isPeekActive
    if isPeekActive {
        return    ; ignore Windows key auto-repeat while holding the key
    }
    DebugLogEvent("Peek: key down - starting")
    PeekBegin()
    SetTimer(PeekKeyWatch, 15)
}

; Ends the peek only when the key is really released (physical state), never from an Up event
PeekKeyWatch() {
    global isPeekActive
    stillDown := true
    try stillDown := GetKeyState(PeekKeyName(), "P")
    if (stillDown && isPeekActive) {
        return
    }
    SetTimer(PeekKeyWatch, 0)
    if isPeekActive {
        DebugLogEvent("Peek: key physically released - ending")
        PeekEnd()
    }
}

PeekBegin() {
    prevCrit := Critical("On")
    try {
        PeekBeginCore()
    } finally {
        Critical(prevCrit)
    }
}

PeekBeginCore() {
    global isPeekActive, peekBypass, peekSavedPrimary, peekSavedExtra, peekSavedExtraState, peekSavedPriState, lastMonitorHotkeyTick
    global targetPrimaryAlpha, currentPrimaryAlpha, targetExtraAlpha, currentExtraAlpha
    global isManualBlackoutOn, isManualPrimaryDimOn, isAutoPrimaryDimmed, primaryPreDimAlpha, primaryAutoDimTick
    global isManualExtraDimOn, isAutoExtraDimmed, manualExtraMonSet, extraMonDimmedSet, extraMonPreDimSet
    global extraMonLastActiveTick, lastPrimaryActiveTick, lastPrimaryRealInputTick, lastExtraActiveTick

     peekSavedPriState := {
        blackout: isManualBlackoutOn,   manualDim: isManualPrimaryDimOn,   autoDim: isAutoPrimaryDimmed,
        preDim: (IsSet(primaryPreDimAlpha) ? primaryPreDimAlpha : 0),
        dimTick: (IsSet(primaryAutoDimTick) ? primaryAutoDimTick : 0),
        priTick: (IsSet(lastPrimaryActiveTick) ? lastPrimaryActiveTick : A_TickCount),
        priRealTick: (IsSet(lastPrimaryRealInputTick) ? lastPrimaryRealInputTick : A_TickCount),
        extTick: (IsSet(lastExtraActiveTick) ? lastExtraActiveTick : A_TickCount)
    }
    peekSavedExtraState := {
        manualAll: isManualExtraDimOn,
        autoAny:   isAutoExtraDimmed,
        manualSet: manualExtraMonSet.Clone(),
        autoSet:   extraMonDimmedSet.Clone(),
        preSet:    extraMonPreDimSet.Clone(),
        ticks:     extraMonLastActiveTick.Clone()
    }
    ; [fix] Only remember an alpha when something is really meant to be dimmed. A fade-out that is still running (target 0, current still
    ; falling) must not be saved, or releasing Peek would bring that half-faded overlay back.
    priWantsDim := isManualBlackoutOn || isManualPrimaryDimOn || isAutoPrimaryDimmed || (primaryPreDimAlpha > 0) || (targetPrimaryAlpha > 0)
    peekSavedPrimary := priWantsDim ? Max(targetPrimaryAlpha, currentPrimaryAlpha) : 0
    hasExtraDim := (targetExtraAlpha > 0)
        || isManualExtraDimOn || isAutoExtraDimmed
        || (manualExtraMonSet.Count > 0) || (extraMonDimmedSet.Count > 0) || (extraMonPreDimSet.Count > 0)
    peekSavedExtra := hasExtraDim ? Max(targetExtraAlpha, currentExtraAlpha, GetActiveExtraDimAlpha()) : 0

    isPeekActive := true
    lastMonitorHotkeyTick := A_TickCount

    peekBypass := true
    try {
        if (peekSavedPrimary > 0) {
            StartPrimaryOverlayFade(0, 60)
        }
        if (peekSavedExtra > 0) {
            StartExtraFade(0, 60)
        }
    } finally {
        peekBypass := false
    }
    UpdateCursorVisibility()
}

; Drops a held Peek WITHOUT putting the saved dim state back. For events that change what should be dimmed anyway
; (Windows lock, a monitor being unplugged, the primary monitor changing): the caller re-applies the overlays from the live flags.
CancelPeekState() {
    global isPeekActive, peekBypass, peekSavedPrimary, peekSavedExtra, peekSavedExtraState, peekSavedPriState, lastMonitorHotkeyTick
    if !isPeekActive {
        return
    }
    prevCrit := Critical("On")
    try {
        SetTimer(PeekKeyWatch, 0)
        isPeekActive := false
        peekBypass := false
        peekSavedPrimary := 0
        peekSavedExtra := 0
        peekSavedPriState := ""
        peekSavedExtraState := ""
        lastMonitorHotkeyTick := A_TickCount
        DebugLogEvent("Peek: cancelled (lock / display change)")
    } finally {
        Critical(prevCrit)
    }
}

PeekEnd() {
    global isPeekActive
    prevCrit := Critical("On")
    try {
        PeekEndCore()
    } finally {
        isPeekActive := false
        Critical(prevCrit)
    }
}

PeekEndCore() {
    global isPeekActive, peekBypass, peekSavedPrimary, peekSavedExtra, peekSavedExtraState, peekSavedPriState, lastMonitorHotkeyTick
    global isManualBlackoutOn, isManualPrimaryDimOn, isAutoPrimaryDimmed, primaryPreDimAlpha, primaryAutoDimTick
    global isManualExtraDimOn, isAutoExtraDimmed, manualExtraMonSet, extraMonDimmedSet, extraMonPreDimSet
    global extraMonLastActiveTick, lastPrimaryActiveTick, lastPrimaryRealInputTick, lastExtraActiveTick

    if !isPeekActive {
        return
    }
    SetTimer(PeekKeyWatch, 0)
    lastMonitorHotkeyTick := A_TickCount

    ; put back EXACTLY what was saved on key-down (flags and idle timestamps), so nothing that happened during the peek survives
    if IsObject(peekSavedPriState) {
        s := peekSavedPriState
        isManualBlackoutOn := s.blackout
        isManualPrimaryDimOn := s.manualDim
        isAutoPrimaryDimmed := s.autoDim
        primaryPreDimAlpha := s.preDim
        primaryAutoDimTick := s.dimTick
        lastPrimaryActiveTick := s.priTick
        lastPrimaryRealInputTick := s.priRealTick
        lastExtraActiveTick := s.extTick
        peekSavedPriState := ""
    }
    if IsObject(peekSavedExtraState) {
        isManualExtraDimOn     := peekSavedExtraState.manualAll
        isAutoExtraDimmed      := peekSavedExtraState.autoAny
        manualExtraMonSet      := peekSavedExtraState.manualSet
        extraMonDimmedSet      := peekSavedExtraState.autoSet
        extraMonPreDimSet      := peekSavedExtraState.preSet
        extraMonLastActiveTick := peekSavedExtraState.ticks
        peekSavedExtraState    := ""
    }

    peekBypass := true
    try {
        if (peekSavedPrimary > 0) {
            StartPrimaryOverlayFade(peekSavedPrimary)
        }
        if (peekSavedExtra > 0) {
            StartExtraFade(peekSavedExtra)
        }
    } finally {
        peekBypass := false
    }
    peekSavedPrimary := 0
    peekSavedExtra   := 0
    isPeekActive     := false
    UpdateCursorVisibility()

    ; Resync idle baselines before re-enabling idle/wake checks so releasing Peek never counts as wake input
    ClickLatch(&peekLatchL, &peekLatchR)    ; discard clicks made during Peek (the latch bit is system-wide and FastWakePoll only clears it when dimming starts)
    CheckIdleActivity(true)
    FastWakePoll(true)
}

RegisterAllHotkeys()
InitHideTrayIcon()    ; [hide-tray] start-up: hides the tray icon if the option is on

; Builds the Hotkeys tab into g / tabs and returns the controls the Apply and Reset code in OpenSettingsGui needs.
BuildHotkeysTab(g, tabs, lay, hotkeysTabIdx, monCount, priIdx, presetsTabIdx, browserTabIdx, zonesTabIdx) {
    global Primary_Dim_Percent, UI_Dark_Mode

    ; --------------------------------------------------------------------------
    ; TAB: HOTKEYS
    ; --------------------------------------------------------------------------
    ; GUI -> logic: Hotkeys tab. Hotkeys.ahk
   tabs.UseTab(hotkeysTabIdx)
    HotkeyCaptureBoxes().Clear()
    hkControlsMap := Map()
    hkY := 46
    hkW := Min(300, lay.ir - 66 - 8 - 192)     ; hotkey box; the Clear button sits right after it

    Loop monCount {
        mIdx := A_Index
        roleLabel := (mIdx = priIdx) ? "Monitor " mIdx " (Primary)" : "Monitor " mIdx
        monDimPct := (mIdx = priIdx) ? Primary_Dim_Percent : GetEffectiveExtraMonDimPercent(mIdx)
        modeDesc  := (monDimPct = 100) ? "Blackout (100%)" : ("Dim (" monDimPct "%)")

        boxHk := AddSectionBox(g, lay.bx, hkY, lay.bw, 62, roleLabel " — " modeDesc, UI_Dark_Mode)
        RegisterGroupTitleTip(boxHk, 260, GetMonitorHoverInfo(mIdx))

        lblHk := g.AddText("x42 y" (hkY + 28) " w144 +0x100", "Toggle Dim / Blackout")
        hkCtrl := CreateKeyCaptureControl(g, 192, hkY + 25, hkW, GetMonitorHotkeyVar(mIdx), UI_Dark_Mode, "mon", mIdx)
        btnClr := g.AddButton("x" (192 + hkW + 8) " y" (hkY + 24) " w66 h24", "Clear")

        StyleControlTheme(lblHk, UI_Dark_Mode)
        StyleControlTheme(btnClr, UI_Dark_Mode)

        hkTip := "Click and press a key or shortcut to toggle Dim / Blackout on Monitor " mIdx " using its configured Dim Level slider. The same key can be used on several monitors to toggle them together."
        RegisterTip(lblHk, hkTip)
        RegisterTip(hkCtrl, hkTip)

        btnClr.OnEvent("Click", MakeClearHotkeyCallback(hkCtrl, "mon", mIdx))

        hkControlsMap[mIdx] := hkCtrl
        hkY += 70
    }

    ; --- Utility hotkeys: empty = predefined default ---
    UtilityHkCtrls.Clear()
    boxUtil := AddSectionBox(g, lay.bx, hkY, lay.bw, 28 + 6 * 34 + 40, "Utility Hotkeys", UI_Dark_Mode)
    utilY := hkY + 28
    for utilItem in [["OpenSettings", "Open Settings", "Left Ctrl+Left Alt+S"]
                   , ["CursorRestore", "Restore Cursor", "Left Ctrl+Left Alt+C"]
                   , ["Diagnostics", "Diagnostic Report", "Left Ctrl+Left Alt+H"]
                   , ["DevReload", "Reload Script", "Left Ctrl+Left Alt+R"]
                   , ["Peek", "Peek (hold)", ""]
                   , ["ToggleAll", "Toggle All Monitors", ""]] {
        lblU := g.AddText("x42 y" (utilY + 3) " w144 +0x100", utilItem[2])
        hkU := CreateKeyCaptureControl(g, 192, utilY, hkW, GetUtilityHotkeyVar(utilItem[1]), UI_Dark_Mode, "util", utilItem[1])
        btnU := g.AddButton("x" (192 + hkW + 8) " y" (utilY - 1) " w66 h24", "Clear")
        StyleControlTheme(lblU, UI_Dark_Mode)
        StyleControlTheme(hkU, UI_Dark_Mode)
        StyleControlTheme(btnU, UI_Dark_Mode)
        tipU := (utilItem[1] = "Peek")
            ? "Hold this key to undim every screen. When you let go, the screens dim again at once (no waiting for the idle timer). Leave empty to turn Peek off."
            : (utilItem[1] = "ToggleAll")
            ? "One key that toggles Dim / Blackout on every monitor at once, each with its own Dim Level. If any monitor is dimmed, it wakes them. Leave empty to turn it off."
            : "Custom shortcut for " utilItem[2] ". Leave empty to use the default (" utilItem[3] ")."
        RegisterTip(lblU, tipU)
        RegisterTip(hkU, tipU)
        btnU.OnEvent("Click", MakeClearHotkeyCallback(hkU, "util", utilItem[1]))
        AddUtilityHkCtrl(utilItem[1], hkU)
        utilY += 34
    }
   txtUtilHint := g.AddText("x42 y" (utilY + 2) " w" lay.iw " +0x100", "Empty = default (Left Ctrl + Left Alt + S / C / H / R). Right Alt / AltGr is never used.`nPeek and Toggle All Monitors have no default (empty = off).")
    StyleControlTheme(txtUtilHint, UI_Dark_Mode, true)
    hkY += 28 + 6 * 34 + 40 + 8

    btnResetHk := g.AddButton("x28 y" (hkY + 6) " w116 h26", "Reset Defaults")
    StyleControlTheme(btnResetHk, UI_Dark_Mode)
    btnResetHk.OnEvent("Click", (*) => (
          ResetHotkeyControlsToDefault(hkControlsMap),
        ResetUtilityHotkeyControls(),
        MarkSettingsDirty()
    ))

    ; GUI -> logic: Presets tab. Presets.ahk (the tab itself is BuildPresetsTab, in Presets.ahk)
    tabs.UseTab(presetsTabIdx)
    BuildPresetsTab(g, UI_Dark_Mode, presetsTabIdx)
    DebugLogEvent("Settings tab built: Presets (+" SettingsBuildMs() " ms)", "DEBUG")

  ; GUI -> logic: Browser tab. BrowserDimmer.ahk and scripts\Zone Dimming.ahk (BuildBrowserTab, in BrowserDimmer.ahk)
  tabs.UseTab(browserTabIdx)
    BuildBrowserTab(g, UI_Dark_Mode, browserTabIdx, tabs)
    DebugLogEvent("Settings tab built: Browser (+" SettingsBuildMs() " ms)", "DEBUG")

    ; GUI -> logic: Zones tab. scripts\PanelZones.ahk (PanelZones.BuildTab)
    tabs.UseTab(zonesTabIdx)
    PanelZones.BuildTab(g, UI_Dark_Mode)
    DebugLogEvent("Settings tab built: Zones (+" SettingsBuildMs() " ms)", "DEBUG")

    preAutoHwnds := Map()
    for preAutoCtl in g {
        preAutoHwnds[preAutoCtl.Hwnd] := 1
    }
    ; GUI -> logic: Automation tab. scripts\App Automation.ahk
    InitGameAutomation(g, tabs, "Automation")
    DebugLogEvent("Settings tab built: Automation (+" SettingsBuildMs() " ms)", "DEBUG")
    ReflowForeignTabControls(g, preAutoHwnds, false)    ; only hides the stray admin note; the Automation tab places its own controls:
    try GaResizeAutomation(SettingsLayout.bw + 58, 0)

    return {hkControlsMap: hkControlsMap}
}

; ---- moved here from OLED_Engine.ahk ----
AddUtilityHkCtrl(key, ctrl) {
    global UtilityHkCtrls
    UtilityHkCtrls[key] := ctrl
}

ResetUtilityHotkeyControls() {
    global UtilityHkCtrls
    for key, ctrl in UtilityHkCtrls {
        try ctrl.Value := ""
    }
}

CommitUtilityHotkeys() {
    global UtilityHkCtrls
    for key, ctrl in UtilityHkCtrls {
        try SetUtilityHotkeyVar(key, ctrl.Value)
    }
    RegisterAllHotkeys()
}

ApplyLiveHotkeySlot(kind, targetId, newHk) {
    if (kind = "mon") {
        SetMonitorHotkeyVar(targetId, newHk)
    } else if (kind = "util") {
        SetUtilityHotkeyVar(targetId, newHk)
    }
    RegisterAllHotkeys()
}

MakeClearHotkeyCallback(hkCtrl, kind := "", targetId := "") {
    return (*) => (
        hkCtrl.Value := "",
        ApplyLiveHotkeySlot(kind, targetId, ""),
        MarkSettingsDirty()
    )
}

ResetHotkeyControlsToDefault(hkControlsMap) {
    for mIdx, hkCtrl in hkControlsMap {
        hkCtrl.Value := ""
        SetMonitorHotkeyVar(mIdx, "")
    }
    RegisterAllHotkeys()
}

HotkeyCaptureBoxes() {
    static boxes := Map()
    static hooked := false
    if !hooked {
        hooked := true
        OnMessage(0x0201, OnHotkeyBoxClick)    ; WM_LBUTTONDOWN
    }
    return boxes
}

CreateKeyCaptureControl(g, x, y, w, initialHk, darkMode, kind := "", targetId := "") {
    ctrl := g.AddEdit("x" x " y" y " w" w " h24 ReadOnly -WantReturn", initialHk)
    StyleControlTheme(ctrl, darkMode)
    HotkeyCaptureBoxes()[ctrl.Hwnd] := { ctrl: ctrl, kind: kind, id: targetId }
    return ctrl
}

OnHotkeyBoxClick(wParam, lParam, msg, hwnd) {
    boxes := HotkeyCaptureBoxes()
    if !boxes.Has(hwnd) {
        return
    }
    SetTimer(CaptureNextHotkey.Bind(boxes[hwnd]), -10)
    return 0
}

CaptureNextHotkey(slot) {
    static capturing := false
    if capturing {
        return
    }
    capturing := true
    ctrl := slot.ctrl
    prevVal := ctrl.Value
    ctrl.Value := "Press key..."
    UnregisterAllMonitorHotkeys()
    UnregisterAllUtilityHotkeys()
    try {
        ih := InputHook("L0 T5")
        ih.KeyOpt("{All}", "E")
        ih.KeyOpt("{LCtrl}{RCtrl}{LAlt}{RAlt}{LShift}{RShift}{LWin}{RWin}", "-E")
        ih.Start()
        ih.Wait()
        ctrlAlive := false
        try ctrlAlive := !!DllCall("IsWindow", "Ptr", ctrl.Hwnd, "Int")
        if !ctrlAlive {
            return
        }
        if (ih.EndReason != "EndKey" || ih.EndKey = "" || ih.EndKey = "Escape") {
            try ctrl.Value := prevVal
            return
        }
        mods := ""
        if GetKeyState("LCtrl", "P") || GetKeyState("RCtrl", "P")
            mods .= "^"
        if GetKeyState("LAlt", "P") || GetKeyState("RAlt", "P")
            mods .= "!"
        if GetKeyState("LShift", "P") || GetKeyState("RShift", "P")
            mods .= "+"
        if GetKeyState("LWin", "P") || GetKeyState("RWin", "P")
            mods .= "#"
        newHk := mods . ih.EndKey
        try ctrl.Value := newHk
        if (slot.kind = "mon") {
            SetMonitorHotkeyVar(slot.id, newHk)
        } else if (slot.kind = "util") {
            SetUtilityHotkeyVar(slot.id, newHk)
        }
        MarkSettingsDirty()
    } finally {
        RegisterAllHotkeys()
        capturing := false
    }
}
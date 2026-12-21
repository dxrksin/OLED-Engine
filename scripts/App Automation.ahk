#Requires AutoHotkey v2.0

; ==============================================================================
; GAME & G-SYNC AUTOMATION MODULE (AHK v2) - OLED Engine Integrated
; ==============================================================================

if !DirExist(A_ScriptDir "\config") {
    try DirCreate(A_ScriptDir "\config")
}
global AutoIniPath           := A_ScriptDir "\config\AutomationConfig.ini"
global AutoCfg               := Map()
global DraftCfg              := Map()
global AutoUI                := Map()
global HasPendingChanges     := false
global IsGameModeActive      := false
global IsManualTestMode      := false
global ActiveTriggerGame     := ""
global LastAppliedGsyncState := "ON" ; "OFF" or "ON"
global LiveGsyncState        := "Unknown" ; "Enabled", "Disabled", "Unsupported", or "Unknown"
global GsyncStateKnown       := false     ; [gsync-fix] true once the state is CONFIRMED (a profile import succeeded, or a saved state was read)
global GaReopenNote            := ""        ; "Reopened: " / "Not reopened: " (shown for a minute)
global GaReopenNoteUntil       := 0
global GsyncFailReason        := ""        ; short text shown under the status when a switch failed
global GsyncApplyFailed      := false     ; [gsync-fix] true when the last profile import did not work
global GaNvpiPopupSeen       := false
global NvpiPid               := 0
global PendingAction         := ""   ; "", "OFF", or "ON"
global PendingTriggerName    := ""
global ActionDeadline        := 0
global ClosedAppsMap         := Map()
global PickerTipState        := Map()
global GaIconCache           := Map()   ; exe name (lower case) -> small icon handle, filled once per game
global GaIconPathMem         := Map()   ; exe name (lower case) -> last known full path (also saved in [IconPaths])
global GaStatusIconGame      := ""      ; game the status icon currently shows ("" = none)
global GaStatusIconShown     := false

if (A_LineFile = A_ScriptFullPath) {
    StandaloneGui := Gui("+Resize +MinSize554x620", "Display & Game Automation")
    StandaloneGui.SetFont("s9.5", "Segoe UI")
    MainTabs := StandaloneGui.AddTab3("x16 y14 w522 h566 -Wrap", ["Automation"])
    StartGameAutomation()
    InitGameAutomation(StandaloneGui, MainTabs, "Automation")
    StandaloneGui.OnEvent("Size", (g, minMax, w, h) => (minMax != -1) ? (MainTabs.Move(,, w - 32, h - 28), GaResizeAutomation(w, h)) : 0)
    StandaloneGui.OnEvent("Close", (*) => ExitApp())
    StandaloneGui.Show("w554 h594 Center")
}

StartGameAutomation() {
    LoadAutomationConfig()
    SyncDraftFromConfig()
    DetectExternalGsyncState()
    OnMessage(0x0111, GaOnListBoxCommand) ; WM_COMMAND for instant ListBox selection updates
    SetTimer(CheckGameAutomation, 1000)
}

InitGameAutomation(TargetGui, TabControl, TabName := "Automation") {
    global AutoCfg, DraftCfg, AutoUI, GaStatusIconGame

    if (AutoCfg.Count = 0) {
        LoadAutomationConfig()
    }
    if (DraftCfg.Count = 0) {
        SyncDraftFromConfig()
    }
    DetectExternalGsyncState()
    OnMessage(0x0111, GaOnListBoxCommand)

    dark := GaIsDarkMode()
    TabControl.UseTab(TabName)

    if !DraftCfg.Has("GsyncEnabled") {
        DraftCfg["GsyncEnabled"] := false
    }
    if !DraftCfg.Has("ForceClose") {
        DraftCfg["ForceClose"] := false
    }

    ; --- Master Enable, G-Sync Toggle & Live Status ---
    AutoUI["ChkEnabled"] := TargetGui.AddCheckbox("x28 y43 w206 h22 Checked" DraftCfg["Enabled"], "Enable Game Automation")
    AutoUI["ChkEnabled"].OnEvent("Click", OnToggleAutomation)
    GaStyle(AutoUI["ChkEnabled"], dark)
    GaTip(AutoUI["ChkEnabled"], "Master toggle for per-game app close/reopen and optional G-Sync profile switching when trigger games run.")

    AutoUI["ChkGsync"] := TargetGui.AddCheckbox("x28 y69 w206 h22 Checked" DraftCfg["GsyncEnabled"], "Enable G-Sync Automation")
    AutoUI["ChkGsync"].OnEvent("Click", OnToggleGsyncAutomation)
    GaStyle(AutoUI["ChkGsync"], dark)
    GaTip(AutoUI["ChkGsync"], "When enabled, switches G-Sync OFF when a trigger game starts and back ON when it exits. Turn off to use app close/reopen automation without changing G-Sync.")

    AutoUI["TxtStatus"] := TargetGui.AddText("x242 y44 w166 h20 Left +0x100 +0x200 -Wrap", GetAutomationStatusText())
    GaStyleStatusLabel()

    AutoUI["TxtGsyncControl"] := TargetGui.AddText("x242 y70 w166 h20 Left +0x100 +0x200 -Wrap", GetGsyncControlStatusText())
    GaStyle(AutoUI["TxtGsyncControl"], dark, true)

    AutoUI["TxtCountdown"] := TargetGui.AddText("x242 y94 w282 h16 Left +0x100 +0x200 -Wrap", GetCountdownStatusText())
    GaStyle(AutoUI["TxtCountdown"], dark, true)

    ; G-Sync badge: vertically centered between both toggle rows and flush with the right edge (x418 + 106 = 524).
    AutoUI["PicBadge"] := TargetGui.AddText("x418 y55 w106 h24 +0x100 +0xE", "")
    GaTip(AutoUI["PicBadge"], "G-Sync state as last applied by OLED Engine. Green = ON, red = OFF, grey = not available.")
    GaUpdateGsyncBadge(true)

    ; Small icon of the running trigger game, directly after the status text (hidden until Game Mode is active)
    AutoUI["PicGame"] := TargetGui.AddText("x386 y43 w22 h22 +0x3 Hidden", "")
    GaStatusIconGame := ""
    GaSyncStatusIcon()

    ; --- NVIDIA Profile Inspector & .nip Paths ---
    AutoUI["BoxNpi"] := GaSectionBox(TargetGui, 28, 116, 496, 142, "NVIDIA Profile Inspector && G-Sync Profiles", dark)

    lblNpi := TargetGui.AddText("x42 y138 w74 h20 +0x100 -Wrap", "NPI.exe")
    AutoUI["EdtNpi"] := TargetGui.AddEdit("x118 y134 w312 h24 -Multi ReadOnly", DraftCfg["NpiExe"])
    AutoUI["BtnNpi"] := TargetGui.AddButton("x436 y134 w74 h24", "Browse")
    AutoUI["BtnNpi"].OnEvent("Click", (*) => BrowseFileSetting("NpiExe", "EdtNpi", "Select nvidiaProfileInspector.exe", "Executables (*.exe)"))

    lblOff := TargetGui.AddText("x42 y167 w74 h20 +0x100 -Wrap", "G-Sync Off")
    AutoUI["EdtNipOff"] := TargetGui.AddEdit("x118 y163 w312 h24 -Multi ReadOnly", DraftCfg["NipOff"])
    AutoUI["BtnOff"] := TargetGui.AddButton("x436 y163 w74 h24", "Browse")
    AutoUI["BtnOff"].OnEvent("Click", (*) => BrowseFileSetting("NipOff", "EdtNipOff", "Select G-Sync OFF Profile", "NVIDIA Profiles (*.nip)"))

    lblOn := TargetGui.AddText("x42 y196 w74 h20 +0x100 -Wrap", "G-Sync On")
    AutoUI["EdtNipOn"] := TargetGui.AddEdit("x118 y192 w312 h24 -Multi ReadOnly", DraftCfg["NipOn"])
    AutoUI["BtnOn"] := TargetGui.AddButton("x436 y192 w74 h24", "Browse")
    AutoUI["BtnOn"].OnEvent("Click", (*) => BrowseFileSetting("NipOn", "EdtNipOn", "Select G-Sync ON Profile", "NVIDIA Profiles (*.nip)"))

    AutoUI["TxtGuideHint"] := TargetGui.AddText("x42 y226 w332 h20 +0x100 -Wrap", "Need .nip files? Export G-Sync Off && On in NVPI.")
    AutoUI["BtnGuide"] := TargetGui.AddButton("x380 y222 w130 h24", "Setup Guide")
    AutoUI["BtnGuide"].OnEvent("Click", (*) => OpenNvpiGuidePopup())

    for c in [lblNpi, AutoUI["EdtNpi"], AutoUI["BtnNpi"], lblOff, AutoUI["EdtNipOff"], AutoUI["BtnOff"], lblOn, AutoUI["EdtNipOn"], AutoUI["BtnOn"], AutoUI["BtnGuide"]] {
        GaStyle(c, dark)
    }
    GaStyle(AutoUI["TxtGuideHint"], dark, true)

    tipNpi := "Path to nvidiaProfileInspector.exe. Used in the background to import your G-Sync ON and OFF .nip profiles."
    tipOff := "NVIDIA Profile Inspector (.nip) profile with G-Sync disabled. Automatically imported when any Trigger Game launches."
    tipOn  := "NVIDIA Profile Inspector (.nip) profile with G-Sync enabled. Automatically imported after all Trigger Games exit."

    GaTip(lblNpi, tipNpi)
    GaTip(AutoUI["EdtNpi"], tipNpi)
    GaTip(lblOff, tipOff)
    GaTip(AutoUI["EdtNipOff"], tipOff)
    GaTip(lblOn, tipOn)
    GaTip(AutoUI["EdtNipOn"], tipOn)
    GaTip(AutoUI["BtnGuide"], "Open a step-by-step guide on creating G-Sync OFF and G-Sync ON .nip profiles in NVIDIA Profile Inspector.")

    ; --- Dual Lists: Trigger Games (Left) & Per-Game Close/Reopen Apps (Right) ---
    AutoUI["BoxGames"] := GaSectionBox(TargetGui, 28, 268, 244, 190, DraftCfg["GsyncEnabled"] ? "Trigger Games (G-Sync Off)" : "Trigger Games", dark)
    AutoUI["LbGames"]        := TargetGui.AddListBox("x40 y290 w220 h128 Sort +VScroll", DraftCfg["TriggerGames"])
    AutoUI["BtnPickGame"]    := TargetGui.AddButton("x40 y424 w60 h24", "Running")
    AutoUI["BtnAddGameFile"] := TargetGui.AddButton("x106 y424 w42 h24", "Add")
    AutoUI["BtnRemGame"]     := TargetGui.AddButton("x154 y424 w56 h24", "Remove")
    AutoUI["BtnResetGames"]  := TargetGui.AddButton("x216 y424 w44 h24", "Reset")

    AutoUI["LbGames"].OnEvent("Change", OnTriggerGameSelected)
    AutoUI["LbGames"].OnEvent("DoubleClick", OnTriggerGameSelected)
    AutoUI["BtnPickGame"].OnEvent("Click", (*) => OpenProcessPicker("TriggerGames"))
    AutoUI["BtnAddGameFile"].OnEvent("Click", (*) => AddExeFromFile("TriggerGames"))
    AutoUI["BtnRemGame"].OnEvent("Click", (*) => RemoveSelectedTriggerGame())
    AutoUI["BtnResetGames"].OnEvent("Click", (*) => ResetAllTriggerGames())

    AutoUI["BoxApps"] := GaSectionBox(TargetGui, 280, 268, 244, 190, "Close on Start / Reopen on Exit", dark)
    AutoUI["LbApps"]        := TargetGui.AddListBox("x292 y290 w220 h128 Sort +VScroll", [])
    AutoUI["BtnPickApp"]    := TargetGui.AddButton("x292 y424 w60 h24", "Running")
    AutoUI["BtnAddAppFile"] := TargetGui.AddButton("x358 y424 w42 h24", "Add")
    AutoUI["BtnRemApp"]     := TargetGui.AddButton("x406 y424 w56 h24", "Remove")
    AutoUI["BtnResetApps"]  := TargetGui.AddButton("x468 y424 w44 h24", "Reset")

    AutoUI["BtnPickApp"].OnEvent("Click", (*) => OpenProcessPicker("CloseApps"))
    AutoUI["BtnAddAppFile"].OnEvent("Click", (*) => AddExeFromFile("CloseApps"))
    AutoUI["BtnRemApp"].OnEvent("Click", (*) => RemoveSelectedGameApp())
    AutoUI["BtnResetApps"].OnEvent("Click", (*) => ResetAllGameApps())

    for c in [
        AutoUI["LbGames"], AutoUI["BtnPickGame"], AutoUI["BtnAddGameFile"], AutoUI["BtnRemGame"], AutoUI["BtnResetGames"],
        AutoUI["LbApps"], AutoUI["BtnPickApp"], AutoUI["BtnAddAppFile"], AutoUI["BtnRemApp"], AutoUI["BtnResetApps"]
    ] {
        GaStyle(c, dark)
    }
    GaTip(AutoUI["LbGames"], "Click or select a trigger game to view and edit the apps closed/reopened for that game.")
    GaTip(AutoUI["BtnResetGames"], "Clear all trigger games and their linked app lists. Click Apply in OLED Engine to save.")
    GaTip(AutoUI["LbApps"], "Apps closed on start and reopened on exit for the currently selected trigger game. Click Apply in OLED Engine to save.")
    GaTip(AutoUI["BtnResetApps"], "Clear all apps in the Close on Start / Reopen on Exit list for the selected game. Click Apply in OLED Engine to save.")

    ; --- Exit Grace Delay & Manual Test Buttons ---
    AutoUI["BoxTiming"] := GaSectionBox(TargetGui, 28, 468, 496, 82, "Timing && Manual Test", dark)
    AutoUI["LblDelay"] := TargetGui.AddText("x42 y493 w128 h20 +0x100 -Wrap", "Switch Delay (s)")
    AutoUI["EdtDelay"] := TargetGui.AddEdit("x174 y489 w52 h24 Number")
    AutoUI["UdDelay"]  := TargetGui.AddUpDown("Range0-300", DraftCfg["ExitDelaySec"])
    AutoUI["EdtDelay"].OnEvent("Change", OnDelayChanged)

    AutoUI["BtnTestOff"] := TargetGui.AddButton("x254 y489 w124 h24", "Test Game Mode")
    AutoUI["BtnTestOff"].OnEvent("Click", (*) => EnterGameMode(true, GetSelectedOrActiveGameLabel()))

    AutoUI["BtnTestOn"] := TargetGui.AddButton("x386 y489 w124 h24", "Test Restore")
    AutoUI["BtnTestOn"].OnEvent("Click", (*) => ExitGameMode(true))

    ; Second row of the Timing box, right under Switch Delay
    force := TargetGui.AddCheckbox("x42 y517 w206 h20 Checked" DraftCfg["ForceClose"], "Force close apps")
    AutoUI["ChkForceClose"] := force
    force.OnEvent("Click", OnToggleForceClose)
    GaStyle(force, dark)
    GaTip(force, "Off by default. Allow forced termination of apps and helpers that remain after a close request. Unsaved work may be lost.")

    for c in [AutoUI["LblDelay"], AutoUI["EdtDelay"], AutoUI["BtnTestOff"], AutoUI["BtnTestOn"]] {
        GaStyle(c, dark)
    }

    ; Small hint along the very bottom (only when not running as Administrator)
    if (!A_IsAdmin) {
        AutoUI["TxtAdminWarn"] := TargetGui.AddText("x28 y556 w496 h18 +0x100 -Wrap", "Tip: for G-Sync switching to work reliably, run OLED Engine as administrator.")
        GaStyle(AutoUI["TxtAdminWarn"], dark, true)
    }
    GaTip(AutoUI["EdtDelay"], "Seconds to wait before switching: after a trigger game opens (G-Sync OFF) and after it closes (G-Sync ON). The badge shows a countdown.")
    GaTip(AutoUI["BtnTestOff"], "Immediately enters game mode (closes selected game's apps and switches G-Sync OFF if enabled).")
    GaTip(AutoUI["BtnTestOn"], "Immediately exits game mode, restores G-Sync ON (if enabled), and reopens closed apps.")

    AutoUI["GsyncControls"] := [
        AutoUI["BoxNpi"],
        lblNpi, AutoUI["EdtNpi"], AutoUI["BtnNpi"],
        lblOff, AutoUI["EdtNipOff"], AutoUI["BtnOff"],
        lblOn, AutoUI["EdtNipOn"], AutoUI["BtnOn"],
        AutoUI["TxtGuideHint"], AutoUI["BtnGuide"]
    ]

    AutoUI["LinkedControls"] := [
        AutoUI["ChkGsync"],
        AutoUI["ChkForceClose"],
        AutoUI["LbGames"], AutoUI["BtnPickGame"], AutoUI["BtnAddGameFile"], AutoUI["BtnRemGame"], AutoUI["BtnResetGames"],
        AutoUI["LbApps"], AutoUI["BtnPickApp"], AutoUI["BtnAddAppFile"], AutoUI["BtnRemApp"], AutoUI["BtnResetApps"],
        AutoUI["LblDelay"], AutoUI["EdtDelay"], AutoUI["UdDelay"], AutoUI["BtnTestOff"], AutoUI["BtnTestOn"]
    ]

    SelectInitialTriggerGame()
    UpdateAutomationControlsState()

    TabControl.UseTab()
    SetTimer(CheckGameAutomation, 1000)
}

; Call GaApplyAutomation() (or ApplyAutomationChanges()) from the main OLED Engine Apply handler

ApplyAutomationChanges() {
    global AutoCfg, DraftCfg, AutoUI, HasPendingChanges, IsGameModeActive, PendingAction, PendingTriggerName, ActionDeadline

    if (DraftCfg.Count = 0) {
        return
    }

    if AutoUI.Has("EdtDelay") && IsNumber(AutoUI["EdtDelay"].Value) {
        DraftCfg["ExitDelaySec"] := Max(0, Integer(Float(AutoUI["EdtDelay"].Value)))
    }

    AutoCfg := Map(
        "Enabled", DraftCfg["Enabled"],
        "ForceClose", DraftCfg.Has("ForceClose") ? DraftCfg["ForceClose"] : false,
        "GsyncEnabled", DraftCfg.Has("GsyncEnabled") ? DraftCfg["GsyncEnabled"] : true,
        "ExitDelaySec", DraftCfg["ExitDelaySec"],
        "NpiExe", DraftCfg["NpiExe"],
        "NipOff", DraftCfg["NipOff"],
        "NipOn", DraftCfg["NipOn"],
        "TriggerGames", DraftCfg["TriggerGames"].Clone(),
        "PerGameApps", Map()
    )
    for k, arr in DraftCfg["PerGameApps"] {
        AutoCfg["PerGameApps"][k] := arr.Clone()
    }

    SaveAutomationConfig()
    HasPendingChanges := false

    if (!AutoCfg["Enabled"]) {
        PendingAction := ""
        PendingTriggerName := ""
        ActionDeadline := 0
        if (IsGameModeActive) {
            ExitGameMode(false)
        }
    }

    UpdateAutomationControlsState()
    GaLog("Game Automation settings applied.")
}

; Throws away unsaved Automation tab edits (Cancel / close): the draft goes back to the saved config
DiscardAutomationDraft() {
    SyncDraftFromConfig()
}

SyncDraftFromConfig() {
    global AutoCfg, DraftCfg, HasPendingChanges
    DraftCfg := Map(
        "Enabled", AutoCfg["Enabled"],
        "ForceClose", AutoCfg.Has("ForceClose") ? AutoCfg["ForceClose"] : false,
        "GsyncEnabled", AutoCfg.Has("GsyncEnabled") ? AutoCfg["GsyncEnabled"] : true,
        "ExitDelaySec", AutoCfg["ExitDelaySec"],
        "NpiExe", AutoCfg["NpiExe"],
        "NipOff", AutoCfg["NipOff"],
        "NipOn", AutoCfg["NipOn"],
        "TriggerGames", AutoCfg["TriggerGames"].Clone(),
        "PerGameApps", Map()
    )
    for k, arr in AutoCfg["PerGameApps"] {
        DraftCfg["PerGameApps"][k] := arr.Clone()
    }
    HasPendingChanges := false
}

MarkAutomationDirty() {
    global HasPendingChanges
    HasPendingChanges := true

    for fnName in ["MarkDirty", "SetDirty", "EnableApplyButton", "UpdateApplyState", "OnSettingChanged", "MarkSettingsDirty"] {
        try {
            fn := %fnName%
            if IsSet(fn) {
                fn()
                break
            }
        }
    }
}

GaOnListBoxCommand(wParam, lParam, msg, hwnd) {
    global AutoUI
    hasAutoUI := false
    try hasAutoUI := IsSet(AutoUI) && IsObject(AutoUI) && AutoUI.Has("LbGames")
    if !hasAutoUI {
        return
    }
    lbHwnd := 0
    try lbHwnd := AutoUI["LbGames"].Hwnd
    if (lbHwnd && lParam = lbHwnd) {
        notifyCode := (wParam >> 16) & 0xFFFF
        if (notifyCode = 1 || notifyCode = 2) { ; LBN_SELCHANGE or LBN_DBLCLK
            SetTimer(OnTriggerGameSelected, -1)
        }
    }
}

GaStyleStatusLabel() {
    global AutoUI, AutoCfg, LastAppliedGsyncState, IsGameModeActive
    if !AutoUI.Has("TxtStatus") {
        return
    }

    dark := GaIsDarkMode()
    if (AutoCfg.Has("Enabled") && !AutoCfg["Enabled"]) {
        GaStyle(AutoUI["TxtStatus"], dark, true)
        return
    }

    gsyncOn := AutoCfg.Has("GsyncEnabled") ? !!AutoCfg["GsyncEnabled"] : true
    GaStyle(AutoUI["TxtStatus"], dark, false)
    if (!gsyncOn) {
        colorHex := IsGameModeActive ? "6EE7B7" : (dark ? "D4D4D8" : "374151")
    } else {
        colorHex := (LastAppliedGsyncState = "OFF") ? "F28B82" : "6EE7B7"
    }
    try {
        AutoUI["TxtStatus"].Opt("c" colorHex)
        AutoUI["TxtStatus"].Redraw()
    }
}

GetSelectedTriggerGame() {
    global AutoUI, DraftCfg
    if AutoUI.Has("LbGames") {
        idx := AutoUI["LbGames"].Value
        if (idx && idx <= DraftCfg["TriggerGames"].Length) {
            txt := Trim(AutoUI["LbGames"].Text)
            if (txt != "") {
                return txt
            }
        }
    }
    return (DraftCfg["TriggerGames"].Length > 0) ? DraftCfg["TriggerGames"][1] : ""
}

GetSelectedOrActiveGameLabel() {
    sel := GetSelectedTriggerGame()
    return (sel != "") ? sel : "Manual Test"
}

SelectInitialTriggerGame() {
    global DraftCfg, AutoUI
    if (DraftCfg["TriggerGames"].Length > 0) {
        chosen := ""
        if AutoUI.Has("LbGames") {
            try {
                AutoUI["LbGames"].Choose(1)
                chosen := Trim(AutoUI["LbGames"].Text)
            }
        }
        SetActiveGameEditor(chosen != "" ? chosen : DraftCfg["TriggerGames"][1])
    } else {
        SetActiveGameEditor("")
    }
}

OnTriggerGameSelected(*) {
    global AutoUI
    if !AutoUI.Has("LbGames") {
        return
    }
    chosen := Trim(AutoUI["LbGames"].Text)
    if (chosen != "") {
        SetActiveGameEditor(chosen)
    }
}

SetActiveGameEditor(gameExe) {
    global DraftCfg, AutoUI
    key := StrLower(Trim(gameExe))

    if (key != "" && !DraftCfg["PerGameApps"].Has(key)) {
        DraftCfg["PerGameApps"][key] := []
    }

    if AutoUI.Has("LbApps") {
        try {
            AutoUI["LbApps"].Delete()
            if (key != "" && DraftCfg["PerGameApps"].Has(key)) {
                AutoUI["LbApps"].Add(DraftCfg["PerGameApps"][key])
            }
        }
    }
}

GaResizeAutomation(guiW, guiH) {
    global AutoUI
    if !AutoUI.Has("BoxNpi") {
        return
    }

    contentW := Max(496, guiW - 58)
    rightEdge := 28 + contentW
    timingY := Max(468, guiH - 156)
    listBoxH := Max(190, timingY - 278)
    listH := listBoxH - 62
    listBtnY := 268 + listBoxH - 34
    ; Both list boxes get exactly the same width. If the width left over for the gap is odd, the gap grows by one pixel (never one box),
    ; and the right box is anchored to the right edge, so the pair always spans the full content width and is centred.
    colW := Floor((contentW - 8) / 2)
    rightColX := rightEdge - colW

    try {
        statusW := Max(120, rightEdge - 242 - 116)
        AutoUI["TxtStatus"].Move(242, 44, statusW)
        if AutoUI.Has("PicBadge") {
            AutoUI["PicBadge"].Move(rightEdge - 106, 55)
        }
        if AutoUI.Has("TxtGsyncControl") {
            AutoUI["TxtGsyncControl"].Move(242, 70, statusW)
        }
        if AutoUI.Has("TxtCountdown") {
            AutoUI["TxtCountdown"].Move(242, 94, rightEdge - 242)
        }
        GaPlaceStatusIcon()
        if AutoUI.Has("TxtAdminWarn") {
            AutoUI["TxtAdminWarn"].Move(28, timingY + 92, contentW)
        }

        AutoUI["BoxNpi"].Move(,, contentW)
        edtW := contentW - 184
        btnX := rightEdge - 88
        AutoUI["EdtNpi"].Move(,, edtW)
        AutoUI["BtnNpi"].Move(btnX)
        AutoUI["EdtNipOff"].Move(,, edtW)
        AutoUI["BtnOff"].Move(btnX)
        AutoUI["EdtNipOn"].Move(,, edtW)
        AutoUI["BtnOn"].Move(btnX)
        AutoUI["TxtGuideHint"].Move(,, contentW - 164)
        AutoUI["BtnGuide"].Move(rightEdge - 144)

        innerW := colW - 24
        btnGap := 6
        availW := innerW - (btnGap * 3)
        pickW := Round(availW * 0.30)
        addW := Round(availW * 0.21)
        remW := Round(availW * 0.27)
        resetW := availW - pickW - addW - remW    ; absorbs rounding so the right edge matches the listbox

        leftBtnX := 40
        AutoUI["BoxGames"].Move(,, colW, listBoxH)
        AutoUI["LbGames"].Move(,, innerW, listH)
        AutoUI["BtnPickGame"].Move(leftBtnX, listBtnY, pickW)
        AutoUI["BtnAddGameFile"].Move(leftBtnX + pickW + btnGap, listBtnY, addW)
        AutoUI["BtnRemGame"].Move(leftBtnX + pickW + addW + btnGap * 2, listBtnY, remW)
        AutoUI["BtnResetGames"].Move(leftBtnX + pickW + addW + remW + btnGap * 3, listBtnY, resetW)

        rightBtnX := rightColX + 12
        AutoUI["BoxApps"].Move(rightColX,, colW, listBoxH)
        AutoUI["LbApps"].Move(rightBtnX,, innerW, listH)
        AutoUI["BtnPickApp"].Move(rightBtnX, listBtnY, pickW)
        AutoUI["BtnAddAppFile"].Move(rightBtnX + pickW + btnGap, listBtnY, addW)
        AutoUI["BtnRemApp"].Move(rightBtnX + pickW + addW + btnGap * 2, listBtnY, remW)
        AutoUI["BtnResetApps"].Move(rightBtnX + pickW + addW + remW + btnGap * 3, listBtnY, resetW)

        AutoUI["BoxTiming"].Move(, timingY, contentW)
        AutoUI["LblDelay"].Move(, timingY + 25)
        AutoUI["EdtDelay"].Move(, timingY + 21)
        AutoUI["UdDelay"].Move(, timingY + 21)
        AutoUI["BtnTestOn"].Move(rightEdge - 138, timingY + 21)
        AutoUI["BtnTestOff"].Move(rightEdge - 270, timingY + 21)
        AutoUI["ChkForceClose"].Move(42, timingY + 49, 206)
    }
}

UpdateAutomationControlsState() {
    global DraftCfg, AutoUI
    enabled := !!(DraftCfg.Has("Enabled") && DraftCfg["Enabled"])
    gsyncOn := enabled && (!DraftCfg.Has("GsyncEnabled") || !!DraftCfg["GsyncEnabled"])

    ; [flicker-fix] same no-erase enable / disable as every other tab (SetControlsEnabled in Theme.ahk)
    if AutoUI.Has("LinkedControls") {
        SetControlsEnabled(AutoUI["LinkedControls"], enabled)
    }
    if AutoUI.Has("GsyncControls") {
        SetControlsEnabled(AutoUI["GsyncControls"], gsyncOn)
    }
    if AutoUI.Has("BoxGames") {
        wantTitle := (!DraftCfg.Has("GsyncEnabled") || !!DraftCfg["GsyncEnabled"]) ? "Trigger Games (G-Sync Off)" : "Trigger Games"
        if (AutoUI["BoxGames"].Text != wantTitle) {
            AutoUI["BoxGames"].Text := wantTitle
        }
    }
    RefreshStatusLabels()
}

OpenNvpiGuidePopup() {
    dark := GaIsDarkMode()
    Guide := Gui(, "NVPI G-Sync Profile Setup Guide")
    try {
        fnTheme := %("ApplyGuiTheme")%
        fnTheme(Guide, dark)
    } catch {
        Guide.SetFont("s9.5", "Segoe UI")
    }
    Guide.MarginX := 16
    Guide.MarginY := 14

    GaSectionBox(Guide, 16, 12, 488, 86, "1. Select NVIDIA Profile Inspector", dark)
    t1 := Guide.AddText("x30 y35 w460 h56 +0x100",
        "Download NVIDIA Profile Inspector (NVPI) and browse to nvidiaProfileInspector.exe in the 'NPI.exe' field so OLED Engine can switch profiles silently.")

    GaSectionBox(Guide, 16, 106, 488, 148, "2. Create 'G-Sync OFF' Profile (.nip)", dark)
    t2 := Guide.AddText("x30 y129 w460 h118 +0x100",
        "- Open NVPI (stay on _GLOBAL_DRIVER_PROFILE / Base Profile).`n"
        "- Under '2 - Sync and Refresh', set GSYNC - Global Mode & Global Feature to Off.`n"
        "- Click 'Apply changes' (top right), then click Export (green up-arrow) -> 'Export current profile only' and save as Gsync OFF.nip.`n"
        "- Browse to that file in the 'G-Sync OFF' field.")

    GaSectionBox(Guide, 16, 262, 488, 148, "3. Create 'G-Sync ON' Profile (.nip)", dark)
    t3 := Guide.AddText("x30 y285 w460 h118 +0x100",
        "- Back in NVPI, set GSYNC - Global Mode & Global Feature back to On / Fullscreen and Windowed (your normal G-Sync setting).`n"
        "- Click 'Apply changes', then click Export -> 'Export current profile only' again and save as Gsync ON.nip.`n"
        "- Browse to that file in the 'G-Sync ON' field.")

    tAdmin := Guide.AddText("x18 y422 w366 h36 +0x100", "Tip: Enable 'Run as admin' on the Presets tab so profile switches apply without UAC prompts.")
    BtnOk := Guide.AddButton("x400 y426 w104 h28 Default", "Got It")
    BtnOk.OnEvent("Click", (*) => Guide.Destroy())
    Guide.OnEvent("Escape", (*) => Guide.Destroy())
    Guide.OnEvent("Close", (*) => Guide.Destroy())

    for c in [t1, t2, t3, tAdmin, BtnOk] {
        GaStyle(c, dark)
    }

    Guide.Show("w520 h472 Center Hide")
    try DllCall("AnimateWindow", "Ptr", Guide.Hwnd, "UInt", 180, "UInt", 0x40000 | 0x4 | 0x20000)
    Guide.Show("Center")
}

; ==============================================================================
; CORE AUTOMATION LOOP, COUNTDOWN & REAL G-SYNC PROFILE STATE
; ==============================================================================
DetectExternalGsyncState(force := false) {
    global LastAppliedGsyncState, LiveGsyncState, AutoIniPath, GsyncStateKnown
    static lastProbeTick := 0

    if (!force && lastProbeTick > 0 && (A_TickCount - lastProbeTick) < 15000) {
        return LastAppliedGsyncState
    }
    lastProbeTick := A_TickCount

    detected := QueryDriverGsyncState()
    if (detected = "ON" || detected = "OFF") {
        GsyncStateKnown := true
        LiveGsyncState := (detected = "ON") ? "Enabled" : "Disabled"
        if (LastAppliedGsyncState != detected) {
            LastAppliedGsyncState := detected
            try IniWrite(detected, AutoIniPath, "State", "LastGsyncState")
        }
        return detected
    }

    if (!GsyncStateKnown && WinExist("NVIDIA Profile Inspector")) {    ; [gsync-fix] the window text is only a hint: it must never overrule a confirmed state
        try {
            txt := WinGetText("NVIDIA Profile Inspector")
            if (txt ~= "i)GSYNC(?:\s*-\s*|\s+)Global\s*(Mode|Feature)[^\r\n]*\b(Off|Disabled)\b") {
                LiveGsyncState := "Disabled"
                LastAppliedGsyncState := "OFF"
                GsyncStateKnown := true
                try IniWrite("OFF", AutoIniPath, "State", "LastGsyncState")
                return "OFF"
            }
            if (txt ~= "i)GSYNC(?:\s*-\s*|\s+)Global\s*(Mode|Feature)[^\r\n]*\b(On|Fullscreen|Windowed)\b") {
                LiveGsyncState := "Enabled"
                LastAppliedGsyncState := "ON"
                GsyncStateKnown := true
                try IniWrite("ON", AutoIniPath, "State", "LastGsyncState")
                return "ON"
            }
        }
    }

    ; No live reading available: always mirror the last state that was really applied / saved.
    ; (Before, this only ran once, so the label stayed stuck on its first value forever.)
    if (LiveGsyncState != "Unsupported" && GsyncStateKnown) {
        LiveGsyncState := (LastAppliedGsyncState = "OFF") ? "Disabled" : "Enabled"
    }
    return LastAppliedGsyncState
}

QueryDriverGsyncState() {
    return ""
}

GetLiveGsyncLabel() {
    global LiveGsyncState, LastAppliedGsyncState, GsyncStateKnown, GsyncApplyFailed
    if GsyncApplyFailed {
        return "G-Sync: Switch Failed"
    }
    if !GsyncStateKnown {
        return "G-Sync: Unknown"
    }
    if (LiveGsyncState = "Enabled" || LiveGsyncState = "Disabled" || LiveGsyncState = "Unsupported") {
        return "G-Sync: " LiveGsyncState
    }
    return "G-Sync: " ((LastAppliedGsyncState = "OFF") ? "Disabled" : "Enabled")
}

GetGsyncControlStatusText() {
    global DraftCfg, AutoCfg, AutoUI, IsGameModeActive, ActiveTriggerGame
    gsyncAutoOn := false
    if (IsSet(AutoUI) && IsObject(AutoUI) && AutoUI.Has("ChkGsync")) {
        try {
            gsyncAutoOn := !!AutoUI["ChkGsync"].Value
        } catch {
            gsyncAutoOn := (IsSet(AutoCfg) && IsObject(AutoCfg) && AutoCfg.Has("GsyncEnabled")) ? !!AutoCfg["GsyncEnabled"] : true
        }
    } else if (IsSet(DraftCfg) && IsObject(DraftCfg) && DraftCfg.Has("GsyncEnabled")) {
        gsyncAutoOn := !!DraftCfg["GsyncEnabled"]
    } else {
        gsyncAutoOn := (IsSet(AutoCfg) && IsObject(AutoCfg) && AutoCfg.Has("GsyncEnabled")) ? !!AutoCfg["GsyncEnabled"] : true
    }
    if (IsGameModeActive && ActiveTriggerGame != "") {
        return "Game Mode: " ((StrLen(ActiveTriggerGame) > 28) ? SubStr(ActiveTriggerGame, 1, 25) "..." : ActiveTriggerGame)
    }
    return gsyncAutoOn ? "G-Sync Control: On" : "G-Sync Control: Off"
}

GetAutomationStatusText() {
    return GetLiveGsyncLabel()    ; [ui-fix] only the state here; the long "Game Mode (name)" text was cut off, it now sits on the line below
}

GaFailText() {
    global GsyncApplyFailed, GsyncFailReason, GaReopenNote, GaReopenNoteUntil
    if !GsyncApplyFailed {
        if (GaReopenNote != "" && A_TickCount < GaReopenNoteUntil) {
            return (StrLen(GaReopenNote) > 44) ? SubStr(GaReopenNote, 1, 41) "..." : GaReopenNote
        }
        return ""
    }
    r := (GsyncFailReason != "") ? GsyncFailReason : "see Debug Log"
    return "Why: " ((StrLen(r) > 40) ? SubStr(r, 1, 37) "..." : r)
}

GetCountdownStatusText() {
    global AutoCfg, PendingAction, ActionDeadline
    if (!AutoCfg.Has("Enabled") || !AutoCfg["Enabled"]) {
        return ""
    }
    if (PendingAction = "" || ActionDeadline <= 0) {
        return GaFailText()
    }
    rem := Ceil((ActionDeadline - A_TickCount) / 1000)
    if (rem <= 0) {
        return ""
    }
    gsyncOn := AutoCfg.Has("GsyncEnabled") ? !!AutoCfg["GsyncEnabled"] : true
    if (!gsyncOn) {
        return (PendingAction = "OFF") ? ("Starting Game Mode in " rem "s") : ("Reopening apps in " rem "s")
    }
    return GaFailText()    ; the badge on the right already counts down ("ON in 6s"): no second line saying the same
}

; Text of an Automation tab control, or "" when the window is closed (the control no longer exists)
GaCtlText(key) {
    global AutoUI
    try return AutoUI[key].Text
    return ""
}

RefreshStatusLabels() {
    global AutoUI
    ; [gsync-fix] compare with what the control really shows (the old static copies went stale when Settings was rebuilt)
    GaUpdateGsyncBadge()
    if AutoUI.Has("TxtStatus") {
        newStatus := GetAutomationStatusText()
        if (newStatus != GaCtlText("TxtStatus")) {
            try {
                AutoUI["TxtStatus"].Text := newStatus
                GaStyleStatusLabel()
                GaPlaceStatusIcon()    ; the text length changed, so the icon moves with it
            }
        }
    }
    if AutoUI.Has("TxtGsyncControl") {
        newCtrl := GetGsyncControlStatusText()
        if (newCtrl != GaCtlText("TxtGsyncControl")) {
            try {
                AutoUI["TxtGsyncControl"].Text := newCtrl
                AutoUI["TxtGsyncControl"].Redraw()
            }
        }
    }
    if AutoUI.Has("TxtCountdown") {
        newCd := GetCountdownStatusText()
        if (newCd != GaCtlText("TxtCountdown")) {
            try {
                AutoUI["TxtCountdown"].Text := newCd
                if (SubStr(newCd, 1, 4) = "Why:" || SubStr(newCd, 1, 13) = "Not reopened:") {
                    AutoUI["TxtCountdown"].Opt("c" (GaIsDarkMode() ? "F28B82" : "C5221F"))
                } else {
                    GaStyle(AutoUI["TxtCountdown"], GaIsDarkMode(), true)
                }
                AutoUI["TxtCountdown"].Redraw()
            }
        }
    }
    GaSyncStatusIcon()
}

CheckGameAutomation() {
    static busy := false    ; RunWait / Sleep let timers run: one pass at a time
    if busy
        return
    busy := true
    try CheckGameAutomationCore()
    finally busy := false
}

CheckGameAutomationCore() {
    global AutoCfg, IsGameModeActive, IsManualTestMode, ActiveTriggerGame, PendingAction, PendingTriggerName, ActionDeadline

    DismissNvpiImportPopup()
    GaSyncStatusIcon()    ; cheap: returns at once unless the game shown in the status line changed

    if (!AutoCfg.Has("Enabled") || !AutoCfg["Enabled"]) {
        PendingAction := ""
        PendingTriggerName := ""
        ActionDeadline := 0
        if (IsGameModeActive && !IsManualTestMode) {    ; [reopen-fix] turned off in the middle of a game: restore G-Sync and reopen the apps now, they used to stay closed for good
            ExitGameMode(false)
        } else if !GaIsTriggerGameRunning() {
            GaRecoverClosedApps()
        }
        DetectExternalGsyncState()
        RefreshStatusLabels()
        return
    }

    activeGame := ""
    try {
        for gameExe in AutoCfg["TriggerGames"] {
            if (gameExe != "" && ProcessExist(gameExe)) {
                activeGame := gameExe
                break
            }
        }
    }

    if (activeGame != "") {
        IsManualTestMode := false
        if (PendingAction = "ON") {
            PendingAction := ""
            PendingTriggerName := ""
            ActionDeadline := 0
        }
        if (!IsGameModeActive) {
            startDelay := Max(0, Integer(AutoCfg.Has("ExitDelaySec") ? AutoCfg["ExitDelaySec"] : 0))
            if (startDelay <= 0) {
                EnterGameMode(false, activeGame)
            } else if (PendingAction != "OFF") {
                PendingAction := "OFF"
                PendingTriggerName := activeGame
                ActionDeadline := A_TickCount + (startDelay * 1000)
                RefreshStatusLabels()
            } else if (A_TickCount >= ActionDeadline) {
                PendingAction := ""
                PendingTriggerName := ""
                ActionDeadline := 0
                EnterGameMode(false, activeGame)
            } else {
                RefreshStatusLabels()
            }
        } else if (ActiveTriggerGame != activeGame) {
            try SuspendAppsForGame(activeGame, AutoCfg)
            ActiveTriggerGame := activeGame
            RefreshStatusLabels()
        }
        return
    }

    if !IsGameModeActive {
        GaRecoverClosedApps()    ; once after start-up
    }
    if (PendingAction = "OFF") {
        PendingAction := ""
        PendingTriggerName := ""
        ActionDeadline := 0
    }
    if (PendingAction != "" && ActionDeadline > 0) {
        if (A_TickCount < ActionDeadline) {
            RefreshStatusLabels()
            return
        }
        act := PendingAction
        trig := PendingTriggerName
        PendingAction := ""
        PendingTriggerName := ""
        ActionDeadline := 0
        RefreshStatusLabels()
        if (act = "OFF") {
            EnterGameMode(false, trig != "" ? trig : "Trigger Game")
        } else {
            ExitGameMode(IsManualTestMode)
        }
        return
    }

    if (IsGameModeActive) {
        delaySec := Max(0, Integer(AutoCfg.Has("ExitDelaySec") ? AutoCfg["ExitDelaySec"] : 0))
        if IsManualTestMode {
            delaySec := Max(delaySec, 5)    ; manual test with no trigger game running reverts on its own after at least 5 s
        }
        if (delaySec <= 0) {
            ExitGameMode(false)
        } else {
            PendingAction := "ON"
            PendingTriggerName := ""
            ActionDeadline := A_TickCount + (delaySec * 1000)
            RefreshStatusLabels()
        }
    } else {
        DetectExternalGsyncState()
        RefreshStatusLabels()
    }
}

EnterGameMode(isManual := false, triggerName := "Manual Test") {
    global IsGameModeActive, IsManualTestMode, ActiveTriggerGame, AutoCfg, DraftCfg, PendingAction, PendingTriggerName, ActionDeadline
    cfg := (isManual && DraftCfg.Count > 0) ? DraftCfg : AutoCfg
    PendingAction := ""
    PendingTriggerName := ""
    ActionDeadline := 0
    IsGameModeActive := true
    IsManualTestMode := isManual
    ActiveTriggerGame := triggerName

    try {
        SuspendAppsForGame(triggerName, cfg)
    } catch as err {
        GaLog("SuspendAppsForGame error: " err.Message " (line " err.Line ")")
    }
    gsyncOn := cfg.Has("GsyncEnabled") ? !!cfg["GsyncEnabled"] : true
    if (gsyncOn) {
        try {
            ApplyNipProfile(cfg["NipOff"], "OFF", cfg)
        } catch as err {
            GaLog("ApplyNipProfile OFF error: " err.Message)
        }
    }
    RefreshStatusLabels()
    GaLog("Game Automation active (" triggerName ")" (gsyncOn ? " - G-Sync OFF" : " - Apps Only"))
}

ExitGameMode(isManual := false) {
    global IsGameModeActive, IsManualTestMode, ActiveTriggerGame, AutoCfg, DraftCfg, PendingAction, PendingTriggerName, ActionDeadline
    cfg := (isManual && DraftCfg.Count > 0) ? DraftCfg : AutoCfg
    PendingAction := ""
    PendingTriggerName := ""
    ActionDeadline := 0
    IsGameModeActive := false
    IsManualTestMode := false
    ActiveTriggerGame := ""

    gsyncOn := cfg.Has("GsyncEnabled") ? !!cfg["GsyncEnabled"] : true
    if (gsyncOn) {
        try {
            ApplyNipProfile(cfg["NipOn"], "ON", cfg)
        } catch as err {
            GaLog("ApplyNipProfile ON error: " err.Message)
        }
    }
    try {
        ResumeSuspendedApps()
    } catch as err {
        GaLog("ResumeSuspendedApps error: " err.Message " (line " err.Line ")")
    }
    RefreshStatusLabels()
    GaLog("Game Automation restored" (gsyncOn ? " - G-Sync ON" : " - Apps Reopened"))
}

ApplyNipProfile(nipPath, targetState := "", cfgOverride := 0) {
    global AutoCfg, LastAppliedGsyncState, LiveGsyncState, AutoIniPath, GsyncStateKnown, GsyncApplyFailed, GsyncFailReason
    cfg := IsObject(cfgOverride) ? cfgOverride : AutoCfg
    npi := cfg["NpiExe"]
    if (npi = "" || !FileExist(npi) || nipPath = "" || !FileExist(nipPath)) {
        ; Nothing was imported, so G-Sync did not change - do not pretend it did
        GaLog("G-Sync profile NOT applied (missing NVPI exe or .nip file)")
        GsyncApplyFailed := true
        GsyncFailReason := (npi = "" || !FileExist(npi)) ? "NVPI.exe path missing or wrong" : ".nip file missing or wrong"
        return false
    }
    if !IsSafeNvpiLaunch(npi, nipPath) {
        GsyncApplyFailed := true
        GsyncFailReason := "NVPI / .nip path not allowed"
        return false
    }

    ; [gsync-fix] The old code used RunWait. When the silent import returned a non-zero code it fell back to a plain import, which
    ; opens NVPI's window and keeps running after the success pop-up: RunWait never returned, the automation loop stayed "busy"
    ; for good and G-Sync stopped switching. Now every launch has a time limit and NVPI is closed once it is done.
    ok := false
    try {
        GsyncFailReason := ""
        code := GaRunNvpi(npi, '-silentImport "' nipPath '"', 20000)
        GaLog("NVPI -silentImport finished with exit code " code)
        ok := (code = 0)
        if (!ok && code != -1) {    ; -1 = NVPI could not even start: a second try would fail the same way
            first := code
            code := GaRunNvpi(npi, '"' nipPath '"', 15000, true)
            GaLog("NVPI plain import finished with result " code)
            ok := (code = 0)
            if (!ok && GsyncFailReason = "") {
                GsyncFailReason := (first = -2 || code = -2) ? "NVPI import timed out" : "NVPI import failed (code " first ")"
            }
        }
    } catch as err {
        GaLog("NVPI import error: " err.Message)
        GsyncFailReason := "NVPI error: " SubStr(err.Message, 1, 30)
        ok := false
    }

    GsyncApplyFailed := !ok
    if ok {
        GsyncFailReason := ""
    } else if (GsyncFailReason = "") {
        GsyncFailReason := "NVPI import not confirmed"
    }
    if (ok && targetState != "") {
        LastAppliedGsyncState := targetState
        LiveGsyncState := (targetState = "ON") ? "Enabled" : "Disabled"
        GsyncStateKnown := true
        try IniWrite(targetState, AutoIniPath, "State", "LastGsyncState")
    }
    return ok
}

; Starts NVPI and returns its process id.
; [uac-fix] NVPI asks for administrator rights by itself. Starting it with NORMAL rights (my previous change, for exes outside Program Files)
; therefore showed a UAC prompt on every single switch. An elevated OLED Engine now starts it directly: it inherits the rights and nothing is asked.
; The safety check that this replaces ("only from Program Files") is now: outside Program Files the exe must be the same file (SHA-256) that was
; seen on its first elevated use. Pressing Apply on the Automation tab (you chose / confirmed the file) trusts the current file again,
; so an NVPI update only needs one Apply.
GaStartNvpi(npi, args, &pid) {
    global GsyncFailReason, AutoIniPath
    pid := 0
    SplitPath(npi, &exeName, &dir)
    if (A_IsAdmin && !GaInProgramFiles(npi)) {
        h := GaFileSha256(npi)
        if (h = "") {
            GsyncFailReason := "NVPI file check failed"
            GaLog("NVPI not started: could not compute its SHA-256 (certutil)")
            return false
        }
        pinned := IniRead(AutoIniPath, "Trust", "NpiPin", "")
        cur := StrLower(npi) "|" h
        if (pinned = "") {
            try IniWrite(cur, AutoIniPath, "Trust", "NpiPin")
            GaLog("NVPI trusted for elevated use (first use): " h)
        } else if (pinned != cur) {
            GsyncFailReason := "NVPI file changed: press Apply"
            GaLog("NVPI NOT started: the file differs from the one trusted earlier. Press Apply on the Automation tab to trust the current file.")
            return false
        }
    }
    try {
        Run('"' npi '" ' args, dir, "Hide", &pid)
        return true
    } catch as err {
        GaLog("NVPI could not be started: " err.Message)
        GsyncFailReason := "NVPI could not start"
        return false
    }
}

GaInProgramFiles(path) {
    for root in [EnvGet("ProgramW6432"), A_ProgramFiles, EnvGet("ProgramFiles(x86)")] {
        if (root != "" && InStr(path, root "\") = 1 && !InStr(path, "\..")) {
            return true
        }
    }
    return false
}

; SHA-256 of a file as lower-case hex ("" when it cannot be computed). Cached until the file's size / time changes.
GaFileSha256(path) {
    static cache := Map()
    stamp := ""
    try stamp := FileGetSize(path) "|" FileGetTime(path, "M")
    if (stamp = "") {
        return ""
    }
    if (cache.Has(path) && cache[path].stamp = stamp) {
        return cache[path].hash
    }
    out := A_Temp "\oled_engine_hash_" DllCall("GetCurrentProcessId") ".txt"
    try FileDelete(out)
    try RunWait(A_ComSpec ' /c certutil.exe -hashfile "' path '" SHA256 > "' out '"', , "Hide")
    hash := ""
    try {
        for line in StrSplit(FileRead(out), "`n", "`r") {
            l := RegExReplace(Trim(line), "\s")
            if RegExMatch(l, "i)^[0-9a-f]{64}$") {
                hash := StrLower(l)
                break
            }
        }
    }
    try FileDelete(out)
    if (hash != "") {
        cache[path] := {stamp: stamp, hash: hash}
    }
    return hash
}

; Starts NVPI with the given arguments and waits at most timeoutMs. Returns the exit code (0 = imported), -2 = timed out, -1 = could not start.
; waitForPopup = plain import: NVPI stays open after importing, so "done" means its "successfully imported" pop-up appeared and was closed.
GaRunNvpi(npi, args, timeoutMs, waitForPopup := false) {
    global NvpiPid, GaNvpiPopupSeen, GsyncFailReason
    pid := 0
    if !GaStartNvpi(npi, args, &pid) {
        return -1
    }
    NvpiPid := pid
    GaNvpiPopupSeen := false
    hProc := DllCall("OpenProcess", "UInt", 0x101000, "Int", 0, "UInt", pid, "Ptr")    ; SYNCHRONIZE | PROCESS_QUERY_LIMITED_INFORMATION
    result := -2
    start := A_TickCount
    while ((A_TickCount - start) < timeoutMs) {
        DismissNvpiImportPopup()
        if (waitForPopup && GaNvpiPopupSeen) {
            result := 0
            break
        }
        if (hProc ? (DllCall("WaitForSingleObject", "Ptr", hProc, "UInt", 0, "UInt") = 0) : !ProcessExist(pid)) {
            ec := 0
            if hProc {
                DllCall("GetExitCodeProcess", "Ptr", hProc, "UInt*", &ec)
            }
            result := waitForPopup ? (GaNvpiPopupSeen ? 0 : ec) : ec
            break
        }
        Sleep(100)
    }
    if hProc {
        DllCall("CloseHandle", "Ptr", hProc)
    }
    if ProcessExist(pid) {    ; still open (plain import, or a hang): close it so nothing is left running
        try WinClose("ahk_pid " pid)
        Sleep(300)
        if ProcessExist(pid) {
            try ProcessClose(pid)
        }
    }
    NvpiPid := 0
    return result
}

; Closes NVPI's "successfully imported" pop-up. Returns true when it found and closed one (also sets GaNvpiPopupSeen).
DismissNvpiImportPopup() {
    global NvpiPid, GaNvpiPopupSeen
    found := false
    if !(IsSet(NvpiPid) && NvpiPid)
        return false
    try {
        for hwnd in WinGetList("ahk_class #32770 ahk_pid " NvpiPid) {
            txt := ""
            try txt := WinGetText(hwnd)
            if (InStr(txt, "successfully imported") || InStr(txt, "Profile(s)")) {
                found := true
                GaNvpiPopupSeen := true
                try ControlClick("Button1", hwnd, , , , "NA")
                if WinExist(hwnd) {
                    try PostMessage(0x0010, 0, 0, hwnd) ; WM_CLOSE
                }
            }
        }
    }
    return found
}

; Posts WM_CLOSE to one window. True only when Windows accepted the message (PostMessageW returned non-zero); false for a window
; that is gone or that refuses it (e.g. an elevated window while this program is not elevated). Never throws.
GaPostClose(hwnd) {
    try return !!DllCall("PostMessageW", "Ptr", hwnd, "UInt", 0x0010, "UPtr", 0, "Ptr", 0, "Int")
    return false
}

; True for a hidden window that is worth sending WM_CLOSE to when an app has no visible window (tray-only apps):
; a top-level window nobody owns, with a title, that is not an input-method (IME) helper. Everything else (IME / text-services
; windows, owned pop-ups, untitled helper windows) is left alone so it cannot be mistaken for the app's main window.
GaIsHiddenCloseCandidate(hwnd) {
    try {
        if DllCall("GetWindow", "Ptr", hwnd, "UInt", 4, "Ptr") {    ; GW_OWNER
            return false
        }
        cls := WinGetClass("ahk_id " hwnd)
        if (cls = "IME" || cls = "MSCTFIME UI" || cls = "tooltips_class32") {
            return false
        }
        return (WinGetTitle("ahk_id " hwnd) != "")
    }
    return false
}

IsProtectedProcess(name) {
    static list := Map("system",1, "registry",1, "smss.exe",1, "csrss.exe",1, "wininit.exe",1, "winlogon.exe",1,
        "services.exe",1, "lsass.exe",1, "svchost.exe",1, "dwm.exe",1, "explorer.exe",1, "fontdrvhost.exe",1,
        "sihost.exe",1, "taskhostw.exe",1, "ctfmon.exe",1, "conhost.exe",1, "audiodg.exe",1, "spoolsv.exe",1)
    return list.Has(name)
}

; True only for a plain path on a lettered drive (no UNC, no relative path, no quotes)
IsLocalPath(path) {
    return RegExMatch(path, 'i)^[a-z]:\\[^"<>|*?:\r\n]*$') > 0
}

IsSafeNvpiLaunch(npi, nipPath) {
    SplitPath(npi, &npiName)
    if (!IsLocalPath(npi) || !IsLocalPath(nipPath) || StrLower(npiName) != "nvidiaprofileinspector.exe" || !(nipPath ~= "i)\.nip$")) {
        GaLog("G-Sync profile NOT applied (the NVPI or .nip path is not allowed)")
        return false
    }
    return true
}

; Starts something with the normal (non-admin) rights of the desktop. When OLED Engine is elevated the launch is
; handed to Explorer. There is deliberately no elevated fallback: if Explorer cannot do it, nothing is started.
RunAsDesktopUser(path, args := "", dir := "") {
    try {
        if !A_IsAdmin {
            target := InStr(path, "://") ? path : '"' path '"'
            Run(target (args != "" ? " " args : ""), dir)
            return true
        }
        windows := ComObject("Shell.Application").Windows
        hwndBuf := Buffer(4, 0)
        desktop := windows.FindWindowSW(0, 0, 8, ComValue(0x4003, hwndBuf.Ptr), 1)
        if !desktop {
            GaLog("RunAsDesktopUser: Explorer desktop window not found for " path)
            return false
        }
        browser := ComObjQuery(desktop, "{4C96BE40-915C-11CF-99D3-00AA004AE837}", "{000214E2-0000-0000-C000-000000000046}")
        ComCall(15, browser, "Ptr*", &psv := 0)
        if !psv {
            GaLog("RunAsDesktopUser: QueryActiveShellView failed for " path)
            return false
        }
        iid := Buffer(16)
        NumPut("Int64", 0x20400, "Int64", 0x46000000000000C0, iid)
        try {
            ComCall(15, psv, "UInt", 0, "Ptr", iid, "Ptr*", &pdisp := 0)
        } finally {
            ObjRelease(psv)
        }
        if !pdisp {
            GaLog("RunAsDesktopUser: GetItemObject failed for " path)
            return false
        }
        ComObjFromPtr(pdisp).Application.ShellExecute(path, args, dir)
        return true
    } catch as err {
        GaLog("RunAsDesktopUser failed for " path ": " err.Message)
        return false
    }
}

GetAppsForGame(gameExe, cfgOverride := 0) {
    global AutoCfg
    cfg := IsObject(cfgOverride) ? cfgOverride : AutoCfg
    key := StrLower(Trim(gameExe))
    if (key != "" && cfg["PerGameApps"].Has(key)) {
        return cfg["PerGameApps"][key]
    }
    return []
}

GetProcessSnapshot() {
    procs := []
    hSnap := DllCall("CreateToolhelp32Snapshot", "UInt", 0x2, "UInt", 0, "Ptr")
    if (hSnap = -1 || !hSnap) {
        return procs
    }
    isX64 := (A_PtrSize = 8)
    peSize := isX64 ? 568 : 556
    ppidOff := isX64 ? 32 : 24
    exeOff := isX64 ? 44 : 36
    pe := Buffer(peSize, 0)
    NumPut("UInt", peSize, pe, 0)
    if DllCall("Process32FirstW", "Ptr", hSnap, "Ptr", pe.Ptr, "Int") {
        Loop {
            pid  := NumGet(pe, 8, "UInt")
            ppid := NumGet(pe, ppidOff, "UInt")
            exe  := StrGet(pe.Ptr + exeOff, 260, "UTF-16")
            fullPath := ""
            try fullPath := ProcessGetPath(pid)
            procs.Push({ pid: pid, ppid: ppid, exe: exe, path: fullPath })
            if !DllCall("Process32NextW", "Ptr", hSnap, "Ptr", pe.Ptr, "Int") {
                break
            }
        }
    }
    DllCall("CloseHandle", "Ptr", hSnap)
    return procs
}

IsDedicatedAppFolder(dirPath) {
    if (dirPath = "") {
        return false
    }
    static shared := ""
    norm := StrLower(RTrim(dirPath, "\"))
    parts := StrSplit(norm, "\")
    if (parts.Length < 3) {
        return false
    }
    if !IsObject(shared) {
        shared := Map()
        pf := A_ProgramFiles
        pf86 := EnvGet("ProgramFiles(x86)")
        pf64 := EnvGet("ProgramW6432")
        la := EnvGet("LocalAppData")
        up := EnvGet("USERPROFILE")
        for d in [A_WinDir, A_WinDir "\system32", A_WinDir "\syswow64"
            , pf, pf "\Common Files", pf "\WindowsApps"
            , pf86, pf86 "\Common Files", pf64, pf64 "\Common Files", pf64 "\WindowsApps"
            , la, la "\Programs", EnvGet("AppData"), A_AppDataCommon
            , up, up "\Downloads", A_Desktop, A_DesktopCommon, A_MyDocuments, A_Temp] {
            d := StrLower(RTrim(d, "\"))
            if (StrLen(d) < 4 || SubStr(d, 1, 1) = "\") {
                continue
            }
            shared[d] := true
        }
    }
    if shared.Has(norm) {
        return false
    }
    return true
}

GetProcessCreateTime(pid) {
    hProc := DllCall("OpenProcess", "UInt", 0x1000, "Int", 0, "UInt", pid, "Ptr")
    if !hProc {
        return 0
    }
    ft := Buffer(32, 0)
    ok := DllCall("GetProcessTimes", "Ptr", hProc, "Ptr", ft.Ptr, "Ptr", ft.Ptr + 8, "Ptr", ft.Ptr + 16, "Ptr", ft.Ptr + 24, "Int")
    DllCall("CloseHandle", "Ptr", hProc)
    return ok ? NumGet(ft, 0, "Int64") : 0
}

IsGenuineChildProcess(pid, ppid) {
    childStart := GetProcessCreateTime(pid)
    parentStart := GetProcessCreateTime(ppid)
    return childStart && parentStart && childStart >= parentStart
}

; [reopen-fix] The list of closed apps used to live in memory only: when OLED Engine restarted or reloaded during a game (Apply, update, crash,
; admin restart) the list was lost and the apps were never reopened. It is now also saved in AutomationConfig.ini ([ClosedApps]).
; True when the process runs with administrator rights (token elevation)
GaIsProcessElevated(pid) {
    elev := 0
    hProc := DllCall("OpenProcess", "UInt", 0x1000, "Int", 0, "UInt", pid, "Ptr")
    if !hProc {
        return false
    }
    hTok := 0
    if DllCall("advapi32\OpenProcessToken", "Ptr", hProc, "UInt", 0x8, "Ptr*", &hTok, "Int") {
        buf := Buffer(4, 0)
        ret := 0
        if DllCall("advapi32\GetTokenInformation", "Ptr", hTok, "Int", 20, "Ptr", buf, "UInt", 4, "UInt*", &ret, "Int") {
            elev := NumGet(buf, 0, "UInt")
        }
        DllCall("CloseHandle", "Ptr", hTok)
    }
    DllCall("CloseHandle", "Ptr", hProc)
    return elev != 0
}

GaClosedAppsSave() {
    global ClosedAppsMap, AutoIniPath
    try IniDelete(AutoIniPath, "ClosedApps")
    if (ClosedAppsMap.Count = 0) {
        return
    }
    n := 0
    try {
        for , info in ClosedAppsMap {
            n += 1
            IniWrite("~" info.exe, AutoIniPath, "ClosedApps", "Exe" n)
            IniWrite("~" info.path, AutoIniPath, "ClosedApps", "Path" n)
            IniWrite("~" (info.HasOwnProp("args") ? info.args : ""), AutoIniPath, "ClosedApps", "Args" n)
            IniWrite("~" info.workDir, AutoIniPath, "ClosedApps", "Dir" n)
            IniWrite((info.HasOwnProp("elev") && info.elev) ? 1 : 0, AutoIniPath, "ClosedApps", "Elev" n)
        }
        IniWrite(n, AutoIniPath, "ClosedApps", "Count")
    }
}

GaClosedAppsLoad() {
    global ClosedAppsMap, AutoIniPath
    cnt := 0
    try cnt := Integer(IniRead(AutoIniPath, "ClosedApps", "Count", "0"))
    Loop cnt {
        try {
            exe := SubStr(IniRead(AutoIniPath, "ClosedApps", "Exe" A_Index, "~"), 2)
            if (exe = "" || ClosedAppsMap.Has(StrLower(exe))) {
                continue
            }
            ClosedAppsMap[StrLower(exe)] := {
                exe: exe,
                path: SubStr(IniRead(AutoIniPath, "ClosedApps", "Path" A_Index, "~"), 2),
                args: SubStr(IniRead(AutoIniPath, "ClosedApps", "Args" A_Index, "~"), 2),
                workDir: SubStr(IniRead(AutoIniPath, "ClosedApps", "Dir" A_Index, "~"), 2),
                elev: (IniRead(AutoIniPath, "ClosedApps", "Elev" A_Index, "0") = "1")
            }
        }
    }
}

; Once after start-up (no trigger game running, not in game mode): reopen apps that an earlier run closed and never got to reopen.
GaRecoverClosedApps() {
    global ClosedAppsMap
    static done := false
    if done {
        return
    }
    done := true
    GaClosedAppsLoad()
    if (ClosedAppsMap.Count > 0) {
        GaLog("Reopening " ClosedAppsMap.Count " app(s) that were closed for a game before OLED Engine restarted")
        ResumeSuspendedApps()
    }
}

SuspendAppsForGame(gameExe, cfgOverride := 0) {
    global ClosedAppsMap
    if (ClosedAppsMap.Count = 0) {
        GaClosedAppsLoad()    ; keep what an earlier run already closed (the game is still running after a restart)
    }
    try {
        SuspendAppsCore(gameExe, cfgOverride)
    } finally {
        GaClosedAppsSave()
    }
}

SuspendAppsCore(gameExe, cfgOverride := 0) {
    global ClosedAppsMap, AutoCfg
    cfg := IsObject(cfgOverride) ? cfgOverride : AutoCfg
    forceClose := cfg.Has("ForceClose") && cfg["ForceClose"]

    appsToClose := GetAppsForGame(gameExe, cfg)
    ; Keep the original launch records for apps shared by consecutive games; anything else still closed comes back now.
    keep := Map()
    for exe in appsToClose {
        keep[StrLower(Trim(exe))] := true
    }
    ResumeSuspendedApps(keep)
    if (appsToClose.Length = 0) {
        GaLog("SuspendAppsCore: no apps configured to close for '" gameExe "'")
        return
    }

    snap := GetProcessSnapshot()
    for exeName in appsToClose {
        cleanExe := Trim(exeName)
        if (cleanExe = "") {
            continue
        }
        targetLow := StrLower(cleanExe)
        ; An app that is still closed from an earlier game keeps its original launch record and is skipped. One that is running
        ; again (save prompt left open, relaunched by hand, test run repeated with another option) is closed again.
        hadRecord := ClosedAppsMap.Has(targetLow)
        if (hadRecord && !ProcessExist(cleanExe)) {
            GaLog("Already closed from earlier game (keeping record): " cleanExe)
            continue
        }
        if IsProtectedProcess(targetLow) {
            GaLog("Not closing a Windows system process: " cleanExe)
            continue
        }

        seedPids := Map()
        launchPath := ""
        launchDir  := ""

        for p in snap {
            if (StrLower(p.exe) = targetLow) {
                seedPids[p.pid] := true
            }
        }

        if (seedPids.Count = 0) {
            GaLog("Not running (nothing to close): " cleanExe)
            continue
        }

        ; [reopen-fix] The main process is the copy whose parent is not another copy of the same app. Renderer / GPU / helper copies
        ; carry arguments like --type=renderer, and reopening the app with those never worked.
        order := []
        for p in snap {
            if (seedPids.Has(p.pid) && !seedPids.Has(p.ppid)) {
                order.Push(p.pid)
                if (p.path != "" && launchPath = "") {
                    launchPath := p.path
                    SplitPath(p.path, , &launchDir)
                }
            }
        }
        for p in snap {
            if (seedPids.Has(p.pid) && seedPids.Has(p.ppid)) {
                order.Push(p.pid)
                if (p.path != "" && launchPath = "") {
                    launchPath := p.path
                    SplitPath(p.path, , &launchDir)
                }
            }
        }

        launchArgs := ""
        try {
            wmi := ComObjGet("winmgmts:")
            for seed in order {
                gotCmd := false
                for proc in wmi.ExecQuery("SELECT CommandLine, ExecutablePath FROM Win32_Process WHERE ProcessId = " Integer(seed)) {
                    if (launchPath = "" && proc.ExecutablePath) {    ; path could not be read from the snapshot (e.g. elevated app): WMI knows it
                        launchPath := proc.ExecutablePath
                        SplitPath(launchPath, , &launchDir)
                    }
                    if proc.CommandLine {
                        cmdLine := Trim(proc.CommandLine)
                        gotCmd := true
                        if (SubStr(cmdLine, 1, 1) = '"') {
                            endQuote := InStr(cmdLine, '"', , 2)
                            if (endQuote > 0) {
                                launchArgs := Trim(SubStr(cmdLine, endQuote + 1))
                            }
                        } else if (launchPath != "" && SubStr(cmdLine, 1, StrLen(launchPath)) = launchPath) {
                            launchArgs := Trim(SubStr(cmdLine, StrLen(launchPath) + 1))
                        } else if RegExMatch(cmdLine, 'i)^(.+?\.exe)(?:\s+|$)(.*)$', &m) {
                            launchArgs := Trim(m[2])
                        }
                        break
                    }
                }
                if gotCmd
                    break    ; stop after the first (root) process whose CommandLine was read, even when args is ""
            }
        } catch as err {
            GaLog("WMI command-line read failed for " cleanExe ": " err.Message)
        }

        ; Windows 11 Store apps can block direct FileExist inside WindowsApps; fall back to the per-user execution alias
        if (InStr(StrLower(launchPath), "\windowsapps\") && !FileExist(launchPath)) {
            aliasPath := EnvGet("LocalAppData") "\Microsoft\WindowsApps\" cleanExe
            if FileExist(aliasPath) {
                launchPath := aliasPath
                launchDir := ""
                launchArgs := ""    ; the captured arguments belong to the package process, not the alias (ResumeSuspendedApps would otherwise pass them on)
            }
        }
        ; Only close an app that can be started again from a known local path (checked after the WMI lookup above, which also
        ; finds the path of elevated apps). Everything the reopen needs is recorded below BEFORE any process is closed.
        if (!IsLocalPath(launchPath) || !FileExist(launchPath)) {
            GaLog("Not closing " cleanExe ": no usable local launch path was found (got '" launchPath "')")
            continue
        }
        ; [reopen-fix] remember whether the app ran as administrator: such an app (e.g. HyperHDR) must come back the same way. Started through
        ; Explorer (normal rights) it shows a UAC prompt, and when that is not answered it simply never starts.
        wasElevated := (order.Length > 0) ? GaIsProcessElevated(order[1]) : false

        ; Build protected PID set BEFORE seeding/expanding/closing so protected processes and trigger games
        ; (and their children/helpers) can never be closed or traversed transitively.
        own := DllCall("GetCurrentProcessId")
        selfPath := StrLower(A_IsCompiled ? A_ScriptFullPath : A_AhkPath)
        gameExes := Map(StrLower(Trim(gameExe)), true)
        try {
            for tg in cfg["TriggerGames"] {
                gameExes[StrLower(Trim(tg))] := true
            }
        }
        protectedPids := Map()
        for p in snap {
            if (p.pid = own || IsProtectedProcess(StrLower(p.exe)) || gameExes.Has(StrLower(p.exe)) || (p.path != "" && StrLower(p.path) = selfPath)) {
                protectedPids[p.pid] := true
            }
        }

        killPids := Map()
        for pid, _ in seedPids {
            if !protectedPids.Has(pid) {
                killPids[pid] := true
            }
        }

        if !killPids.Count {
            GaLog("Not closing " cleanExe ": protected process or listed in Trigger Games")
            continue
        }
        ; Normal close first: signal every visible window without blocking on a save prompt.
        ; Fall back to hidden windows only if no visible window exists (e.g. tray-only apps).
        ; closeRequested is only set when Windows really accepted the message (GaPostClose): an elevated window that refuses it
        ; (access denied) does not count, and is reported in the log as "blocked".
        closeRequested := false
        closeBlocked := 0
        prevDHW := A_DetectHiddenWindows
        try {
            DetectHiddenWindows(false)
            for pid, _ in killPids {
                for hwnd in WinGetList("ahk_pid " pid) {
                    if GaPostClose(hwnd) {
                        closeRequested := true
                    } else {
                        closeBlocked += 1
                    }
                }
            }
            if !closeRequested {
                ; Tray-only app: only its real hidden top-level windows get WM_CLOSE (not IME / helper / owned windows)
                DetectHiddenWindows(true)
                for pid, _ in killPids {
                    for hwnd in WinGetList("ahk_pid " pid) {
                        if !GaIsHiddenCloseCandidate(hwnd) {
                            continue
                        }
                        if GaPostClose(hwnd) {
                            closeRequested := true
                        } else {
                            closeBlocked += 1
                        }
                    }
                }
            }
        } catch as err {
            GaLog("WM_CLOSE pass failed for " cleanExe ": " err.Message)    ; do not abort the other apps; DetectHiddenWindows is restored below either way
        } finally {
            DetectHiddenWindows(prevDHW)
        }
        if closeRequested {
            GaLog("Sent WM_CLOSE to " cleanExe " (" killPids.Count " PID(s), force=" (forceClose ? 1 : 0) (closeBlocked ? ", blocked=" closeBlocked : "") ")")
        } else {
            GaLog("No window accepted WM_CLOSE on " cleanExe " (" killPids.Count " PID(s), force=" (forceClose ? 1 : 0) (closeBlocked ? ", blocked=" closeBlocked : "") ")")
        }
        if ((closeRequested || forceClose) && !hadRecord) {
            ClosedAppsMap[targetLow] := {
                exe: cleanExe,
                path: launchPath,
                args: launchArgs,
                workDir: launchDir,
                elev: wasElevated
            }
        }
        ; A save prompt may still be open. Only escalate with explicit consent ("Force close remaining apps").
        if !forceClose {
            continue
        }

        ; 1) Expand to all child/descendant processes spawned by the app (never crossing into protected/game processes)
        added := true
        while added {
            added := false
            for p in snap {
                if (!protectedPids.Has(p.pid) && !killPids.Has(p.pid) && killPids.Has(p.ppid) && IsGenuineChildProcess(p.pid, p.ppid)) {
                    killPids[p.pid] := true
                    added := true
                }
            }
        }

        ; 2) Expand to sibling/helper services running from the same dedicated app installation directory
        if IsDedicatedAppFolder(launchDir) {
            dirPrefix := StrLower(launchDir) "\"
            for p in snap {
                if (!protectedPids.Has(p.pid) && !killPids.Has(p.pid) && p.path != "" && SubStr(StrLower(p.path), 1, StrLen(dirPrefix)) = dirPrefix) {
                    killPids[p.pid] := true
                }
            }
        }

        Sleep(250)

        ; Force-terminate all remaining seed + linked processes
        for pid, _ in killPids {
            if ProcessExist(pid) {
                try {
                    ProcessClose(pid)
                } catch as err {
                    GaLog("ProcessClose failed for " cleanExe " (PID " pid "): " err.Message)
                }
            }
        }
        Sleep(100)
        for pid, _ in killPids {
            if ProcessExist(pid) {
                try {
                    tkCode := RunWait('"' A_WinDir '\System32\taskkill.exe" /F /PID ' Integer(pid), , "Hide")
                    if (tkCode != 0) {
                        GaLog("taskkill failed for " cleanExe " (PID " pid ", exit=" tkCode ")")
                    }
                } catch as err {
                    GaLog("taskkill error for " cleanExe " (PID " pid "): " err.Message)
                }
            }
        }
        stillAlive := false
        for pid, _ in killPids {
            if ProcessExist(pid) {
                stillAlive := true
                GaLog("Still running after force close: " cleanExe " (PID " pid ")")
            }
        }
        if !stillAlive {
            GaLog("Force-closed " cleanExe " (" killPids.Count " process(es))")
        }
    }
}

; keep: map of lower-case exe names that stay closed (apps the next game also closes); everything else is reopened.
; A record is dropped only once the app runs again, so an app that failed to start is retried at the next exit / start-up.
; True when the path is a raw Store package path (...\WindowsApps\<package>\...), not the per-user execution alias folder.
GaIsRawPackagePath(path) {
    low := StrLower(path)
    if !InStr(low, "\windowsapps\") {
        return false
    }
    aliasDir := StrLower(EnvGet("LocalAppData") "\Microsoft\WindowsApps\")
    return (SubStr(low, 1, StrLen(aliasDir)) != aliasDir)
}

; The per-user execution alias of a Store app (...\Microsoft\WindowsApps\<exe>) when it exists and differs from the recorded
; path; "" when the path is not a raw package path, the app has no alias, or the path already is the alias.
GaStoreAliasFor(exe, path) {
    if !GaIsRawPackagePath(path) {
        return ""
    }
    aliasPath := EnvGet("LocalAppData") "\Microsoft\WindowsApps\" exe
    return FileExist(aliasPath) ? aliasPath : ""
}

; Waits up to ms for the process to exist. Returns true when it is running.
GaWaitForProcess(exe, ms) {
    deadline := A_TickCount + ms
    while (A_TickCount < deadline) {
        if ProcessExist(exe) {
            return true
        }
        Sleep(150)
    }
    return !!ProcessExist(exe)
}

ResumeSuspendedApps(keep := "") {
    global ClosedAppsMap, GaReopenNote, GaReopenNoteUntil
    if (ClosedAppsMap.Count = 0) {
        GaClosedAppsLoad()
    }
    if (ClosedAppsMap.Count = 0) {
        if !IsObject(keep) {
            GaLog("Restore: no closed apps recorded to reopen")
        }
        return
    }
    started := 0
    names := ""
    failed := ""
    tried := 0
    for exeName, info in ClosedAppsMap.Clone() {
        if (IsObject(keep) && keep.Has(exeName)) {
            continue
        }
        tried += 1
        if ProcessExist(info.exe) {
            GaLog("Skipped reopen (already running): " info.exe)
            ClosedAppsMap.Delete(exeName)
            continue
        }
        ; Only the exact path recorded before closing is reopened, never a bare exe name
        if (info.path != "" && IsLocalPath(info.path) && FileExist(info.path)) {
            args := info.HasOwnProp("args") ? info.args : ""
            dir := (info.workDir != "" && DirExist(info.workDir)) ? info.workDir : ""
            elev := (info.HasOwnProp("elev") && info.elev)
            GaLog("Reopening " info.exe " | path=" info.path " | args=" args " | elev=" (elev ? 1 : 0) " | admin=" (A_IsAdmin ? 1 : 0))

            launched := false
            if (A_IsAdmin && elev) {    ; it ran elevated and so do we: start it directly, same rights, no prompt
                try {
                    Run('"' info.path '"' (args != "" ? " " args : ""), dir)
                    launched := true
                } catch as err {
                    GaLog("Direct start failed for " info.exe ": " err.Message)
                }
            }
            if !launched {
                launched := RunAsDesktopUser(info.path, args, dir)
            }
            ; Store apps: a raw package path (...\WindowsApps\<package>\app.exe) cannot be started by Explorer and its captured arguments
            ; belong to the package, so the per-user execution alias is the fallback and it is started WITHOUT those arguments.
            ; If the recorded path already is the alias, there is nothing different to retry.
            aliasPath := GaStoreAliasFor(info.exe, info.path)
            triedAlias := false
            if (!launched && aliasPath != "") {
                triedAlias := true
                GaLog("Retrying Store app reopen via alias: " aliasPath)
                launched := RunAsDesktopUser(aliasPath, "", "")
            }
            ; second way: let Explorer open the exe (starts it with normal rights as well). Never hand it a raw WindowsApps path.
            explorerTarget := GaIsRawPackagePath(info.path) ? aliasPath : info.path
            if (!launched && explorerTarget != "" && (args = "" || GaIsRawPackagePath(info.path))) {
                try {
                    Run('explorer.exe "' explorerTarget '"')
                    launched := true
                } catch as err {
                    GaLog("Explorer fallback failed for " info.exe ": " err.Message)
                }
            }

            ; Wait briefly to verify the process actually started instead of trusting ShellExecute blindly.
            ; When an alias retry is still to come, the first wait is shorter so a silent double failure blocks ~3 s at most (was ~5 s).
            alive := false
            canRetryAlias := (!triedAlias && aliasPath != "")
            if launched {
                alive := GaWaitForProcess(info.exe, canRetryAlias ? 1500 : 2500)
            }
            if (!alive && canRetryAlias) {
                GaLog("Store app did not start from WindowsApps path; retrying via alias: " aliasPath)
                if RunAsDesktopUser(aliasPath, "", "") {
                    alive := GaWaitForProcess(info.exe, 1500)
                }
            }
            if alive {
                started += 1
                names .= (names != "" ? ", " : "") RegExReplace(info.exe, "i)\.exe$")
                ClosedAppsMap.Delete(exeName)
            } else {
                GaLog("Reopen NOT confirmed for " info.exe " (dispatched=" (launched ? 1 : 0) ", args=" args ")")
                failed .= (failed != "" ? ", " : "") RegExReplace(info.exe, "i)\.exe$") " (did not start)"
            }
        } else {
            GaLog("Not reopened (no usable path recorded): " info.exe " | path=" info.path)
            failed .= (failed != "" ? ", " : "") RegExReplace(info.exe, "i)\.exe$") " (path unknown)"
        }
        Sleep(150)
    }
    GaClosedAppsSave()    ; rewrites the saved list with whatever is still closed (removes it when nothing is)
    if (tried = 0) {
        return    ; nothing was attempted: leave a recent failure note as it is
    }
    ; Only surface failures on the third status line; log normal reopens quietly
    if (failed != "") {
        GaReopenNote := "Not reopened: " failed
        GaReopenNoteUntil := A_TickCount + 60000
    } else {
        if (started > 0) {
            GaLog("Reopened: " names)
        }
        GaReopenNote := ""
        GaReopenNoteUntil := 0
    }
}

; ==============================================================================
; HELPER HOOKS FOR GENERAL TAB & AUTO-DIMMING
; ==============================================================================

GaIsTriggerGameRunning() {
    global AutoCfg
    if !AutoCfg.Has("TriggerGames") {
        return false
    }
    for gameExe in AutoCfg["TriggerGames"] {
        if (gameExe != "" && ProcessExist(gameExe)) {
            return true
        }
    }
    return false
}


; ==============================================================================
; LIVE RUNNING PROCESS PICKER MODAL (ALWAYS-DARK FILTER + FULL HOVER TOOLTIPS)
; ==============================================================================
GetPickerExclusionSet(targetKey) {
    global DraftCfg
    excl := Map()
    if (targetKey = "TriggerGames") {
        for gExe in DraftCfg["TriggerGames"] {
            excl[StrLower(Trim(gExe))] := true
        }
    } else if (targetKey = "CloseApps") {
        gKey := StrLower(GetSelectedTriggerGame())
        if (gKey != "" && DraftCfg["PerGameApps"].Has(gKey)) {
            for aExe in DraftCfg["PerGameApps"][gKey] {
                excl[StrLower(Trim(aExe))] := true
            }
        }
    }
    return excl
}

OpenProcessPicker(targetKey, customCallback := 0) {
    global PickerTipState
    if (targetKey = "CloseApps" && GetSelectedTriggerGame() = "") {
        MsgBox("Add or select a Trigger Game first so its apps can be configured.", "Select Trigger Game", "Icon!")
        return
    }

    isMultiCheck := (targetKey = "CloseApps")
    dark := GaIsDarkMode()
    Picker := Gui("+AlwaysOnTop", isMultiCheck ? "Select Apps to Close / Reopen (Check Multiple)" : "Select Running Process")
    try {
        fnTheme := %("ApplyGuiTheme")%
        fnTheme(Picker, dark)
    } catch {
        Picker.SetFont("s9.5", "Segoe UI")
    }
    Picker.MarginX := 16
    Picker.MarginY := 14

    lblFilter := Picker.AddText("x16 y18 w44 h20 +0x100 -Wrap" (dark ? " cFFFFFF" : ""), "Filter")
    EdtSearch := Picker.AddEdit("x62 y14 w384 h24 -Multi" (dark ? " cFFFFFF Background1E1E1E" : ""))
    lvOpts    := isMultiCheck ? "x16 y46 w430 h290 Checked Grid" : "x16 y46 w430 h290 -Multi Grid"
    LvProcs   := Picker.AddListView(lvOpts, ["Process (.exe)", "Window Title / Path"])
    LvProcs.ModifyCol(1, 175)
    LvProcs.ModifyCol(2, 233)

    BtnAdd     := Picker.AddButton("x16 y346 w124 h26 Default", isMultiCheck ? "Add Checked" : "Add Selected")
    BtnRefresh := Picker.AddButton("x148 y346 w90 h26", "Refresh")
    BtnCancel  := Picker.AddButton("x366 y346 w80 h26", "Cancel")

    for c in [LvProcs, BtnAdd, BtnRefresh, BtnCancel] {
        GaStyle(c, dark)
    }
    GaLockDarkSearchBox(Picker, lblFilter, EdtSearch)

    allProcs := GetUniqueRunningProcesses(GetPickerExclusionSet(targetKey))
    PickerTipState := Map(
        "Active", true,
        "Hwnd", LvProcs.Hwnd,
        "Rows", PopulatePickerList(LvProcs, allProcs, ""),
        "LastKey", ""
    )

    OnMessage(0x200, OnPickerMouseMove) ; WM_MOUSEMOVE

    closePicker := (*) => (
        OnMessage(0x200, OnPickerMouseMove, 0),
        PickerTipState["Active"] := false,
        ToolTip(),
        Picker.Destroy()
    )

    EdtSearch.OnEvent("Change", (*) => PickerTipState["Rows"] := PopulatePickerList(LvProcs, allProcs, EdtSearch.Value))
    BtnRefresh.OnEvent("Click", (*) => (
        allProcs := GetUniqueRunningProcesses(GetPickerExclusionSet(targetKey)),
        PickerTipState["Rows"] := PopulatePickerList(LvProcs, allProcs, EdtSearch.Value),
        PickerTipState["LastKey"] := "",
        ToolTip()
    ))
    BtnCancel.OnEvent("Click", closePicker)
    Picker.OnEvent("Escape", closePicker)
    Picker.OnEvent("Close", closePicker)
    LvProcs.OnEvent("DoubleClick", (*) => (OnMessage(0x200, OnPickerMouseMove, 0), CommitPickerSelection(Picker, LvProcs, targetKey, customCallback, true), PickerTipState["Active"] := false, ToolTip()))
    BtnAdd.OnEvent("Click", (*) => (OnMessage(0x200, OnPickerMouseMove, 0), CommitPickerSelection(Picker, LvProcs, targetKey, customCallback, false), PickerTipState["Active"] := false, ToolTip()))

    Picker.Show("AutoSize Center Hide")
    GaLockDarkSearchBox(Picker, lblFilter, EdtSearch)
    try DllCall("AnimateWindow", "Ptr", Picker.Hwnd, "UInt", 160, "UInt", 0x40000 | 0x4 | 0x20000)
    Picker.Show("Center")
}
GaLockDarkSearchBox(guiObj, lblCtrl, editCtrl) {
    if !GaIsDarkMode() {
        return    ; Light Mode keeps the normal colours
    }
    try {
        guiObj.BackColor := "141414"
    }
    try {
        lblCtrl.Opt("cFFFFFF")
        lblCtrl.Redraw()
    }
    try {
        editCtrl.Opt("cFFFFFF Background1E1E1E")
        DllCall("uxtheme\SetWindowTheme", "Ptr", editCtrl.Hwnd, "Str", "DarkMode_CFD", "Ptr", 0)
        editCtrl.Redraw()
    }
}

OnPickerMouseMove(wParam, lParam, msg, hwnd) {
    global PickerTipState
    if (!PickerTipState.Has("Active") || !PickerTipState["Active"]) {
        return
    }
    if (hwnd != PickerTipState["Hwnd"]) {
        if (PickerTipState["LastKey"] != "") {
            PickerTipState["LastKey"] := ""
            ToolTip()
        }
        return
    }

    x := lParam & 0xFFFF
    y := (lParam >> 16) & 0xFFFF
    if (x & 0x8000)
        x -= 0x10000
    if (y & 0x8000)
        y -= 0x10000

    lvHit := Buffer(28, 0)
    NumPut("Int", x, lvHit, 0)
    NumPut("Int", y, lvHit, 4)
    hitRow := SendMessage(0x1039, 0, lvHit.Ptr, hwnd)
    subItem := NumGet(lvHit, 16, "Int")

    rowIndex := hitRow + 1
    rows := PickerTipState["Rows"]
    if (hitRow < 0 || rowIndex < 1 || rowIndex > rows.Length) {
        if (PickerTipState["LastKey"] != "") {
            PickerTipState["LastKey"] := ""
            ToolTip()
        }
        return
    }

    key := rowIndex ":" subItem
    if (key = PickerTipState["LastKey"]) {
        return
    }
    PickerTipState["LastKey"] := key

    item := rows[rowIndex]
    tipText := "Process: " item["exe"]
    if (item["title"] != "") {
        tipText .= "`nWindow: " item["title"]
    }
    if (item["path"] != "") {
        tipText .= "`nPath: " item["path"]
    }
    ToolTip(tipText)
}

GetUniqueRunningProcesses(excludeSet := 0) {
    seen := Map()
    results := []
    wmiOk := false
    hasExcl := IsObject(excludeSet)

    try {
        wmi := ComObjGet("winmgmts:")
        for proc in wmi.ExecQuery("SELECT Name, ProcessId, ExecutablePath FROM Win32_Process") {
            wmiOk := true
            exe := proc.Name
            low := StrLower(exe)
            if (!exe || seen.Has(low) || (hasExcl && excludeSet.Has(low))) {
                continue
            }
            if (exe ~= "i)^(svchost|conhost|csrss|smss|wininit|services|lsass|dwm|fontdrvhost|RuntimeBroker|dllhost|taskhostw|sihost|ctfmon|System|Idle)\.exe$") {
                continue
            }
            seen[low] := true

            title := ""
            for hwnd in WinGetList("ahk_pid " proc.ProcessId) {
                t := WinGetTitle(hwnd)
                if (t != "" && WinGetStyle(hwnd) & 0x10000000) {
                    title := t
                    break
                }
            }

            exePath := ""
            try exePath := ProcessGetPath(proc.ProcessId)
            if (exePath = "" && proc.ExecutablePath) {
                exePath := proc.ExecutablePath
            }

            info := (title != "") ? title : exePath
            results.Push(Map("exe", exe, "title", title, "path", exePath, "info", info))
        }
    }

    if (!wmiOk || results.Length = 0) {
        for hwnd in WinGetList() {
            pid := WinGetPID(hwnd)
            if (!pid) {
                continue
            }
            exePath := ""
            try exePath := ProcessGetPath(pid)
            if (exePath = "") {
                continue
            }
            SplitPath(exePath, &exe)
            low := StrLower(exe)
            if (!exe || seen.Has(low) || (hasExcl && excludeSet.Has(low))) {
                continue
            }
            seen[low] := true
            title := WinGetTitle(hwnd)
            info := (title != "") ? title : exePath
            results.Push(Map("exe", exe, "title", title, "path", exePath, "info", info))
        }
    }

    return results
}

PopulatePickerList(Lv, procArray, filterText) {
    Lv.Opt("-Redraw")
    Lv.Delete()
    visibleRows := []
    needle := StrLower(Trim(filterText))
    for item in procArray {
        if (needle = "" || InStr(StrLower(item["exe"]), needle) || InStr(StrLower(item["info"]), needle) || InStr(StrLower(item["path"]), needle)) {
            Lv.Add(, item["exe"], item["info"])
            visibleRows.Push(item)
        }
    }
    Lv.Opt("+Redraw")
    return visibleRows
}

CommitPickerSelection(PickerGui, Lv, targetKey, customCallback := 0, isDoubleClick := false) {
    picked := []
    if (targetKey = "CloseApps" && !isDoubleClick) {
        row := 0
        Loop {
            row := Lv.GetNext(row, "Checked")
            if !row {
                break
            }
            picked.Push(Lv.GetText(row, 1))
        }
    }
    if (picked.Length = 0) {
        row := Lv.GetNext(0)
        if (row) {
            picked.Push(Lv.GetText(row, 1))
        }
    }
    for chosenExe in picked {
        if (IsObject(customCallback)) {
            customCallback(chosenExe)
        } else if (targetKey != "") {
            AddExeToConfigList(targetKey, chosenExe)
        }
    }
    PickerGui.Destroy()
}

; ==============================================================================
; CONFIG PERSISTENCE & UI HELPERS
; ==============================================================================
AddExeFromFile(targetKey) {
    selected := FileSelect(1, , "Select Executable", "Executables (*.exe)")
    if (selected = "") {
        return
    }
    SplitPath(selected, &fileName)
    AddExeToConfigList(targetKey, fileName)
}

AddExeToConfigList(targetKey, exeName) {
    global DraftCfg, AutoUI

    if (targetKey = "TriggerGames") {
        for existing in DraftCfg["TriggerGames"] {
            if (StrLower(existing) = StrLower(exeName)) {
                SetActiveGameEditor(existing)
                return
            }
        }
        DraftCfg["TriggerGames"].Push(exeName)
        key := StrLower(exeName)
        if !DraftCfg["PerGameApps"].Has(key) {
            DraftCfg["PerGameApps"][key] := []
        }
        if AutoUI.Has("LbGames") {
            try AutoUI["LbGames"].Add([exeName])
            try AutoUI["LbGames"].Choose(exeName)    ; select the new game (the list is sorted, so choose it by its text)
        }
        SetActiveGameEditor(exeName)
        MarkAutomationDirty()
        return
    }

    gameExe := GetSelectedTriggerGame()
    if (gameExe = "") {
        MsgBox("Add or select a Trigger Game first so its apps can be configured.", "Select Trigger Game", "Icon!")
        return
    }
    gKey := StrLower(gameExe)
    if !DraftCfg["PerGameApps"].Has(gKey) {
        DraftCfg["PerGameApps"][gKey] := []
    }
    for existing in DraftCfg["PerGameApps"][gKey] {
        if (StrLower(existing) = StrLower(exeName)) {
            return
        }
    }
    DraftCfg["PerGameApps"][gKey].Push(exeName)
    if AutoUI.Has("LbApps") {
        try AutoUI["LbApps"].Add([exeName])
    }
    MarkAutomationDirty()
}

RemoveSelectedTriggerGame() {
    global DraftCfg, AutoUI
    if !AutoUI.Has("LbGames") {
        return
    }
    idx := AutoUI["LbGames"].Value
    if (!idx) {
        return
    }
    selectedText := AutoUI["LbGames"].Text
    AutoUI["LbGames"].Delete(idx)

    newArr := []
    for item in DraftCfg["TriggerGames"] {
        if (StrLower(item) != StrLower(selectedText)) {
            newArr.Push(item)
        }
    }
    DraftCfg["TriggerGames"] := newArr
    DraftCfg["PerGameApps"].Delete(StrLower(selectedText))
    SelectInitialTriggerGame()
    MarkAutomationDirty()
}

ResetAllTriggerGames() {
    global DraftCfg, AutoUI
    if (DraftCfg["TriggerGames"].Length = 0 && DraftCfg["PerGameApps"].Count = 0) {
        return
    }
    DraftCfg["TriggerGames"] := []
    DraftCfg["PerGameApps"] := Map()
    if AutoUI.Has("LbGames") {
        try AutoUI["LbGames"].Delete()
    }
    SelectInitialTriggerGame()
    MarkAutomationDirty()
}

RemoveSelectedGameApp() {
    global DraftCfg, AutoUI
    gameExe := GetSelectedTriggerGame()
    if (gameExe = "" || !AutoUI.Has("LbApps")) {
        return
    }
    idx := AutoUI["LbApps"].Value
    if (!idx) {
        return
    }
    selectedText := AutoUI["LbApps"].Text
    AutoUI["LbApps"].Delete(idx)

    gKey := StrLower(gameExe)
    newArr := []
    if DraftCfg["PerGameApps"].Has(gKey) {
        for item in DraftCfg["PerGameApps"][gKey] {
            if (StrLower(item) != StrLower(selectedText)) {
                newArr.Push(item)
            }
        }
    }
    DraftCfg["PerGameApps"][gKey] := newArr
    MarkAutomationDirty()
}

ResetAllGameApps() {
    global DraftCfg, AutoUI
    gameExe := GetSelectedTriggerGame()
    if (gameExe = "" || !AutoUI.Has("LbApps")) {
        return
    }
    gKey := StrLower(gameExe)
    if (!DraftCfg["PerGameApps"].Has(gKey) || DraftCfg["PerGameApps"][gKey].Length = 0) {
        return
    }
    DraftCfg["PerGameApps"][gKey] := []
    try AutoUI["LbApps"].Delete()
    MarkAutomationDirty()
}

BrowseFileSetting(cfgKey, editKey, dialogTitle, filter) {
    global DraftCfg, AutoUI
    selected := FileSelect(1, DraftCfg[cfgKey], dialogTitle, filter)
    if (selected = "") {
        return
    }
    DraftCfg[cfgKey] := selected
    if AutoUI.Has(editKey) {
        AutoUI[editKey].Value := selected
    }
    MarkAutomationDirty()
}

OnToggleForceClose(ctrl, *) {
    global DraftCfg
    DraftCfg["ForceClose"] := !!ctrl.Value
    MarkAutomationDirty()
}

OnToggleAutomation(ctrl, *) {
    global DraftCfg
    DraftCfg["Enabled"] := !!ctrl.Value
    UpdateAutomationControlsState()
    MarkAutomationDirty()
}

OnToggleGsyncAutomation(ctrl, *) {
    global DraftCfg, AutoUI
    DraftCfg["GsyncEnabled"] := !!ctrl.Value
    if AutoUI.Has("TxtGsyncControl") {
        AutoUI["TxtGsyncControl"].Text := GetGsyncControlStatusText()
    }
    UpdateAutomationControlsState()
    MarkAutomationDirty()
}

OnDelayChanged(ctrl, *) {
    global DraftCfg
    if (ctrl.Value = "" || !IsNumber(ctrl.Value)) {
        return
    }
    DraftCfg["ExitDelaySec"] := Max(0, Integer(Float(ctrl.Value)))
    MarkAutomationDirty()
}

LoadAutomationConfig() {
    global AutoCfg, AutoIniPath, LastAppliedGsyncState, GsyncStateKnown, LiveGsyncState, GsyncApplyFailed    ; [gsync-fix] the last two were missing: the saved state was written to throw-away locals, so the label/badge never matched the real state

    ; [persist-fix] These used to be forced to 0 / empty on every start, so "Enable Game Automation", "Enable G-Sync Automation",
    ; the trigger games and the per-game app lists all reset after every reload. They are now read back from the ini.
    AutoCfg["Enabled"]      := (IniRead(AutoIniPath, "General", "Enabled", "0") = "1") ? 1 : 0
    AutoCfg["ForceClose"]   := IniRead(AutoIniPath, "General", "ForceClose", "0") = "1"
    AutoCfg["GsyncEnabled"] := (IniRead(AutoIniPath, "General", "GsyncEnabled", "0") = "1") ? 1 : 0
    exitDelay := IniRead(AutoIniPath, "General", "ExitDelaySec", "6")
    AutoCfg["ExitDelaySec"] := IsInteger(exitDelay) ? Max(0, Integer(exitDelay)) : 6
    AutoCfg["NpiExe"]       := IniRead(AutoIniPath, "Paths", "NpiExe", "")
    AutoCfg["NipOff"]       := IniRead(AutoIniPath, "Paths", "NipOff", "")
    AutoCfg["NipOn"]        := IniRead(AutoIniPath, "Paths", "NipOn", "")

    ; Restore the last state that was really applied (default ON = your normal G-Sync setting)
    savedGs := StrUpper(IniRead(AutoIniPath, "State", "LastGsyncState", ""))
    LastAppliedGsyncState := (savedGs = "OFF") ? "OFF" : "ON"
    GsyncStateKnown := (savedGs = "OFF" || savedGs = "ON")    ; [gsync-fix] no saved state = unknown, not "ON"
    LiveGsyncState := GsyncStateKnown ? ((savedGs = "OFF") ? "Disabled" : "Enabled") : "Unknown"

    AutoCfg["TriggerGames"] := []
    AutoCfg["PerGameApps"] := Map()
    for gameExe in StrSplit(IniRead(AutoIniPath, "Lists", "TriggerGames", ""), "|") {
        gameExe := Trim(gameExe)
        if (gameExe = "") {
            continue
        }
        AutoCfg["TriggerGames"].Push(gameExe)
        apps := []
        for appItem in StrSplit(IniRead(AutoIniPath, "GameApps", StrLower(gameExe), ""), "|") {
            appItem := Trim(appItem)
            if (appItem != "") {
                apps.Push(appItem)
            }
        }
        AutoCfg["PerGameApps"][StrLower(gameExe)] := apps
    }
}

SaveAutomationConfig() {
    global AutoCfg, AutoIniPath, LastAppliedGsyncState, GsyncStateKnown
    try IniDelete(AutoIniPath, "Trust")    ; pressing Apply = "yes, trust the NVPI file as it is now" (re-pinned on its next elevated use)
    IniWrite(AutoCfg["Enabled"], AutoIniPath, "General", "Enabled")
    IniWrite(AutoCfg.Has("ForceClose") && AutoCfg["ForceClose"] ? 1 : 0, AutoIniPath, "General", "ForceClose")
    IniWrite(AutoCfg.Has("GsyncEnabled") ? (AutoCfg["GsyncEnabled"] ? 1 : 0) : 1, AutoIniPath, "General", "GsyncEnabled")
    IniWrite(AutoCfg["ExitDelaySec"], AutoIniPath, "General", "ExitDelaySec")
    IniWrite(AutoCfg["NpiExe"], AutoIniPath, "Paths", "NpiExe")
    IniWrite(AutoCfg["NipOff"], AutoIniPath, "Paths", "NipOff")
    IniWrite(AutoCfg["NipOn"], AutoIniPath, "Paths", "NipOn")
    if GsyncStateKnown {
        IniWrite(LastAppliedGsyncState, AutoIniPath, "State", "LastGsyncState")
    }
    IniWrite(GaJoinArray(AutoCfg["TriggerGames"], "|"), AutoIniPath, "Lists", "TriggerGames")
    try IniDelete(AutoIniPath, "GameApps")

    for gameExe in AutoCfg["TriggerGames"] {
        gKey := StrLower(gameExe)
        appList := AutoCfg["PerGameApps"].Has(gKey) ? AutoCfg["PerGameApps"][gKey] : []
        IniWrite(GaJoinArray(appList, "|"), AutoIniPath, "GameApps", gKey)
    }
}

; ------------------------------------------------------------------------------
; Game icon in the status line
; The icon is looked up only when the active game CHANGES (not every tick) and the handle is cached per exe, so Game Mode
; costs nothing extra while it runs. The exe path comes from the running process and is remembered in AutomationConfig.ini
; ([IconPaths]) so "Test Game Mode" can still show it when the game is closed.
; ------------------------------------------------------------------------------
GaSyncStatusIcon() {
    global AutoUI, IsGameModeActive, ActiveTriggerGame, GaStatusIconGame
    if !AutoUI.Has("PicGame") {
        return
    }
    want := IsGameModeActive ? ActiveTriggerGame : ""
    if (want = GaStatusIconGame) {
        return
    }
    if (want != "") {
        ; Only show while the Automation tab is on screen, otherwise the icon would float over another tab.
        ; Not marked as applied, so it is picked up on a later tick once the tab is visible.
        vis := false
        try vis := DllCall("IsWindowVisible", "Ptr", AutoUI["TxtStatus"].Hwnd, "Int")
        if !vis {
            return
        }
    }
    GaStatusIconGame := want
    hIcon := (want != "") ? GaGetGameIcon(want) : 0
    try {
        if hIcon {
            SendMessage(0x172, 1, hIcon, AutoUI["PicGame"])    ; STM_SETIMAGE, IMAGE_ICON (the icon stays owned by the cache)
            AutoUI["PicGame"].Visible := true
        } else {
            AutoUI["PicGame"].Visible := false
        }
        GaPlaceStatusIcon(hIcon ? true : false)
    }
}

; Puts the icon directly after the last character of the status text. The text's real width is measured, so the icon follows
; the text however long the game name is (and whether the label is left, centre or right aligned).
GaPlaceStatusIcon(shown := unset) {
    global AutoUI, GaStatusIconShown
    if IsSet(shown) {
        GaStatusIconShown := shown
    }
    if (!GaStatusIconShown || !AutoUI.Has("PicGame") || !AutoUI.Has("TxtStatus")) {
        return
    }
    try {
        st := AutoUI["TxtStatus"]
        st.GetPos(&tx, &ty, &tw, &th)
        textW := Round(GaMeasureText(st, st.Text) * 96 / A_ScreenDPI)    ; measured in screen pixels; GetPos / Move use unscaled GUI units
        align := WinGetStyle("ahk_id " st.Hwnd) & 3    ; SS_LEFT 0, SS_CENTER 1, SS_RIGHT 2
        textLeft := (align = 2) ? (tx + tw - textW) : (align = 1) ? (tx + (tw - textW) // 2) : tx
        if (align = 2) {
            iconX := Max(tx, textLeft - 28)    ; right-aligned text: the badge sits to the LEFT of it, so it never covers the last letters
        } else {
            iconX := Min(textLeft + textW + 6, tx + tw - 22)    ; 6 px gap, never past the right edge of the label
        }
        AutoUI["PicGame"].Move(iconX, ty + (th - 22) // 2)    ; vertically centred on the text line
    }
}

; Pixel width of a string in a control's own font
GaMeasureText(ctrl, text) {
    w := 0
    hdc := DllCall("GetDC", "Ptr", ctrl.Hwnd, "Ptr")
    if !hdc {
        return 0
    }
    try {
        hFont := SendMessage(0x31, 0, 0, ctrl)    ; WM_GETFONT
        old := hFont ? DllCall("SelectObject", "Ptr", hdc, "Ptr", hFont, "Ptr") : 0
        sz := Buffer(8, 0)
        DllCall("GetTextExtentPoint32W", "Ptr", hdc, "Str", text, "Int", StrLen(text), "Ptr", sz)
        w := NumGet(sz, 0, "Int")
        if old {
            DllCall("SelectObject", "Ptr", hdc, "Ptr", old)
        }
    }
    DllCall("ReleaseDC", "Ptr", ctrl.Hwnd, "Ptr", hdc)
    return w
}

; Small icon handle for a trigger game exe name (0 when its path is not known). Cached per exe.
GaGetGameIcon(exeName) {
    global GaIconCache
    key := StrLower(exeName)
    if GaIconCache.Has(key) {
        return GaIconCache[key]
    }
    path := GaResolveGameExePath(exeName)
    if (path = "") {
        return 0
    }
    hIcon := 0
    try {    ; 22 px icon straight from the exe (sharper than stretching the 16 px one); handle is owned by this cache
        h := 0
        if (DllCall("User32\PrivateExtractIconsW", "Str", path, "Int", 0, "Int", 22, "Int", 22, "Ptr*", &h, "Ptr", 0, "UInt", 1, "UInt", 0, "UInt") && h) {
            hIcon := h
        }
    }
    if !hIcon {
        try {
            fn := %("GetExeIconHandle")%    ; the engine's own icon cache (OLED_Engine.ahk), shared with Live Status
            hIcon := fn(path)
        }
    }
    if !hIcon {    ; standalone run, or the engine helper is not available
        try {
            hLarge := 0, hSmall := 0
            DllCall("shell32\ExtractIconExW", "Str", path, "Int", 0, "Ptr*", &hLarge, "Ptr*", &hSmall, "UInt", 1, "UInt")
            if hLarge {
                DllCall("DestroyIcon", "Ptr", hLarge)
            }
            hIcon := hSmall
        }
    }
    if hIcon {
        GaIconCache[key] := hIcon
    }
    return hIcon
}

GaResolveGameExePath(exeName) {
    global GaIconPathMem, AutoIniPath
    key := StrLower(exeName)
    path := ""
    pid := ProcessExist(exeName)
    if pid {
        try path := ProcessGetPath(pid)
    }
    if (IsLocalPath(path) && FileExist(path)) {
        if (!GaIconPathMem.Has(key) || GaIconPathMem[key] != path) {
            GaIconPathMem[key] := path
            try IniWrite(path, AutoIniPath, "IconPaths", key)
        }
        return path
    }
    if !GaIconPathMem.Has(key) {
        saved := ""
        try saved := IniRead(AutoIniPath, "IconPaths", key, "")
        GaIconPathMem[key] := saved
    }
    saved := GaIconPathMem[key]
    return (IsLocalPath(saved) && FileExist(saved)) ? saved : ""
}

GaJoinArray(arr, delim) {
    out := ""
    for idx, val in arr {
        out .= (idx > 1 ? delim : "") . val
    }
    return out
}

GaIsDarkMode() {
    try {
        return !!%("UI_Dark_Mode")%
    }
    return false
}

GaStyle(ctrl, dark, muted := false) {
    try {
        fn := %("StyleControlTheme")%
        fn(ctrl, dark, muted)
    }
}

GaSectionBox(guiObj, x, y, w, h, titleText, dark) {
    try {
        fn := %("AddSectionBox")%
        return fn(guiObj, x, y, w, h, titleText, dark)
    } catch {
        return guiObj.AddGroupBox("x" x " y" y " w" w " h" h, titleText)
    }
}

GaTip(ctrl, tipText) {
    try {
        fn := %("RegisterTip")%
        fn(ctrl, tipText)
    }
}

GaLog(msg) {
    try {
        fn := %("DebugLogEvent")%
        fn(msg)
    }
}
; END OF FILE

; ==============================================================================
; G-Sync badge: a small rounded label drawn with GDI+ and shown in a picture control
; ==============================================================================
; "ON", "OFF" or "NA" (same source as the text label: the state OLED Engine last applied / detected)
GaGsyncBadgeState() {
    global LiveGsyncState, LastAppliedGsyncState, PendingAction, ActionDeadline, AutoCfg, GsyncStateKnown, GsyncApplyFailed
    if (PendingAction != "" && ActionDeadline > 0 && (!AutoCfg.Has("GsyncEnabled") || AutoCfg["GsyncEnabled"])) {
        return PendingAction "|" Max(1, Ceil((ActionDeadline - A_TickCount) / 1000))
    }
    if (LiveGsyncState = "Unsupported" || GsyncApplyFailed || !GsyncStateKnown) {
        return "NA"
    }
    if (LiveGsyncState = "Enabled") {
        return "ON"
    }
    if (LiveGsyncState = "Disabled") {
        return "OFF"
    }
    return (LastAppliedGsyncState = "OFF") ? "OFF" : "ON"
}

; The window colour, so the rounded corners blend in (RRGGBB as a number)
GaBadgeBgRgb(ctrl) {
    try {
        if DllCall("IsWindowVisible", "Ptr", ctrl.Hwnd, "Int") {
            rc := Buffer(16, 0)
            if DllCall("GetWindowRect", "Ptr", ctrl.Hwnd, "Ptr", rc, "Int") {
                sx := NumGet(rc, 0, "Int") + 2
                sy := NumGet(rc, 4, "Int") - 4
                pt := (sx & 0xFFFFFFFF) | (sy << 32)
                hw := DllCall("WindowFromPoint", "Int64", pt, "Ptr")
                if (hw && hw != ctrl.Hwnd && (hw = ctrl.Gui.Hwnd || DllCall("IsChild", "Ptr", ctrl.Gui.Hwnd, "Ptr", hw, "Int"))) {
                    hdc := DllCall("GetDC", "Ptr", 0, "Ptr")
                    if hdc {
                        bgr := DllCall("GetPixel", "Ptr", hdc, "Int", sx, "Int", sy, "UInt")
                        DllCall("ReleaseDC", "Ptr", 0, "Ptr", hdc)
                        if (bgr != 0xFFFFFFFF) {
                            return ((bgr & 0xFF) << 16) | (bgr & 0xFF00) | ((bgr >> 16) & 0xFF)
                        }
                    }
                }
            }
        }
    }
    hex := ""
    try hex := ctrl.Gui.BackColor
    if RegExMatch(hex, "i)^(0x)?([0-9a-f]{6})$", &m) {
        return Integer("0x" m[2])
    }
    return GaIsDarkMode() ? 0x202020 : 0xF0F0F0
}

GaUpdateGsyncBadge(force := false) {
    global AutoUI
    static lastKey := ""
    if !AutoUI.Has("PicBadge") {
        return
    }
    pic := AutoUI["PicBadge"]
    state := GaGsyncBadgeState()
    bg := GaBadgeBgRgb(pic)
    key := state "|" bg "|" A_ScreenDPI
    if (!force && key = lastKey) {
        return
    }
    hbm := GaGsyncBadgeBitmap(state, bg)
    if !hbm {
        return
    }
    lastKey := key
    try {
        SendMessage(0x172, 0, hbm, pic)    ; STM_SETIMAGE, IMAGE_BITMAP (the bitmaps stay owned by the cache below)
        pic.Redraw()
    }
}

GaGsyncBadgeBitmap(state, bgRgb) {
    static token := 0, cache := Map()
    key := state "|" bgRgb "|" A_ScreenDPI
    if cache.Has(key) {
        return cache[key]
    }
    if !token {
        DllCall("LoadLibrary", "Str", "gdiplus")
        si := Buffer(24, 0)
        NumPut("UInt", 1, si, 0)
        if (DllCall("gdiplus\GdiplusStartup", "Ptr*", &token, "Ptr", si, "Ptr", 0) != 0) {
            token := 0
            return 0
        }
    }
    if InStr(state, "|") {
        parts := StrSplit(state, "|")
        fillCol := 0xFFFBBF24, txtCol := 0xFF1A1405, label := parts[1] " in " parts[2] "s"
    } else if (state = "ON") {
        fillCol := 0xFF76B900, txtCol := 0xFF0A0A0A, label := "G-SYNC ON"
    } else if (state = "OFF") {
        fillCol := 0xFFF28B82, txtCol := 0xFF1A0A0A, label := "G-SYNC OFF"
    } else {
        fillCol := 0xFF52525B, txtCol := 0xFFE4E4E7, label := "G-SYNC N/A"
    }
    s := A_ScreenDPI / 96
    w := Round(106 * s)
    h := Round(24 * s)
    d := h - 1
    bmp := 0, gfx := 0, path := 0, brFill := 0, brTxt := 0, fam := 0, font := 0, fmt := 0, hbm := 0
    DllCall("gdiplus\GdipCreateBitmapFromScan0", "Int", w, "Int", h, "Int", 0, "Int", 0x26200A, "Ptr", 0, "Ptr*", &bmp)
    if !bmp {
        return 0
    }
    DllCall("gdiplus\GdipGetImageGraphicsContext", "Ptr", bmp, "Ptr*", &gfx)
    DllCall("gdiplus\GdipSetSmoothingMode", "Ptr", gfx, "Int", 4)
    DllCall("gdiplus\GdipSetTextRenderingHint", "Ptr", gfx, "Int", 4)
    DllCall("gdiplus\GdipGraphicsClear", "Ptr", gfx, "UInt", 0xFF000000 | bgRgb)
    ; pill shape: a left and a right half circle joined by straight edges
    DllCall("gdiplus\GdipCreatePath", "Int", 0, "Ptr*", &path)
    DllCall("gdiplus\GdipAddPathArc", "Ptr", path, "Float", 0, "Float", 0, "Float", d, "Float", d, "Float", 90, "Float", 180)
    DllCall("gdiplus\GdipAddPathArc", "Ptr", path, "Float", w - 1 - d, "Float", 0, "Float", d, "Float", d, "Float", 270, "Float", 180)
    DllCall("gdiplus\GdipClosePathFigure", "Ptr", path)
    DllCall("gdiplus\GdipCreateSolidFill", "UInt", fillCol, "Ptr*", &brFill)
    DllCall("gdiplus\GdipFillPath", "Ptr", gfx, "Ptr", brFill, "Ptr", path)
    ; status dot + text (no wrapping, so the label can never break onto a second line)
    DllCall("gdiplus\GdipCreateSolidFill", "UInt", txtCol, "Ptr*", &brTxt)
    dot := 8 * s
    DllCall("gdiplus\GdipFillEllipse", "Ptr", gfx, "Ptr", brTxt, "Float", 12 * s, "Float", (h - dot) / 2, "Float", dot, "Float", dot)
    DllCall("gdiplus\GdipCreateFontFamilyFromName", "WStr", "Segoe UI", "Ptr", 0, "Ptr*", &fam)
    DllCall("gdiplus\GdipCreateFont", "Ptr", fam, "Float", 12 * s, "Int", 1, "Int", 2, "Ptr*", &font)    ; bold, size in pixels
    DllCall("gdiplus\GdipCreateStringFormat", "Int", 0x1000, "UShort", 0, "Ptr*", &fmt)    ; 0x1000 = no wrap
    DllCall("gdiplus\GdipSetStringFormatAlign", "Ptr", fmt, "Int", 1)
    DllCall("gdiplus\GdipSetStringFormatLineAlign", "Ptr", fmt, "Int", 1)
    rf := Buffer(16, 0)
    NumPut("Float", 20 * s, "Float", 0, "Float", w - 24 * s, "Float", h, rf)
    DllCall("gdiplus\GdipDrawString", "Ptr", gfx, "WStr", label, "Int", -1, "Ptr", font, "Ptr", rf, "Ptr", fmt, "Ptr", brTxt)
    DllCall("gdiplus\GdipCreateHBITMAPFromBitmap", "Ptr", bmp, "Ptr*", &hbm, "UInt", 0xFF000000 | bgRgb)
    DllCall("gdiplus\GdipDeleteStringFormat", "Ptr", fmt)
    DllCall("gdiplus\GdipDeleteFont", "Ptr", font)
    DllCall("gdiplus\GdipDeleteFontFamily", "Ptr", fam)
    DllCall("gdiplus\GdipDeleteBrush", "Ptr", brTxt)
    DllCall("gdiplus\GdipDeleteBrush", "Ptr", brFill)
    DllCall("gdiplus\GdipDeletePath", "Ptr", path)
    DllCall("gdiplus\GdipDeleteGraphics", "Ptr", gfx)
    DllCall("gdiplus\GdipDisposeImage", "Ptr", bmp)
    if hbm {
        if (cache.Count >= 64) {    ; countdown badges add one bitmap per second value: keep the cache bounded
            for , old in cache
                DllCall("DeleteObject", "Ptr", old)
            cache.Clear()
        }
        cache[key] := hbm
    }
    return hbm
}
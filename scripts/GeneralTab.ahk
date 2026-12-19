; ==============================================================================
; GeneralTab.ahk - The General tab of the Settings window ("Icons, Menu & Games")
; ------------------------------------------------------------------------------
;   BuildGeneralTab   lays out the tab: Theme (dark mode, accent, backdrop, eyedropper), startup options,
;                     tray menu order list, competitive-game / never-dim / media / browser lists, settings backup,
;                     export / import.
; What the rest of OpenSettingsGui needs from it is returned as an object (the Apply handler reads these controls):
;   chkDarkMode chkHideTray chkShareNever chkStartMin chkStartWin edtBrowsers edtCompGames edtExcludedProcs edtMediaPlayers
; It also sets three shared globals the tray list code at the bottom of this file uses: trayListViewCtrl, trayDraftRef, trayRefreshFn
; (the globals themselves are created at the top of OLED_Engine.ahk).
; Logic behind it: AppLifecycle.ahk (start with Windows), SettingsStore.ahk (list parsing / tray defaults),
;   WindowContext.ahk + NeverDim.ahk (how the lists are used), SettingsPortability.ahk (export / import).
; Tray menu order list (drag to reorder), moved here from OLED_Engine.ahk unchanged: PopulateTrayListView, HitTestTrayListViewRow, SetTrayDropHighlight, OnLvBeginDrag, OnLeftButtonUp, GetTrayItemDisplayName.
; Included from OLED_Engine.ahk (after the other module includes).
; ==============================================================================

BuildGeneralTab(g, tabs, lay, iconsTabIdx) {
    global UI_Dark_Mode, UI_Accent_Color, UI_Accent_Mode, UI_Custom_Color, ThemeBackdropActive, ThemeSurfaceRgb, Start_With_Windows, Start_Minimized, Hide_Tray_Icon, Run_As_Admin, Never_Dim_On_Share, Comp_Games_List, Excluded_Processes_List, TrayMenuItems, trayListViewCtrl, trayDraftRef, trayRefreshFn

    tabs.UseTab(iconsTabIdx)

            AddSectionBox(g, lay.bx, 44, lay.bw, 62, "Theme", UI_Dark_Mode)
    chkDarkMode := g.AddCheckbox("x42 y68 w110 Checked" UI_Dark_Mode, "Dark Mode")
    StyleControlTheme(chkDarkMode, UI_Dark_Mode)
    chkDarkMode.OnEvent("Click", (*) => ToggleDarkModeLive(chkDarkMode.Value))
    btnCustomColor := g.AddButton("x156 y65 w100 h26", "Custom Color")
    btnEyedropper  := g.AddButton("x260 y65 w88 h26", "Eyedropper")
    btnAccent      := g.AddButton("x352 y65 w62 h26", "Accent")
    btnResetColor  := g.AddButton("x418 y65 w52 h26", "Reset")
            ddlW := 160
    ddlBackdrop    := g.AddDropDownList("x" Max(478, lay.ir - ddlW) " y66 w" ddlW " Choose" BackdropIndex(), ["Backdrop: None", "Backdrop: Mica", "Backdrop: Mica Alt", "Backdrop: Acrylic"])
    colorNow := ((UI_Custom_Color != "") ? ("#" UI_Custom_Color) : "Default") " / " ((UI_Accent_Mode = "custom" && UI_Accent_Color != "") ? ("#" UI_Accent_Color) : "Windows")
    StyleControlTheme(ddlBackdrop, UI_Dark_Mode)
    if !BackdropSupported() {
        ddlBackdrop.Enabled := false
    }
    StyleControlTheme(btnCustomColor, UI_Dark_Mode)
    StyleControlTheme(btnEyedropper, UI_Dark_Mode)
    StyleControlTheme(btnAccent, UI_Dark_Mode)
    StyleControlTheme(btnResetColor, UI_Dark_Mode)
    if ThemeBackdropActive {
    chkDarkMode.Enabled    := false
    btnCustomColor.Enabled := false
    btnEyedropper.Enabled  := false
    }
    ddlBackdrop.OnEvent("Change", (*) => OnBackdropDropdownChange(ddlBackdrop))
    btnCustomColor.OnEvent("Click", (*) => PickCustomUiColor())
    btnEyedropper.OnEvent("Click", (*) => StartColorEyedropper())
    btnAccent.OnEvent("Click", (*) => ShowAccentMenu(btnAccent))
    btnResetColor.OnEvent("Click", (*) => ApplyCustomUiColor(""))
    RegisterTip(btnCustomColor, "Opens the Windows color picker. Your color becomes the background; inputs, dropdowns and text adapt to stay readable. Not used while a backdrop is on. Now: " colorNow)
    RegisterTip(btnEyedropper, "Sample any pixel color on your screen as the background. Left-click to pick, Right-click or Esc to cancel.")
    RegisterTip(btnAccent, "Choose the accent color (sliders, checkboxes, selected tab): follow Windows, or pick your own.")
    RegisterTip(btnResetColor, "Goes back to the plain Dark or Light theme.")
                    RegisterTip(ddlBackdrop, BackdropSupported()
        ? "EXPERIMENTAL. Window material behind the menu / Settings UI. On some systems text may not display. If that happens, hold Shift while launching the app or use the tray item 'Reset Window Style'. While a backdrop is on, the window stays in Dark mode and the custom background color is off (the accent color still works)."
        : "Needs Windows 11 version 22H2 (build 22621) or newer.")

    AddSectionBox(g, lay.bx, 112, lay.bw, 56, "Startup", UI_Dark_Mode)
    stW1 := Round(lay.iw * 0.27)
    stW2 := Round(lay.iw * 0.23)
    stW3 := Round(lay.iw * 0.27)
    stW4 := lay.iw - stW1 - stW2 - stW3
    chkStartWin := g.AddCheckbox("x" lay.ix " y136 w" stW1 " Checked" (Start_With_Windows || IsStartupRegistryEnabled()), "Start with Windows")
    StyleControlTheme(chkStartWin, UI_Dark_Mode)
    RegisterTip(chkStartWin, "Automatically runs OLED Engine when you sign in to Windows.")
    chkStartWin.OnEvent("Click", MarkSettingsDirty)

    chkStartMin := g.AddCheckbox("x" (lay.ix + stW1) " y136 w" stW2 " Checked" Start_Minimized, "Start minimized")
    StyleControlTheme(chkStartMin, UI_Dark_Mode)
    RegisterTip(chkStartMin, "Starts silently in the system tray without opening the Settings window on launch.")
    chkStartMin.OnEvent("Click", MarkSettingsDirty)

    chkRunAdmin := g.AddCheckbox("x" (lay.ix + stW1 + stW2) " y136 w" stW3 " Checked" Run_As_Admin, "Run as administrator")
    StyleControlTheme(chkRunAdmin, UI_Dark_Mode)
    RegisterTip(chkRunAdmin, "Starts OLED Engine with administrator rights (Windows asks for permission at each start). Needed only if it must control windows of apps that run as administrator.")
    chkRunAdmin.OnEvent("Click", OnRunAdminToggle)

    chkHideTray := g.AddCheckbox("x" (lay.ix + stW1 + stW2 + stW3) " y136 w" stW4 " Checked" Hide_Tray_Icon, "Hide tray icon")
    StyleControlTheme(chkHideTray, UI_Dark_Mode)
    RegisterTip(chkHideTray, "Hides the OLED Engine tray icon. Open Settings with the Open Settings hotkey (Hotkeys tab, default Left Ctrl+Left Alt+S). The icon is only hidden while that hotkey is registered.")
    chkHideTray.OnEvent("Click", MarkSettingsDirty)

    AddSectionBox(g, lay.bx, 174, lay.bw, 144, "Tray Menu Items", UI_Dark_Mode)
    lvColors := (UI_Dark_Mode ? "cFFFFFF" : "c000000") " Background" Format("{:06X}", ThemeSurfaceRgb)
    trayBtnX := lay.ir - 110
    lvTray := g.AddListView("x42 y196 w" (trayBtnX - 10 - 42) " h112 -Multi -HScroll NoSortHdr Grid " lvColors, ["State", "Tray Item"])
    StyleControlTheme(lvTray, UI_Dark_Mode)

    btnTrayUp     := g.AddButton("x" trayBtnX " y196 w110 h25", "Move Up")
    btnTrayDown   := g.AddButton("x" trayBtnX " y224 w110 h25", "Move Down")
    btnTrayToggle := g.AddButton("x" trayBtnX " y252 w110 h25", "Keep / Hide")
    btnTrayReset  := g.AddButton("x" trayBtnX " y282 w110 h25", "Reset Order")
    StyleControlTheme(btnTrayUp, UI_Dark_Mode)
    StyleControlTheme(btnTrayDown, UI_Dark_Mode)
    StyleControlTheme(btnTrayToggle, UI_Dark_Mode)
    StyleControlTheme(btnTrayReset, UI_Dark_Mode)

    draftTrayItems := CloneTrayItems(TrayMenuItems)
    refreshTrayListView := (selectRow := 0) => (
        lvTray.Delete(),
        PopulateTrayListView(lvTray, draftTrayItems),
        StyleControlTheme(lvTray, UI_Dark_Mode),
        (selectRow >= 1) ? lvTray.Modify(Min(draftTrayItems.Length, selectRow), "Select Focus") : 0    ; no row is selected until the user clicks one
    )
    refreshTrayListView(0)

    trayListViewCtrl := lvTray
    trayDraftRef     := draftTrayItems
    trayRefreshFn    := refreshTrayListView

    lvTray.OnNotify(-109, OnLvBeginDrag)
    lvTray.OnNotify(-12, OnLvCustomDraw)

    btnTrayUp.OnEvent("Click", (*) => (
        row := lvTray.GetNext(0, "Focused"),
        (row < 1) ? row := lvTray.GetNext(0) : 0,
        (row >= 2 && row <= draftTrayItems.Length) ? (
            moved := draftTrayItems.RemoveAt(row),
            draftTrayItems.InsertAt(row - 1, moved),
            refreshTrayListView(row - 1),
            MarkSettingsDirty()
        ) : 0
    ))
    btnTrayDown.OnEvent("Click", (*) => (
        row := lvTray.GetNext(0, "Focused"),
        (row < 1) ? row := lvTray.GetNext(0) : 0,
        (row >= 1 && row < draftTrayItems.Length) ? (
            moved := draftTrayItems.RemoveAt(row),
            draftTrayItems.InsertAt(row + 1, moved),
            refreshTrayListView(row + 1),
            MarkSettingsDirty()
        ) : 0
    ))
    btnTrayToggle.OnEvent("Click", (*) => (
        row := lvTray.GetNext(0, "Focused"),
        (row < 1) ? row := lvTray.GetNext(0) : 0,
        (row >= 1 && row <= draftTrayItems.Length) ? (
            draftTrayItems[row].enabled := !draftTrayItems[row].enabled,
            refreshTrayListView(row),
            MarkSettingsDirty()
        ) : 0
    ))
    btnTrayReset.OnEvent("Click", (*) => (
        draftTrayItems := GetDefaultTrayItems(),
        trayDraftRef := draftTrayItems,
        refreshTrayListView(0),
        MarkSettingsDirty()
    ))

   boxCompGames := AddSectionBox(g, lay.bx, 324, lay.bw, 86, "Competitive Games (.exe)", UI_Dark_Mode)
    tipCompGames := "Executable names treated as Competitive Games for longer idle delays, automatic SDR switching, and automatically disabling debug logging at startup (if you re-enable debug logging manually, it stays on for that session)."
    RegisterGroupTitleTip(boxCompGames, 180, tipCompGames)
    edtCompGames := g.AddEdit("x42 y346 w" lay.iw " h54 Multi", Comp_Games_List)
    StyleControlTheme(edtCompGames, UI_Dark_Mode)
    RegisterTip(edtCompGames, "Comma-separated .exe names treated as Competitive Games for longer idle timers, automatic SDR switching, and automatically disabling debug logging at startup.")
    edtCompGames.OnEvent("Change", MarkSettingsDirty)

    AddSectionBox(g, lay.bx, 540, lay.bw, 92, "Never Dim Apps (.exe)", UI_Dark_Mode)
    edtExcludedProcs := g.AddEdit("x42 y562 w" (lay.iw - 98) " h34 Multi", Excluded_Processes_List)
    StyleControlTheme(edtExcludedProcs, UI_Dark_Mode)
    RegisterTip(edtExcludedProcs, "Comma-separated .exe names (e.g. obs64.exe, Zoom.exe). Add :F :M :W :B :N after a name to limit when it counts (F=Fullscreen, M=Maximized, W=Windowed, B=Background, N=Minimized/tray), e.g. game.exe:F. Use :- to switch a rule off. Use the Choose button for a visual picker.")
    edtExcludedProcs.OnEvent("Change", MarkSettingsDirty)
    btnNeverDimPick := g.AddButton("x" (lay.ir - 90) " y562 w90 h30", "Choose...")
    StyleControlTheme(btnNeverDimPick, UI_Dark_Mode)
    RegisterTip(btnNeverDimPick, "Pick running apps and choose when each one keeps the screen from dimming.")
    btnNeverDimPick.OnEvent("Click", (*) => NeverDim.Open(edtExcludedProcs))
    btnNeverDimReset := g.AddButton("x" (lay.ir - 90) " y596 w90 h30", "Reset")
    StyleControlTheme(btnNeverDimReset, UI_Dark_Mode)
    RegisterTip(btnNeverDimReset, "Clears the whole Never Dim Apps list. Nothing is saved until you press Apply / Save.")
    btnNeverDimReset.OnEvent("Click", (*) => (edtExcludedProcs.Value := "", MarkSettingsDirty()))
    chkShareNever := g.AddCheckbox("x42 y600 w" (lay.iw - 98) " h24 Checked" Never_Dim_On_Share, "Never dim during screen share / live stream")
    StyleControlTheme(chkShareNever, UI_Dark_Mode)
    RegisterTip(chkShareNever, "When a call app (Discord, Root, Teams, Zoom, ...) goes fullscreen, or any app is sharing your screen or live streaming, the screens stay awake so the share never goes black. Live Status shows which app. Takes effect with Apply.")
    chkShareNever.OnEvent("Click", MarkSettingsDirty)

    boxMediaBrowsers := AddSectionBox(g, lay.bx, 416, lay.bw, 118, "Video Players && Browsers (.exe)", UI_Dark_Mode)
    tipMediaBrowsers := "Tells OLED Engine which apps count as 'watching a video', so the screen isn't dimmed while you watch.`n`n"
        . "Players: when one of these is the active window, OLED Engine checks whether it is playing. Playing = no dimming; paused = your 'Paused' idle delay is used.`n"
        . "Browsers: for streaming in a tab (YouTube, Netflix...). Playing media counts as a movie; paused while fullscreen or maximized uses the 'Paused' delay.`n`n"
        . "Add the .exe name of any player or browser that is missing. Leave a box blank to use the built-in list."
    RegisterGroupTitleTip(boxMediaBrowsers, 250, tipMediaBrowsers)
    tMediaLbl := g.AddText("x42 y442 w70 +0x100", "Players")
    edtMediaPlayers := g.AddEdit("x116 y438 w" (lay.iw - 74) " h56 Multi", GetMediaPlayersListText())
    tBrowserLbl := g.AddText("x42 y504 w70 +0x100", "Browsers")
    edtBrowsers := g.AddEdit("x116 y500 w" (lay.iw - 74) " h30 Multi", GetBrowsersListText())
    for c in [tMediaLbl, edtMediaPlayers, tBrowserLbl, edtBrowsers] {
        StyleControlTheme(c, UI_Dark_Mode)
    }
    RegisterTip(edtMediaPlayers, "Comma-separated .exe names recognized as video players (used for the paused-movie timer). Leave blank to use the built-in list.")
    RegisterTip(edtBrowsers, "Comma-separated .exe names recognized as browsers (used for fullscreen video detection). Leave blank to use the built-in list.")
    edtMediaPlayers.OnEvent("Change", MarkSettingsDirty)
    edtBrowsers.OnEvent("Change", MarkSettingsDirty)

    tBackupLbl := g.AddText("x42 y643 w100 +0x100 Hidden", "Settings Backup")
    bkW := (lay.iw - 4 * 6) // 5      ; five equal buttons that fill the whole row
    btnOpenCfg    := g.AddButton("x42 y638 w" bkW " h26", "Open Config Folder")
    btnBackupNow  := g.AddButton("x+6 yp w" bkW " h26", "Back Up Now")
    btnRestoreBak := g.AddButton("x+6 yp w" bkW " h26", "Restore Backup")
    btnExport     := g.AddButton("x+6 yp w" bkW " h26", "Export Settings")
    btnImport     := g.AddButton("x+6 yp w" bkW " h26", "Import Settings")
    StyleControlTheme(tBackupLbl, UI_Dark_Mode, true)
    StyleControlTheme(btnOpenCfg, UI_Dark_Mode)
    StyleControlTheme(btnBackupNow, UI_Dark_Mode)
    StyleControlTheme(btnRestoreBak, UI_Dark_Mode)
    RegisterTip(btnOpenCfg, "Opens the folder that holds your settings files.")
    RegisterTip(btnBackupNow, "Saves a dated copy of your last saved settings (and this script) into the 'backups' folder next to the script. Click Apply first to include pending changes.")
    RegisterTip(btnRestoreBak, "Pick a backup folder to restore. A safety copy of your current settings is made first, then OLED Engine reloads.")
    btnOpenCfg.OnEvent("Click", (*) => OpenSettingsFolder())
    btnBackupNow.OnEvent("Click", (*) => BackupSettingsNow())
    btnRestoreBak.OnEvent("Click", (*) => RestoreSettingsBackup())
    StyleControlTheme(btnExport, UI_Dark_Mode)
    StyleControlTheme(btnImport, UI_Dark_Mode)
    RegisterTip(btnExport, "Saves your applied settings, presets, zones and automation lists into one file you can copy to another PC. Stats are not included.")
    RegisterTip(btnImport, "Loads an exported settings file. A safety backup is made first, then OLED Engine reloads.")
    btnExport.OnEvent("Click", (*) => ExportSettings())
    btnImport.OnEvent("Click", (*) => SetTimer(ImportSettings, -50))

    return {chkDarkMode: chkDarkMode, chkHideTray: chkHideTray, chkShareNever: chkShareNever
        , chkStartMin: chkStartMin, chkStartWin: chkStartWin, edtBrowsers: edtBrowsers
        , edtCompGames: edtCompGames, edtExcludedProcs: edtExcludedProcs, edtMediaPlayers: edtMediaPlayers}
}

; ------------------------------------------------------------------------------
; Tray menu order list in the General tab: filling it and drag-to-reorder. Moved out of OLED_Engine.ahk unchanged.
; (OnLvBeginDrag is the list's drag-start notify; OnLeftButtonUp is registered with OnMessage in OLED_Engine.ahk.)
; ------------------------------------------------------------------------------
PopulateTrayListView(lv, items) {
    for item in items {
        lv.Add("", item.enabled ? "Keep" : "Hidden", GetTrayItemDisplayName(item.id))
    }
    lv.ModifyCol(1, 74)
    lv.ModifyCol(2, "AutoHdr")    ; last column fills the table: no empty strip on the right
}

HitTestTrayListViewRow() {
    global trayListViewCtrl, trayDraftRef
    if !IsObject(trayListViewCtrl) || trayDraftRef.Length = 0 {
        return 0
    }
    pt := Buffer(8, 0)
    if !DllCall("GetCursorPos", "Ptr", pt.Ptr) {
        return 0
    }
    DllCall("ScreenToClient", "Ptr", trayListViewCtrl.Hwnd, "Ptr", pt.Ptr)
    px := NumGet(pt, 0, "Int")
    py := NumGet(pt, 4, "Int")
    cliRc := Buffer(16, 0)
    if DllCall("GetClientRect", "Ptr", trayListViewCtrl.Hwnd, "Ptr", cliRc.Ptr) {
        cliW := NumGet(cliRc, 8, "Int")
        if (cliW > 8) {
            px := Max(4, Min(cliW - 4, px))
        }
    }

    hitBuf := Buffer(24, 0)
    NumPut("Int", px, hitBuf, 0)
    NumPut("Int", py, hitBuf, 4)
    row := DllCall("SendMessage", "Ptr", trayListViewCtrl.Hwnd, "UInt", 0x1012, "Ptr", 0, "Ptr", hitBuf.Ptr, "Int") + 1
    if (row < 1) {
        ; The pointer is not on any row (above/below a scrolled list or past the last item).
        flags := NumGet(hitBuf, 8, "UInt")
        if (flags & 0x0010) {    ; LVHT_BELOW
            return trayDraftRef.Length
        }
        if (flags & 0x0008) {    ; LVHT_ABOVE
            return 1
        }
        rcLast := Buffer(16, 0)
        NumPut("Int", 0, rcLast, 0)    ; LVIR_BOUNDS
        if (DllCall("SendMessage", "Ptr", trayListViewCtrl.Hwnd, "UInt", 0x100E, "Ptr", trayDraftRef.Length - 1, "Ptr", rcLast.Ptr, "Int")
            && py >= NumGet(rcLast, 12, "Int")) {
            return trayDraftRef.Length
        }
        return 1
    }
    if (row > trayDraftRef.Length) {
        return trayDraftRef.Length
    }
    return row
}

SetTrayDropHighlight(row) {
    global dragTrayHighlightRow, trayListViewCtrl
    if !IsObject(trayListViewCtrl) {
        return
    }
    if (dragTrayHighlightRow >= 1) {
        lvItemClear := Buffer(A_PtrSize * 9 + 16, 0)
        NumPut("UInt", 0, lvItemClear, 12)
        NumPut("UInt", 0x0008, lvItemClear, 16)
        DllCall("SendMessage", "Ptr", trayListViewCtrl.Hwnd, "UInt", 0x102B, "Ptr", dragTrayHighlightRow - 1, "Ptr", lvItemClear.Ptr)
    }
    dragTrayHighlightRow := row
    if (row >= 1) {
        lvItemSet := Buffer(A_PtrSize * 9 + 16, 0)
        NumPut("UInt", 0x0008, lvItemSet, 12)
        NumPut("UInt", 0x0008, lvItemSet, 16)
        DllCall("SendMessage", "Ptr", trayListViewCtrl.Hwnd, "UInt", 0x102B, "Ptr", row - 1, "Ptr", lvItemSet.Ptr)
    }
}

OnLvBeginDrag(lvCtrl, lParam) {
    global dragTraySourceRow, isDraggingTrayRow, trayListViewCtrl
    if !IsObject(trayListViewCtrl) || (lvCtrl.Hwnd != trayListViewCtrl.Hwnd) {
        return
    }
    nmhdrSize := (A_PtrSize = 8) ? 24 : 12
    row := NumGet(lParam + nmhdrSize, 0, "Int") + 1
    if (row < 1) {
        row := lvCtrl.GetNext(0, "Focused")
    }
    if (row >= 1) {
        dragTraySourceRow := row
        isDraggingTrayRow := true
        DllCall("SetCapture", "Ptr", trayListViewCtrl.Hwnd)
        SetTrayDropHighlight(row)
    }
}

OnLeftButtonUp(wParam, lParam, msg, hwnd) {
    global isDraggingTrayRow, dragTraySourceRow, trayListViewCtrl, trayDraftRef, trayRefreshFn
    if !isDraggingTrayRow {
        return
    }
    isDraggingTrayRow := false    ; before ReleaseCapture, so OnTrayCaptureLost ignores our own release
    DllCall("ReleaseCapture")
    targetRow := HitTestTrayListViewRow()
    SetTrayDropHighlight(0)

    srcRow := dragTraySourceRow
    dragTraySourceRow := 0

    if !IsObject(trayListViewCtrl) || trayDraftRef.Length = 0 {
        return
    }
    if (srcRow >= 1 && srcRow <= trayDraftRef.Length && targetRow >= 1 && targetRow <= trayDraftRef.Length && srcRow != targetRow) {
        movedItem := trayDraftRef.RemoveAt(srcRow)
        trayDraftRef.InsertAt(targetRow, movedItem)
        if IsObject(trayRefreshFn) {
            trayRefreshFn.Call(targetRow)
        }
        MarkSettingsDirty()
    }
}

; Alt+Tab, a popup etc. can take the mouse capture mid-drag: drop the drag instead of leaving it stuck
OnTrayCaptureLost(wParam, lParam, msg, hwnd) {
    global isDraggingTrayRow, dragTraySourceRow
    if !isDraggingTrayRow
        return
    isDraggingTrayRow := false
    dragTraySourceRow := 0
    SetTrayDropHighlight(0)
}

GetTrayItemDisplayName(id) {
    global Active_HDR_Mode
    name := StrReplace(GetTrayItemMenuLabel(id), "&&", "&")
    ; the real tray menu shows the current HDR / SDR state after this item, so the table does too
    if (id = "hdr_toggle") {
        name .= "  -  " (Active_HDR_Mode ? "HDR on" : "SDR on")
    }
    ; one tray row per extra monitor, so the table names the whole range instead of "2+"
    if (id = "sec_dim") {
        extras := GetExtraMonitorIndices()
        if (extras.Length > 1) {
            name := "Dim / Blackout Monitors " extras[1] "-" extras[extras.Length]
        } else {
            name := "Dim / Blackout Monitor " (extras.Length ? extras[1] : 2)
        }
    }
    return name
}
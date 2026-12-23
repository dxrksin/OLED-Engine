; ==============================================================================
; GeneralTab.ahk - The General tab of the Settings window ("Icons, Menu & Games")
; ------------------------------------------------------------------------------
;   BuildGeneralTab   lays out the tab: Theme (dark mode, accent, backdrop, eyedropper), startup options,
;                     tray menu order list, At a Glance status, settings backup (the .exe lists are in Apps.ahk),
;                     export / import.
; What the rest of OpenSettingsGui needs from it is returned as an object (the Apply handler reads these controls):
;   chkDarkMode chkHideTray chkStartMin chkStartWin
; It also sets three shared globals the tray list code at the bottom of this file uses: trayListViewCtrl, trayDraftRef, trayRefreshFn
; (the globals themselves are created at the top of OLED_Engine.ahk).
; Logic behind it: AppLifecycle.ahk (start with Windows), SettingsStore.ahk (list parsing / tray defaults),
;   WindowContext.ahk + NeverDim.ahk (how the lists are used), SettingsPortability.ahk (export / import).
; Tray menu order list (drag to reorder), moved here from OLED_Engine.ahk unchanged: PopulateTrayListView, HitTestTrayListViewRow, SetTrayDropHighlight, OnLvBeginDrag, OnLeftButtonUp, GetTrayItemDisplayName.
; Included from OLED_Engine.ahk (after the other module includes).
; ==============================================================================

BuildGeneralTab(g, tabs, lay, iconsTabIdx) {
    global Dim_Sound_Enabled, Dim_Sound_Name, Wake_Sound_Enabled, Wake_Sound_Name, Sound_Volume_Step, UI_Dark_Mode, UI_Accent_Color, UI_Accent_Mode, UI_Custom_Color, ThemeBackdropActive, ThemeSurfaceRgb, Start_With_Windows, Start_Minimized, Hide_Tray_Icon, Run_As_Admin, Never_Dim_On_Share, Comp_Games_List, Excluded_Processes_List, TrayMenuItems, trayListViewCtrl, trayDraftRef, trayRefreshFn

    tabs.UseTab(iconsTabIdx)

            AddSectionBox(g, lay.bx, 148, lay.bw, 62, "Theme", UI_Dark_Mode)
    chkDarkMode := g.AddCheckbox("x42 y172 w110 Checked" UI_Dark_Mode, "Dark Mode")
    StyleControlTheme(chkDarkMode, UI_Dark_Mode)
    chkDarkMode.OnEvent("Click", (*) => ToggleDarkModeLive(chkDarkMode.Value))
    ddlW := 160
    ddX  := Max(478, lay.ir - ddlW)
    tbW  := Max(70, Min(110, (ddX - 8 - 156 - 2 * 6) // 3))    ; three equal buttons that fit between the toggle and the dropdown
    btnBgColor     := g.AddButton("x156 y169 w" tbW " h26", "Background")
    btnAccent      := g.AddButton("x" (156 + (tbW + 6)) " y169 w" tbW " h26", "Accent")
    btnResetColor  := g.AddButton("x" (156 + 2 * (tbW + 6)) " y169 w" tbW " h26", "Reset Colors")
    ddlBackdrop    := g.AddDropDownList("x" ddX " y170 w" ddlW " Choose" BackdropIndex(), ["Backdrop: None", "Backdrop: Mica", "Backdrop: Mica Alt", "Backdrop: Acrylic"])
    StyleControlTheme(ddlBackdrop, UI_Dark_Mode)
    if !BackdropSupported() {
        ddlBackdrop.Enabled := false
    }
    StyleControlTheme(btnBgColor, UI_Dark_Mode)
    StyleControlTheme(btnAccent, UI_Dark_Mode)
    StyleControlTheme(btnResetColor, UI_Dark_Mode)
    if ThemeBackdropActive {
        chkDarkMode.Enabled := false
        btnBgColor.Enabled  := false
    }
    ddlBackdrop.OnEvent("Change", (*) => OnBackdropDropdownChange(ddlBackdrop))
    btnBgColor.OnEvent("Click", (*) => ShowColorPopup("bg", btnBgColor))
    btnAccent.OnEvent("Click", (*) => ShowColorPopup("accent", btnAccent))
    btnResetColor.OnEvent("Click", (*) => ResetUiColors())
    RegisterTip(btnBgColor, "Pick the window background: ready-made colors, any color from your screen (eyedropper), or the full Windows color picker. Inputs, dropdowns and text adapt to stay readable. Not used while a backdrop is on.")
    RegisterTip(btnAccent, "Pick the accent color (switches, sliders, selected tab): ready-made colors, any color from your screen (eyedropper), the full Windows color picker, or follow Windows.")
    RegisterTip(btnResetColor, "Goes back to the plain Dark / Light background and the Windows accent color.")
                    RegisterTip(ddlBackdrop, BackdropSupported()
        ? "EXPERIMENTAL. Window material behind the menu / Settings UI. On some systems text may not display. If that happens, hold Shift while launching the app or use the tray item 'Reset Window Style'. While a backdrop is on, the window stays in Dark mode and the custom background color is off (the accent color still works)."
        : "Needs Windows 11 version 22H2 (build 22621) or newer.")

    AddSectionBox(g, lay.bx, 218, lay.bw, 56, "Startup", UI_Dark_Mode)
    stW1 := lay.iw // 4
    stW2 := stW1
    stW3 := stW1
    stW4 := lay.iw - 3 * stW1
    chkStartWin := g.AddCheckbox("x" lay.ix " y242 w" stW1 " Checked" (Start_With_Windows || IsStartupRegistryEnabled()), "Start with Windows")
    StyleControlTheme(chkStartWin, UI_Dark_Mode)
    RegisterTip(chkStartWin, "Automatically runs OLED Engine when you sign in to Windows.")
    chkStartWin.OnEvent("Click", MarkSettingsDirty)

    chkStartMin := g.AddCheckbox("x" (lay.ix + stW1) " y242 w" stW2 " Checked" Start_Minimized, "Start minimized")
    StyleControlTheme(chkStartMin, UI_Dark_Mode)
    RegisterTip(chkStartMin, "Starts silently in the system tray without opening the Settings window on launch.")
    chkStartMin.OnEvent("Click", MarkSettingsDirty)

    chkRunAdmin := g.AddCheckbox("x" (lay.ix + stW1 + stW2) " y242 w" stW3 " Checked" Run_As_Admin, "Run as administrator")
    StyleControlTheme(chkRunAdmin, UI_Dark_Mode)
    RegisterTip(chkRunAdmin, "Starts OLED Engine with administrator rights (Windows asks for permission at each start). Needed only if it must control windows of apps that run as administrator.")
    chkRunAdmin.OnEvent("Click", OnRunAdminToggle)

    chkHideTray := g.AddCheckbox("x" (lay.ix + stW1 + stW2 + stW3) " y242 w" stW4 " Checked" Hide_Tray_Icon, "Hide tray icon")
    StyleControlTheme(chkHideTray, UI_Dark_Mode)
    RegisterTip(chkHideTray, "Hides the OLED Engine tray icon. Open Settings with the Open Settings hotkey (Hotkeys tab, default Left Ctrl+Left Alt+S). The icon is only hidden while that hotkey is registered.")
    chkHideTray.OnEvent("Click", MarkSettingsDirty)

    ; Even spacing: every toggle gets the width of its own text, the leftover room is split into equal gaps, and the last one ends at the right edge.
    startChecks := [chkStartWin, chkStartMin, chkRunAdmin, chkHideTray]
    startWidths := [], startTotal := 0
    for c in startChecks {
        w := GeneralToggleWidth(c)
        startWidths.Push(w)
        startTotal += w
    }
    startGap := Max(0, (lay.iw - startTotal) // 3)
    startX := lay.ix
    for i, c in startChecks {
        c.Move(startX, , startWidths[i])
        startX += startWidths[i] + startGap
    }

    AddSectionBox(g, lay.bx, 282, lay.bw, 192, "Tray Menu Items", UI_Dark_Mode)
    lvColors := (UI_Dark_Mode ? "cFFFFFF" : "c000000") " Background" Format("{:06X}", ThemeSurfaceRgb)
    trayBtnX := lay.ix                            ; left column (labels / buttons), shared by every box from Tray Menu Items to Never Dim Apps
    listX := lay.ix + 110 + 10                    ; the wide column: tray list and every text box start here
    leftW := lay.ir - listX                       ; ...and share this width
    lvTray := g.AddListView("x" listX " y304 w" leftW " h160 -Multi -HScroll NoSortHdr Grid " lvColors, ["State", "Tray Item"])
    StyleControlTheme(lvTray, UI_Dark_Mode)

    btnTrayUp     := g.AddButton("x" trayBtnX " y304 w110 h25", "Move Up")
    btnTrayDown   := g.AddButton("x" trayBtnX " y332 w110 h25", "Move Down")
    btnTrayToggle := g.AddButton("x" trayBtnX " y360 w110 h25", "Keep / Hide")
    btnTrayReset  := g.AddButton("x" trayBtnX " y392 w110 h25", "Reset Order")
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

    trayHint := g.AddText("x" trayBtnX " y424 w110 h40", "")
    StyleControlTheme(trayHint, UI_Dark_Mode, true)

    ; hero: one large status line and three live stat tiles
    AddSectionBox(g, lay.bx, 44, lay.bw, 96, "Right Now", UI_Dark_Mode)
    head := g.AddText("x" (lay.ix + 18) " y66 w" (lay.iw - 18) " h22 +0x100", "")
    StyleControlTheme(head, UI_Dark_Mode)
    head.SetFont("s10.5 w600", "Segoe UI")
    glance := [head]
    tileW := (lay.iw - 18) // 3
    for i, caption in ["Monitors connected", "Since last pixel refresh", "Tray menu items shown"] {
        x := lay.ix + 18 + (i - 1) * tileW
        v := g.AddText("x" x " y90 w" (tileW - 8) " h24", "")
        StyleControlTheme(v, UI_Dark_Mode)
        v.SetFont("s12 w600", "Segoe UI")
        c := g.AddText("x" x " y114 w" (tileW - 8) " h19", caption)
        StyleControlTheme(c, UI_Dark_Mode, true)
        glance.Push(v)
    }
    glance.Push(trayHint)
    glance.Push(GeneralAddIndicator(g, lay.ix, 68, 4, 64))    ; status bar beside the hero

    AddSectionBox(g, lay.bx, 482, lay.bw, 88, "Backup && Restore", UI_Dark_Mode)
    bkNote := g.AddText("x" lay.ix " y540 w" lay.iw " h18", "A safety copy is made automatically before any restore or import.")
    StyleControlTheme(bkNote, UI_Dark_Mode, true)
    bkW := (lay.iw - 4 * 6) // 5      ; five equal buttons that fill the whole row
    btnOpenCfg    := g.AddButton("x" lay.ix " y506 w" bkW " h26", "Open Config Folder")
    btnBackupNow  := g.AddButton("x+6 yp w" bkW " h26", "Back Up Now")
    btnRestoreBak := g.AddButton("x+6 yp w" bkW " h26", "Restore Backup")
    btnExport     := g.AddButton("x+6 yp w" bkW " h26", "Export Settings")
    btnImport     := g.AddButton("x+6 yp w" bkW " h26", "Import Settings")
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

    AddSectionBox(g, lay.bx, 578, lay.bw, 104, "Sound Alerts", UI_Dark_Mode)
    dimRow  := AddSoundRow(g, 598, "Sound on Dim / Blackout", Dim_Sound_Enabled, Dim_Sound_Name)
    wakeRow := AddSoundRow(g, 627, "Sound on Wake", Wake_Sound_Enabled, Wake_Sound_Name)
    chkDimSound  := dimRow.chk
    ddlDimSound  := dimRow.ddl
    chkWakeSound := wakeRow.chk
    ddlWakeSound := wakeRow.ddl

    sndSldX := lay.ix + 202
    sndBtnX := lay.ir - 84
    tSoundVol  := g.AddText("x42 y659 w" (sndSldX - 42 - 4) " +0x100", "Notification Volume")
    sldSoundVol := g.AddSlider("x" sndSldX " y657 h22 w" (sndBtnX - 6 - sndSldX) " NoTicks +AltSubmit Range0-3 TickInterval1 Page1", Sound_Volume_Step)
    txtSoundVol := g.AddText("x" sndBtnX " y659 w84 +0x100", (Max(0, Min(3, Integer(Sound_Volume_Step))) + 1) " / 4")
    for c in [tSoundVol, sldSoundVol, txtSoundVol] {
        StyleControlTheme(c, UI_Dark_Mode)
    }
    RegisterTip(sldSoundVol, "4-click volume level (1 to 4) for popup, dim, and wake sounds.")
    sldSoundVol.OnEvent("Change", (*) => (
        txtSoundVol.Text := (Max(0, Min(3, Integer(sldSoundVol.Value))) + 1) " / 4",
        SliderRedrawNoErase(sldSoundVol),
        MarkSettingsDirty()
    ))

    ; live readouts under each app list and in "At a Glance"
    GeneralLiveStart(glance)
    return {chkDimSound: chkDimSound, chkWakeSound: chkWakeSound, ddlDimSound: ddlDimSound, ddlWakeSound: ddlWakeSound
        , sldSoundVol: sldSoundVol, txtSoundVol: txtSoundVol, chkDarkMode: chkDarkMode, chkHideTray: chkHideTray, chkStartMin: chkStartMin, chkStartWin: chkStartWin}
}

; Adds one .exe name to a comma-separated list box (skips names that are already in it) and marks the settings as changed.

; Width a toggle needs: switch + gap + its text, in GUI units (works for both +DPIScale and -DPIScale windows).
GeneralToggleWidth(chk) {
    chk.Move(, , 100)
    rc := Buffer(16, 0)
    DllCall("GetClientRect", "Ptr", chk.Hwnd, "Ptr", rc)
    scale := Max(0.1, NumGet(rc, 8, "Int") / 100)
    hdc := DllCall("GetDC", "Ptr", chk.Hwnd, "Ptr")
    hFont := SendMessage(0x31, 0, 0, chk)
    oldFont := hFont ? DllCall("SelectObject", "Ptr", hdc, "Ptr", hFont, "Ptr") : 0
    sz := Buffer(8, 0)
    DllCall("GetTextExtentPoint32W", "Ptr", hdc, "Str", chk.Text, "Int", StrLen(chk.Text), "Ptr", sz)
    if oldFont {
        DllCall("SelectObject", "Ptr", hdc, "Ptr", oldFont)
    }
    DllCall("ReleaseDC", "Ptr", chk.Hwnd, "Ptr", hdc)
    return Ceil(NumGet(sz, 0, "Int") / scale) + 46    ; ~40 for the switch and the gap to the text, +6 so nothing gets clipped
}

; ------------------------------------------------------------------------------
; Tray menu order list in the General tab: filling it and drag-to-reorder. Moved out of OLED_Engine.ahk unchanged.
; (OnLvBeginDrag is the list's drag-start notify; OnLeftButtonUp is registered with OnMessage in OLED_Engine.ahk.)
; ------------------------------------------------------------------------------
PopulateTrayListView(lv, items) {
    for item in items {
        lv.Add("", item.enabled ? "✓  Keep" : "✕  Hidden", GetTrayItemDisplayName(item.id))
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
            keys := ""
            for m in extras {
                hk := FormatHotkeyForDisplay(GetMonitorHotkeyVar(m))
                if (hk != "") {
                    keys .= (keys = "" ? "" : ", ") m ": " hk
                }
            }
            name := "Dim / Blackout Monitors " extras[1] "-" extras[extras.Length] (keys = "" ? "" : "  (" keys ")")
        } else {
            name := StrReplace(GetExtraMonTrayLabel(extras.Length ? extras[1] : 2), "&&", "&")
        }
    }
    return name
}

; Refreshes the live readouts every 2 s while the Settings window exists; stops by itself once it is closed
GeneralLiveStart(glance) {
    static timer := 0
    if timer {
        SetTimer(timer, 0)
    }
    timer := () => GeneralLiveTick(glance, timer)
    SetTimer(timer, 2000)
    GeneralLiveTick(glance, timer)
}

GeneralLiveTick(glance, timer) {
    global isAutomationPaused, oledActiveMsSinceRefresh, trayDraftRef
    try {
        if !DllCall("IsWindowVisible", "Ptr", DllCall("GetAncestor", "Ptr", glance[1].Hwnd, "UInt", 2, "Ptr")) {
            return
        }
        if isAutomationPaused {
            state := "Paused", tone := "warn"
        } else if IsExcludedProcessRunning() {
            state := "On hold while a Never Dim app is active", tone := "info"
        } else {
            state := "Protecting your screens", tone := "good"
        }
        GeneralSetText(glance[1], state)
        GeneralSetTone(glance[6], tone)
        shown := 0
        for item in trayDraftRef {
            shown += item.enabled ? 1 : 0
        }
        GeneralSetText(glance[2], String(MonitorGetCount()))
        GeneralSetText(glance[3], FormatDuration(oledActiveMsSinceRefresh, false))
        GeneralSetText(glance[4], shown " of " trayDraftRef.Length)
        GeneralSetText(glance[5], "Drag rows to reorder them.")
    } catch {
        SetTimer(timer, 0)    ; the window is gone
    }
}

; only writes when the text changed, so nothing flickers
GeneralSetText(ctrl, text) {
    if (ctrl.Text != text) {
        ctrl.Text := text
    }
}

; A rounded color mark (status bar or dot). A Progress control keeps its own color, which the themed text controls did not.
GeneralAddIndicator(g, x, y, w, h) {
    p := g.AddProgress("x" x " y" y " w" w " h" h " -Theme -E0x20000", 100)
    rc := Buffer(16, 0)
    DllCall("GetWindowRect", "Ptr", p.Hwnd, "Ptr", rc)
    pw := NumGet(rc, 8, "Int") - NumGet(rc, 0, "Int")
    ph := NumGet(rc, 12, "Int") - NumGet(rc, 4, "Int")
    d := Min(pw, ph)
    rgn := DllCall("CreateRoundRectRgn", "Int", 0, "Int", 0, "Int", pw + 1, "Int", ph + 1, "Int", d, "Int", d, "Ptr")
    DllCall("SetWindowRgn", "Ptr", p.Hwnd, "Ptr", rgn, "Int", true)    ; Windows owns the region from here
    return p
}

; repaints only on change
GeneralSetTone(mark, tone) {
    global ThemeAccentRgb, ThemeMutedRgb
    static last := Map()
    color := Format("{:06X}", (tone = "good" || tone = "info") ? ThemeAccentRgb : ThemeMutedRgb)    ; follows the theme
    if (last.Get(mark.Hwnd, "") != color) {
        mark.Opt("c" color " Background" color)
        last[mark.Hwnd] := color
    }
}

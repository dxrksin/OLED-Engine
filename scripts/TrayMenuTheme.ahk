; ==============================================================================
; TrayMenuTheme.ahk - Coloring the tray popup menu with the custom UI color
; ------------------------------------------------------------------------------
;   StartTrayMenuThemeHook / TrayMenuPopupStartProc   turn the visual theme off for the tray popup window so the gutter is colored too
;   ApplyTrayMenuOwnerDraw, TrayOdProcessMenu          mark menu rows owner-drawn (TrayOdTexts holds their text / icon / state)
;   TrayOdMeasure, TrayOdDraw, TrayOdDrawBitmap,       WM_MEASUREITEM / WM_DRAWITEM handlers and drawing helpers
;   TrayOdFont, TrayOdTextWidth, TrayOdActive
;   ApplyTrayMenuColor                                 paints the menu background brush
; The OnMessage(0x002C / 0x002B) registrations for TrayOdMeasure / TrayOdDraw stay in OLED_Engine.ahk.
; Uses the palette from Theme.ahk (ThemeBgRgb, ThemeTextRgb, ThemeDisabledRgb, RgbToBgr). The tray menu itself is built by SetupTrayMenu.
; ==============================================================================

; Windows paints the left "gutter" (tick / icon column) of themed popup menus itself and ignores the menu background colour.
; This turns the visual theme off for the tray popup window only, so the whole menu (gutter included) uses the custom colour.
StartTrayMenuThemeHook() {
    static hook := 0, cb := 0
    if hook {
        return
    }
    cb := CallbackCreate(TrayMenuPopupStartProc, , 7)
    ; EVENT_SYSTEM_MENUPOPUPSTART (0x6), out-of-context, this process only
    hook := DllCall("SetWinEventHook", "UInt", 0x6, "UInt", 0x6, "Ptr", 0, "Ptr", cb
        , "UInt", DllCall("GetCurrentProcessId"), "UInt", 0, "UInt", 0, "Ptr")
}

TrayMenuPopupStartProc(hHook, event, hwnd, idObject, idChild, idThread, eventTime) {
    global UI_Custom_Color
    if (UI_Custom_Color = "" || !hwnd) {
        return
    }
    buf := Buffer(64, 0)
    DllCall("GetClassNameW", "Ptr", hwnd, "Ptr", buf.Ptr, "Int", 32)
    if (StrGet(buf, "UTF-16") != "#32768") {
        return
    }
    DllCall("uxtheme\SetWindowTheme", "Ptr", hwnd, "Str", "", "Str", "")
    DllCall("RedrawWindow", "Ptr", hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x0185)
}

; ==============================================================================
; TRAY MENU: CUSTOM DRAWING  [tray-draw]
; ==============================================================================
; Windows paints the left "gutter" (tick / icon column) of its popup menus itself and ignores the menu colour there, so with a
; custom colour the gutter stayed grey. With a custom colour set, every row and divider of the tray menu and its submenus is
; drawn by the script instead (WM_MEASUREITEM / WM_DRAWITEM), so the colour covers the whole menu.
; Switch it off with Tray_Menu_Custom_Draw := false near the top. Not tested on a live Windows session when written.
TrayOdActive() {
    global Tray_Menu_Custom_Draw, UI_Custom_Color
    return (Tray_Menu_Custom_Draw && UI_Custom_Color != "")
}

; Marks every row of the tray menu (and its submenus) as script-drawn. Rows that are already marked are skipped, so it can run again.
ApplyTrayMenuOwnerDraw() {
    if !TrayOdActive() {
        return
    }
    try TrayOdProcessMenu(A_TrayMenu.Handle)
}

TrayOdProcessMenu(hMenu) {
    global TrayOdTexts
    local count := DllCall("GetMenuItemCount", "Ptr", hMenu, "Int")
    local pSub := (A_PtrSize = 8) ? 24 : 20
    local pData := (A_PtrSize = 8) ? 48 : 32
    local pBmp := (A_PtrSize = 8) ? 72 : 44
    local pos, mii, fType, hSub, isSep, txt, buf, hbm
    Loop Max(0, count) {
        pos := A_Index - 1
        mii := Buffer((A_PtrSize = 8) ? 80 : 48, 0)    ; MENUITEMINFOW
        NumPut("UInt", mii.Size, mii, 0)
        NumPut("UInt", 0x1A7, mii, 4)                   ; MIIM_STATE | MIIM_ID | MIIM_SUBMENU | MIIM_DATA | MIIM_BITMAP | MIIM_FTYPE
        if !DllCall("GetMenuItemInfoW", "Ptr", hMenu, "UInt", pos, "Int", 1, "Ptr", mii) {
            continue
        }
        fType := NumGet(mii, 8, "UInt")
        hSub := NumGet(mii, pSub, "Ptr")
        if (fType & 0x100) {                            ; MFT_OWNERDRAW: already ours
            if hSub {
                TrayOdProcessMenu(hSub)
            }
            continue
        }
        isSep := !!(fType & 0x800)                      ; MFT_SEPARATOR
        txt := ""
        if !isSep {
            buf := Buffer(512, 0)
            DllCall("GetMenuStringW", "Ptr", hMenu, "UInt", pos, "Ptr", buf, "Int", 255, "UInt", 0x400)    ; MF_BYPOSITION
            txt := StrGet(buf, "UTF-16")
        }
        hbm := NumGet(mii, pBmp, "Ptr")
        TrayOdTexts.Push({ text: txt, sep: isSep, sub: !!hSub, bmp: (hbm > 11) ? hbm : 0 })    ; 1-11 and -1 are special menu bitmap codes
        NumPut("UInt", 0x120, mii, 4)                   ; MIIM_FTYPE | MIIM_DATA
        NumPut("UInt", fType | 0x100, mii, 8)
        NumPut("Ptr", TrayOdTexts.Length, mii, pData)
        DllCall("SetMenuItemInfoW", "Ptr", hMenu, "UInt", pos, "Int", 1, "Ptr", mii)
        if hSub {
            TrayOdProcessMenu(hSub)
        }
    }
}

TrayOdFont(kind := 0) {    ; 0 = normal, 1 = bold (the default item), 2 = symbols (tick, arrow)
    static fonts := Map()
    if !fonts.Has(kind) {
        h := -Round((kind = 2 ? 13 : 12) * A_ScreenDPI / 96)
        fonts[kind] := DllCall("CreateFontW", "Int", h, "Int", 0, "Int", 0, "Int", 0, "Int", (kind = 1) ? 700 : 400
            , "UInt", 0, "UInt", 0, "UInt", 0, "UInt", 1, "UInt", 0, "UInt", 0, "UInt", 5, "UInt", 0
            , "Str", (kind = 2) ? "Segoe UI Symbol" : "Segoe UI", "Ptr")
    }
    return fonts[kind]
}

TrayOdTextWidth(text) {
    local hdc := DllCall("GetDC", "Ptr", 0, "Ptr")
    local old := DllCall("SelectObject", "Ptr", hdc, "Ptr", TrayOdFont(1), "Ptr")    ; bold = widest, so the default item never clips
    local sz := Buffer(8, 0)
    DllCall("GetTextExtentPoint32W", "Ptr", hdc, "Str", text, "Int", StrLen(text), "Ptr", sz)
    DllCall("SelectObject", "Ptr", hdc, "Ptr", old)
    DllCall("ReleaseDC", "Ptr", 0, "Ptr", hdc)
    return NumGet(sz, 0, "Int")
}

; WM_MEASUREITEM: how big a tray menu row is
TrayOdMeasure(wParam, lParam, msg, hwnd) {
    global TrayOdTexts
    if (NumGet(lParam, 0, "UInt") != 1) {                ; ODT_MENU only
        return
    }
    idx := NumGet(lParam, (A_PtrSize = 8) ? 24 : 20, "UPtr")
    if (idx < 1 || idx > TrayOdTexts.Length) {
        return
    }
    it := TrayOdTexts[idx]
    sc := A_ScreenDPI / 96
    if it.sep {
        w := 10
        h := Round(9 * sc)
    } else {
        w := Round(36 * sc) + TrayOdTextWidth(it.text) + Round(34 * sc)    ; left tick / icon column + text + room for the submenu arrow
        h := Round(22 * sc)
    }
    NumPut("UInt", w, lParam, 12)
    NumPut("UInt", h, lParam, 16)
    return true
}

; WM_DRAWITEM: draws one tray menu row (background over the whole row, gutter included), tick, icon, text, submenu arrow, divider
TrayOdDraw(wParam, lParam, msg, hwnd) {
    global TrayOdTexts, ThemeBgRgb, ThemeTextRgb, ThemeDisabledRgb
    if (NumGet(lParam, 0, "UInt") != 1) {                ; ODT_MENU only
        return
    }
    is64 := (A_PtrSize = 8)
    idx := NumGet(lParam, is64 ? 56 : 44, "UPtr")
    if (idx < 1 || idx > TrayOdTexts.Length) {
        return
    }
    it := TrayOdTexts[idx]
    state := NumGet(lParam, 16, "UInt")
    hdc := NumGet(lParam, is64 ? 32 : 24, "Ptr")
    rc := lParam + (is64 ? 40 : 28)
    L := NumGet(rc, 0, "Int"), T := NumGet(rc, 4, "Int"), R := NumGet(rc, 8, "Int"), B := NumGet(rc, 12, "Int")
    sc := A_ScreenDPI / 96
    gutter := Round(36 * sc)
    disabled := !!(state & 0x6)                          ; ODS_GRAYED | ODS_DISABLED
    hot := (state & 0x1) && !disabled                    ; ODS_SELECTED
    dcBrush := DllCall("GetStockObject", "Int", 18, "Ptr")    ; DC_BRUSH

    ; whole row in the menu colour (this is what covers the left gutter)
    DllCall("SetDCBrushColor", "Ptr", hdc, "UInt", RgbToBgr(ThemeBgRgb))
    DllCall("FillRect", "Ptr", hdc, "Ptr", rc, "Ptr", dcBrush)

    if it.sep {
        r2 := Buffer(16, 0)
        y := T + (B - T) // 2
        NumPut("Int", L + Round(6 * sc), "Int", y, "Int", R - Round(6 * sc), "Int", y + 1, r2)
        DllCall("SetDCBrushColor", "Ptr", hdc, "UInt", RgbToBgr(BoxColor(0.2)))
        DllCall("FillRect", "Ptr", hdc, "Ptr", r2, "Ptr", dcBrush)
        return true
    }

    if hot {
        r2 := Buffer(16, 0)
        NumPut("Int", L + Round(4 * sc), "Int", T, "Int", R - Round(4 * sc), "Int", B, r2)
        DllCall("SetDCBrushColor", "Ptr", hdc, "UInt", RgbToBgr(BoxColor(0.16)))
        DllCall("FillRect", "Ptr", hdc, "Ptr", r2, "Ptr", dcBrush)
    }

    DllCall("SetBkMode", "Ptr", hdc, "Int", 1)
    DllCall("SetTextColor", "Ptr", hdc, "UInt", RgbToBgr(disabled ? ThemeDisabledRgb : ThemeTextRgb))

    ; icon (the pixel-refresh status circle) or tick, in the left column
    if it.bmp {
        try TrayOdDrawBitmap(hdc, it.bmp, L, T, gutter, B - T)
    } else if (state & 0x8) {                            ; ODS_CHECKED
        oldF := DllCall("SelectObject", "Ptr", hdc, "Ptr", TrayOdFont(2), "Ptr")
        r2 := Buffer(16, 0)
        NumPut("Int", L, "Int", T, "Int", L + gutter, "Int", B, r2)
        DllCall("DrawTextW", "Ptr", hdc, "Str", Chr(0x2713), "Int", -1, "Ptr", r2, "UInt", 0x825)    ; centred, single line, no prefix
        DllCall("SelectObject", "Ptr", hdc, "Ptr", oldF)
    }

    ; text (bold for the default item, which is "Settings")
    oldF := DllCall("SelectObject", "Ptr", hdc, "Ptr", TrayOdFont((state & 0x20) ? 1 : 0), "Ptr")    ; ODS_DEFAULT
    r2 := Buffer(16, 0)
    NumPut("Int", L + gutter, "Int", T, "Int", R - Round(26 * sc), "Int", B, r2)
    DllCall("DrawTextW", "Ptr", hdc, "Str", it.text, "Int", -1, "Ptr", r2, "UInt", 0x100024)    ; single line, v-centred, no underlined accelerators
    DllCall("SelectObject", "Ptr", hdc, "Ptr", oldF)

    ; submenu arrow on the right
    if it.sub {
        oldF := DllCall("SelectObject", "Ptr", hdc, "Ptr", TrayOdFont(2), "Ptr")
        r2 := Buffer(16, 0)
        NumPut("Int", R - Round(30 * sc), "Int", T, "Int", R - Round(10 * sc), "Int", B, r2)
        DllCall("DrawTextW", "Ptr", hdc, "Str", Chr(0x25B8), "Int", -1, "Ptr", r2, "UInt", 0x826)    ; right-aligned, v-centred, single line, no prefix
        DllCall("SelectObject", "Ptr", hdc, "Ptr", oldF)
    }
    return true
}

TrayOdDrawBitmap(hdc, hbm, x, y, w, h) {
    bm := Buffer((A_PtrSize = 8) ? 32 : 24, 0)
    if !DllCall("GetObjectW", "Ptr", hbm, "Int", bm.Size, "Ptr", bm) {
        return
    }
    bw := NumGet(bm, 4, "Int"), bh := NumGet(bm, 8, "Int"), bpp := NumGet(bm, 18, "UShort")
    mdc := DllCall("CreateCompatibleDC", "Ptr", hdc, "Ptr")
    old := DllCall("SelectObject", "Ptr", mdc, "Ptr", hbm, "Ptr")
    dx := x + (w - bw) // 2
    dy := y + (h - bh) // 2
    if (bpp = 32) {
        DllCall("msimg32\AlphaBlend", "Ptr", hdc, "Int", dx, "Int", dy, "Int", bw, "Int", bh, "Ptr", mdc, "Int", 0, "Int", 0, "Int", bw, "Int", bh, "UInt", 0x01FF0000)
    } else {
        DllCall("BitBlt", "Ptr", hdc, "Int", dx, "Int", dy, "Int", bw, "Int", bh, "Ptr", mdc, "Int", 0, "Int", 0, "UInt", 0x00CC0020)
    }
    DllCall("SelectObject", "Ptr", mdc, "Ptr", old)
    DllCall("DeleteDC", "Ptr", mdc)
}

; Best effort: paints the tray menu background with the custom color
ApplyTrayMenuColor() {
    global UI_Custom_Color, ThemeBgRgb
    static trayBrush := 0
    try {
        newBrush := (UI_Custom_Color != "") ? DllCall("CreateSolidBrush", "UInt", RgbToBgr(ThemeBgRgb), "Ptr") : 0
        mi := Buffer(A_PtrSize = 8 ? 40 : 28, 0)
        NumPut("UInt", mi.Size, mi, 0)
        NumPut("UInt", 0x80000002, mi, 4)                    ; MIM_BACKGROUND | MIM_APPLYTOSUBMENUS
        NumPut("Ptr", newBrush, mi, 16)
        DllCall("SetMenuInfo", "Ptr", A_TrayMenu.Handle, "Ptr", mi)
        if trayBrush {
            DllCall("DeleteObject", "Ptr", trayBrush)
        }
        trayBrush := newBrush
        StartTrayMenuThemeHook()
    }
}

; ---- moved here from OLED_Engine.ahk (tray UI) ----
GetTrayItemMenuLabel(id) {
    global OLED_HDR_SDR_Mode_Enabled, Active_HDR_Mode, Mon1_Hotkey, Mon2_Hotkey
    switch id {
        case "hdr_toggle":
            return Active_HDR_Mode ? "Switch to SDR Mode" : "Switch to HDR Mode"
        case "hdr_sdr":
            return OLED_HDR_SDR_Mode_Enabled ? "Use Unified Profile" : "Use Separate HDR / SDR Profiles"
        case "refresh":
            return "Mark Pixel Refreshed"
        case "pause":
            return "Pause Dimming"
        case "auto_dim":
            return "Auto Dim (manual dim only when off)"
        case "blackout":
            priIdx := MonitorGetPrimary()
            hkDisp := FormatHotkeyForDisplay(GetMonitorHotkeyVar(priIdx))
            priLbl := "Dim / Blackout Monitor " priIdx
            return (hkDisp != "") ? (priLbl " (" hkDisp ")") : priLbl
        case "sec_dim":
            extras := GetExtraMonitorIndices()
            return GetExtraMonTrayLabel(extras.Length ? extras[1] : 2)
        case "desk_hide":
            return "Hide Cursor && Desktop Icons"
        case "presets":
            return "Presets"
        case "edit":
            return "Edit Script"
        case "reload":
            return "Reload Script"
        default:
            return id
    }
}

SetupTrayMenu() {
    global TrayMenuItems, isAutomationPaused, isManualBlackoutOn, isManualPrimaryDimOn, isAutoPrimaryDimmed
    global isManualExtraDimOn, isAutoExtraDimmed, manualExtraMonSet, Desktop_Hide_Enabled, isCursorIdleHidden, areDesktopIconsHidden
    global hMenuAlertIcon, Primary_Auto_Enabled, Extra_Auto_Enabled, TrayOdTexts

    TrayOdTexts := []
    tray := A_TrayMenu
    tray.Delete()

    refreshSt := GetOledRefreshStatus()
    hasRefreshItem := false

    tray.Add("Settings", (*) => OpenSettingsGui())
    tray.Add("Stats", (*) => ShowOledCareStatus())
    tray.Add("Check for Updates", (*) => CheckForUpdates(false))
    if (UI_Backdrop != "none") {
               tray.Add("Reset Window Style (Backdrop Off)", (*) => ResetWindowStyleFromTray())
    }
    tray.Add()

    lastGrp := 0
    for item in TrayMenuItems {
        if (!item.enabled && !(item.id = "refresh" && refreshSt.state >= 1)) {
            continue
        }
        ; a divider between groups of items (switches / actions / pixel refresh / script tools), following the order set in Settings
        grp := TrayItemGroup(item.id)
        if (lastGrp != 0 && grp != lastGrp) {
            tray.Add()
        }
        lastGrp := grp
        label := GetTrayItemMenuLabel(item.id)
        switch item.id {
            case "hdr_toggle":
                tray.Add(label "  -  " (Active_HDR_Mode ? "HDR on" : "SDR on"), ToggleActiveHdrSdrSwitch)
            case "hdr_sdr":
                tray.Add(label, ToggleHdrSdrMode)
            case "refresh":
                hasRefreshItem := true
                if (refreshSt.state >= 1) {
                    tagText := (refreshSt.state = 2) ? ("OVERDUE by " FormatDuration(refreshSt.overdueMs, false)) : ("DUE in " FormatDuration(refreshSt.remainingMs, false))
                    label := "[!] Mark Pixel Refreshed (" tagText ")"
                }
                tray.Add(label, MarkPixelRefreshed)
                if (refreshSt.state >= 1) {
                    try {
                        if hMenuAlertIcon {
                            try DllCall("DestroyIcon", "Ptr", hMenuAlertIcon)
                        }
                        hMenuAlertIcon := CreateStatusCircleIcon(refreshSt.state)
                        if hMenuAlertIcon {
                            tray.SetIcon(label, "HICON:*" hMenuAlertIcon)
                        }
                    }
                }
            case "pause":
                RefreshTrayPauseMenu()
                tray.Add(label, TrayPauseMenu)
                if isAutomationPaused {
                    tray.Check(label)
                }
            case "auto_dim":
                tray.Add(label, ToggleAutoDimMaster)
                if (Primary_Auto_Enabled || IsAnyExtraMonAutoEnabled()) {
                    tray.Check(label)
                }
            case "blackout":
                tray.Add(label, TogglePrimaryDimOrBlackout)
                if (isManualBlackoutOn || isManualPrimaryDimOn || isAutoPrimaryDimmed) {
                    tray.Check(label)
                }
            case "sec_dim":
                ; one row per extra monitor (Monitor 2, 3, 4...), each with its own hotkey
                extraMons := GetExtraMonitorIndices()
                if (extraMons.Length = 0) {
                    noMonLbl := GetExtraMonTrayLabel(2)
                    tray.Add(noMonLbl, (*) => 0)
                    tray.Disable(noMonLbl)
                } else {
                    for extraM in extraMons {
                        mLbl := GetExtraMonTrayLabel(extraM)
                        tray.Add(mLbl, TrayToggleExtraMonitor.Bind(extraM))
                        if (GetEffectiveExtraMonAlpha(extraM) <= 0) {
                            tray.Disable(mLbl)
                        } else if (isManualExtraDimOn || manualExtraMonSet.Has(extraM) || (isAutoExtraDimmed && extraMonDimmedSet.Has(extraM))) {
                            tray.Check(mLbl)
                        }
                    }
                }
                        case "desk_hide":
                RefreshTrayHideMenu()
                tray.Add(label, TrayHideMenu)
                if (Desktop_Hide_Enabled || Cursor_Hide_Enabled) {
                    tray.Check(label)
                } else {
                    tray.Uncheck(label)
                }
            case "presets":
                RefreshTrayPresetsMenu()
                tray.Add(label, TrayPresetsMenu)
            case "edit":
                tray.Add(label, (*) => EditScript())
            case "reload":
                tray.Add(label, (*) => SafeReload())
        }
    }

    if (!hasRefreshItem && refreshSt.state >= 1) {
        tagText := (refreshSt.state = 2) ? ("OVERDUE by " FormatDuration(refreshSt.overdueMs, false)) : ("DUE in " FormatDuration(refreshSt.remainingMs, false))
        alertLbl := "[!] Mark Pixel Refreshed (" tagText ")"
        tray.Add()
        tray.Add(alertLbl, MarkPixelRefreshed)
        try {
            if hMenuAlertIcon {
                try DllCall("DestroyIcon", "Ptr", hMenuAlertIcon)
            }
            hMenuAlertIcon := CreateStatusCircleIcon(refreshSt.state)
            if hMenuAlertIcon {
                tray.SetIcon(alertLbl, "HICON:*" hMenuAlertIcon)
            }
        }
    }

   tray.Add()
    tray.Add("Exit", (*) => ExitApp())
    tray.Default := "Settings"
    ApplyTrayMenuOwnerDraw()
}

; Menu callbacks get (ItemName, ItemPos, Menu) appended, so this wrapper swallows them
TrayToggleExtraMonitor(monIdx, *) {
    ToggleSpecificExtraMonitor(monIdx)
}

; Which divider group a tray item belongs to: 1 = presets / pause / auto dim, 2 = do-it-now actions, 3 = pixel refresh, 4 = script tools
TrayItemGroup(id) {
    switch id {
        case "presets", "pause", "auto_dim":
            return 1
        case "refresh":
            return 3
        case "edit", "reload":
            return 4
        default:
            return 2
    }
}

OnTrayIconMsg(wParam, lParam, msg, hwnd) {
    if (lParam = 0x200) {    ; [tray-state] pointer over the icon: tooltip with the live countdown
        TrayHoverTip()
        return
    }
    ; Right click (0x205) / context menu (0x7B): refresh the ticks and names just before the menu opens. Return nothing so the normal menu still shows.
    if (lParam = 0x205 || lParam = 0x7B) {
        try RefreshTrayPresetsMenu()
        try RefreshTrayHideMenu()
        try RefreshTrayPauseMenu()
        try ApplyTrayMenuOwnerDraw()    ; the submenus above were rebuilt, so their rows need drawing again
    }
}

EditScript(*) {
    try {
        RunAsDesktopUser(A_WinDir "\System32\notepad.exe", '"' A_ScriptFullPath '"')
    } catch {
        Edit()
    }
}
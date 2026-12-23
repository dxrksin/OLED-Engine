; ==============================================================================
; Theme.ahk - Colors and look of the Settings window and the other OLED Engine windows
; ------------------------------------------------------------------------------
; Three parts, in this order:
;   1. UI COLORS   Dark / Light + custom color (ToggleDarkModeLive, ApplyCustomUiColor), rebuilding the open windows
;                  (ReapplyUiTheme -> DoReapplyUiTheme, RepaintThemedWindows), the eyedropper and color dialog, accent color,
;                  color maths (RgbToBgr, MixRgb, EnsureContrast ...) and the palette (RefreshThemeColors).
;   2. BACKDROP    Mica / Mica Alt / Acrylic window backdrops: choice, per-monitor re-apply while dragging, cover + fade.
;   3. SKINNING    how the Settings window controls are drawn and themed: GDI+ / buffered-paint helpers, animated toggles, custom-drawn
;                  checkboxes / SDR-HDR switch / sliders / pill tabs / list headers / buttons / edit borders (OnCheckboxCustomDraw,
;                  OnSliderCustomDraw, OnTabDrawItem, OnCtlColor, SkinWindow, SkinControl, PaintBox ...), window helpers (ShowWithFade,
;                  ForceFullRepaint, ApplyGuiTheme), StyleControlTheme and the AddSectionBox / SectionBox group container.
; The tray popup menu's own color / owner-draw code is in TrayMenuTheme.ahk.
; Settings behind it (UI_Dark_Mode, UI_Custom_Color, UI_Accent_*, UI_Backdrop, ...) are loaded / saved by SettingsStore.ahk.
; The OnMessage(...) registrations for the OnSettings* backdrop handlers, OnCtlColor and OnTabDrawItem stay in OLED_Engine.ahk (looked up by name).
; Every function declares the globals it uses and keeps its own static state, so nothing depends on where this file is included.
; ==============================================================================

; Dark / Light checkbox: goes back to the plain preset colors
ToggleDarkModeLive(newDarkState) {
    global UI_Dark_Mode, ThemeTextRgb, ThemeDisabledRgb, UI_Custom_Color
    UI_Custom_Color := ""
    UI_Dark_Mode := !!newDarkState
    ReapplyUiTheme()
}

; Applies (or clears, with "") a custom RRGGBB background color for the menu / Settings UI
ApplyCustomUiColor(hex) {
    global UI_Custom_Color
    UI_Custom_Color := hex
    ReapplyUiTheme()
    DebugLogEvent(hex = "" ? "Menu / Settings color reset to the plain Dark / Light theme" : ("Menu / Settings color set to #" hex))
}

; Rebuilds the palette and refreshes every open window, the tray menu and the saved settings
; Deferred so it never runs inside the eyedropper timer / color menu callback
ReapplyUiTheme() {
    global ThemeReapplyPending
    if ThemeReapplyPending {
        return
    }
    ThemeReapplyPending := true
    SetTimer(DoReapplyUiTheme, -120)
}

DoReapplyUiTheme() {
    global UI_Dark_Mode, ThemeTextRgb, ThemeDisabledRgb, SettingsGui, SettingsTabsCtrl, StatsPromptGui, RefreshPromptGui
    global ThemeRebuilding, ThemeReapplyPending, SectionBoxTitles, ColorDialogOpen
    if (ThemeRebuilding || ColorDialogOpen || IsWindowDragActive()) {    ; never tear the window down while it is being dragged or is already rebuilding
        SetTimer(DoReapplyUiTheme, -150)
        return
    }
    ThemeReapplyPending := false
    ThemeRebuilding := true
    ; [freeze-fix] Show / repaint calls pump messages, which lets OTHER timers (cursor hide, idle checks, wake polls...) start in the
    ; middle of a half-built window and get stuck there. No timer may interrupt the rebuild; they simply run right after it.
    try Thread("NoTimers")
    try {
        savedTab := 1
        if IsObject(SettingsTabsCtrl) {
            try savedTab := SettingsTabsCtrl.Value
        }
        DebugLogEvent("Theme rebuild 1/5: palette", "DEBUG")
        RefreshThemeColors()
        DebugLogEvent("Theme rebuild 2/5: menus", "DEBUG")
        ApplyMenuTheme(UI_Dark_Mode)
        ApplyTrayMenuColor()
        SetupTrayMenu()
        QueueSettingsSave()    ; the script file is rewritten shortly after, not inside the rebuild

        ; drop section-box entries whose windows no longer exist
        dead := []
        for h, _ in SectionBoxTitles {
            if !DllCall("IsWindow", "Ptr", h) {
                dead.Push(h)
            }
        }
        for h in dead {
            SectionBoxTitles.Delete(h)
        }

        if IsObject(SettingsGui) {
            DebugLogEvent("Theme rebuild 3/5: closing Settings", "DEBUG")
            CloseSettingsGui()
            DebugLogEvent("Theme rebuild 4/5: opening Settings", "DEBUG")
            OpenSettingsGui(savedTab)
            DebugLogEvent("Theme rebuild 5/5: done", "DEBUG")
        }
        if IsObject(StatsPromptGui) {
            CloseStatsPromptGui()
            ShowOledCareStatus()
        }
        if IsObject(RefreshPromptGui) {
            CloseRefreshPromptGui()
            ShowRefreshReminderPopup()
        }
    } catch as e {
        try DebugLogEvent("Theme rebuild failed: " e.Message " (line " e.Line ")", "ERROR")
    } finally {
        ThemeRebuilding := false
    }
    SetTimer(RepaintThemedWindows, -80)
    SetTimer(() => RepaintThemedWindows(), -350)
}

RepaintThemedWindows() {
    global SettingsGui
    static repainting := false
    if repainting {
        return
    }
    repainting := true
    try {
        try Thread("NoTimers")    ; [freeze-fix] same reason as in DoReapplyUiTheme
        if IsObject(SettingsGui) {
            DebugLogEvent("Theme repaint: start", "DEBUG")
            try ForceFullRepaint(SettingsGui.Hwnd, false)
            DebugLogEvent("Theme repaint: done", "DEBUG")
        }
    } finally {
        repainting := false
    }
}
CreateEyedropperCursor() {
    w := 32, h := 32
    andMask := Buffer(128, 0xFF)
    xorMask := Buffer(128, 0x00)
    setPx := (x, y, isWhite) => (
        (x >= 0 && x < 32 && y >= 0 && y < 32) ? (
            byteIdx := (y * 4) + (x // 8),
            bitMask := 1 << (7 - Mod(x, 8)),
            NumPut("UChar", NumGet(andMask, byteIdx, "UChar") & ~bitMask, andMask, byteIdx),
            isWhite ? NumPut("UChar", NumGet(xorMask, byteIdx, "UChar") | bitMask, xorMask, byteIdx) : 0
        ) : 0
    )
    ; Diagonal eyedropper: tip at (1, 30), barrel up-right, bulb at top-right
    Loop 14 {
        i := A_Index - 1
        x := 2 + i
        y := 29 - i
        setPx(x, y, true)
        setPx(x + 1, y, false)
        setPx(x, y - 1, false)
        setPx(x + 1, y - 1, true)
    }
    ; Collar
    for pt in [[15,14],[16,13],[17,12],[18,15],[19,14],[20,13]] {
        setPx(pt[1], pt[2], false)
    }
    ; Bulb
    Loop 6 {
        dy := A_Index - 1
        Loop 6 {
            dx := A_Index - 1
            if (dx + dy >= 2 && dx + dy <= 8) {
                isEdge := (dx = 0 || dy = 0 || dx = 5 || dy = 5)
                setPx(18 + dx, 6 + dy, !isEdge)
            }
        }
    }
    ; Precision tip hotspot at (1, 30)
    setPx(1, 30, false)
    return DllCall("CreateCursor", "Ptr", 0, "Int", 1, "Int", 30, "Int", w, "Int", h, "Ptr", andMask.Ptr, "Ptr", xorMask.Ptr, "Ptr")
}

SetEyedropperSystemCursor(enable) {
    global eyedropperCursorActive, areCursorsHidden
    static active := false
    if (enable = active) {
        return
    }
    active := enable
    eyedropperCursorActive := enable    ; [hide-fix-4] lets CursorHideGuard stand down while the eyedropper cursors are on screen
    if enable {
        cursorIds := [32512, 32513, 32514, 32515, 32516, 32642, 32643, 32644, 32645, 32646, 32648, 32649, 32650]
        for id in cursorIds {
            hCur := CreateEyedropperCursor()
            if hCur {
                DllCall("SetSystemCursor", "Ptr", hCur, "UInt", id)
            }
        }
    } else {
        DllCall("SystemParametersInfo", "UInt", 0x0057, "UInt", 0, "Ptr", 0, "UInt", 0)
        ; [hide-fix-4] SPI_SETCURSORS put the REAL cursors back. If they are supposed to be hidden (blackout / idle hide), blank them again now
        if areCursorsHidden {
            HideSystemCursors(true)
        }
    }
}

; Screen Eyedropper: sample any pixel anywhere on screen (left-click to pick, right-click or Esc to cancel)
StartColorEyedropper(onPickedCallback := "") {
    static active := false, waitRelease := true, lastHex := "", pickedCb := ""
    if active {
        return
    }
    active := true
    waitRelease := GetKeyState("LButton", "P")
    lastHex := ""
    pickedCb := onPickedCallback
    SetEyedropperSystemCursor(true)

    tick(*) {
        if !active {
            return
        }
        try {
            EyedropperStep(&active, &waitRelease, &lastHex, &pickedCb, tick)
        } catch as e {
            ; any error cancels the eyedropper instead of firing every 16 ms forever
            active := false
            SetTimer(tick, 0)
            try SetEyedropperSystemCursor(false)
            ToolTip()
            try DebugLogEvent("Eyedropper error: " e.Message " (line " e.Line ")", "ERROR")
        }
    }
    SetTimer(tick, 16)
}

EyedropperStep(&active, &waitRelease, &lastHex, &pickedCb, tickFn) {
    lDown := GetKeyState("LButton", "P")
    rDown := GetKeyState("RButton", "P")
    escDown := GetKeyState("Escape", "P")

    if (rDown || escDown) {
        active := false
        SetTimer(tickFn, 0)
        SetEyedropperSystemCursor(false)
        ToolTip()
        return
    }

    pt := Buffer(8, 0)
    if !DllCall("GetCursorPos", "Ptr", pt.Ptr) {
        return
    }
    cx := NumGet(pt, 0, "Int")
    cy := NumGet(pt, 4, "Int")

    hdc := DllCall("GetDC", "Ptr", 0, "Ptr")
    bgr := DllCall("GetPixel", "Ptr", hdc, "Int", cx, "Int", cy, "UInt")
    DllCall("ReleaseDC", "Ptr", 0, "Ptr", hdc)

    if (bgr != 0xFFFFFFFF) {
        lastHex := Format("{:06X}", RgbToBgr(bgr & 0x00FFFFFF))
    }

    ; Keep tooltip pinned directly beside the cursor (GetCursorPos returns screen coordinates)
    CoordMode("ToolTip", "Screen")
    ToolTip("Eyedropper: #" (lastHex != "" ? lastHex : "------") "`nLeft-click to pick  •  Right-click / Esc to cancel", cx + 18, cy + 16)

    if waitRelease {
        if !lDown {
            waitRelease := false
        }
        return
    }

    if lDown {
        active := false
        SetTimer(tickFn, 0)
        SetEyedropperSystemCursor(false)
        ToolTip()
        KeyWait("LButton", "T1")
                if (lastHex != "") {
            cb := IsObject(pickedCb) ? pickedCb : ApplyCustomUiColor
            pickedHex := lastHex
            SetTimer(() => cb(pickedHex), -1)    ; apply after the timer thread has finished
        }
    }
}

; Windows color picker (ChooseColor)
; Windows color picker (ChooseColor). Returns "RRGGBB" or "" if cancelled.
PickColorDialog(startRgb) {
    global SettingsGui, ColorDialogOpen
    static custColors := Buffer(64, 0)
    cc := Buffer(A_PtrSize = 8 ? 72 : 36, 0)
    rgbOff := A_PtrSize * 3
    NumPut("UInt", cc.Size, cc, 0)
    NumPut("Ptr", IsObject(SettingsGui) ? SettingsGui.Hwnd : 0, cc, A_PtrSize)
    NumPut("UInt", RgbToBgr(startRgb), cc, rgbOff)
    NumPut("Ptr", custColors.Ptr, cc, rgbOff + A_PtrSize)
    NumPut("UInt", 0x3, cc, rgbOff + A_PtrSize * 2)          ; CC_RGBINIT | CC_FULLOPEN
    try ToolTip()
    ColorDialogOpen := true
    try {
        ok := DllCall("comdlg32\ChooseColorW", "Ptr", cc, "Int")
    } finally {
        ColorDialogOpen := false
    }
    if !ok {
        return ""
    }
    return Format("{:06X}", RgbToBgr(NumGet(cc, rgbOff, "UInt")))
}

PickCustomUiColor() {
    global UI_Custom_Color, ThemeBgRgb
    hex := PickColorDialog(RegExMatch(UI_Custom_Color, "i)^[0-9a-f]{6}$") ? Integer("0x" UI_Custom_Color) : ThemeBgRgb)
    if (hex != "") {
        ApplyCustomUiColor(hex)
    }
}

PickCustomAccentColor() {
    global UI_Accent_Color, ThemeAccentRgb
    start := RegExMatch(UI_Accent_Color, "i)^[0-9a-f]{6}$") ? Integer("0x" UI_Accent_Color) : (IsInteger(ThemeAccentRgb) ? ThemeAccentRgb : 0x0078D4)
    hex := PickColorDialog(start)
    if (hex != "") {
        ApplyAccentChoice("custom", hex)
    }
}

ApplyAccentChoice(mode, hex := "") {
    global UI_Accent_Mode, UI_Accent_Color
    UI_Accent_Mode := (mode = "custom" && RegExMatch(hex, "i)^[0-9a-f]{6}$")) ? "custom" : "windows"
    if (UI_Accent_Mode = "custom") {
        UI_Accent_Color := hex
    }
    ReapplyUiTheme()
    DebugLogEvent(UI_Accent_Mode = "custom" ? ("Accent color set to #" UI_Accent_Color) : "Accent color follows Windows")
}

; ------------------------------------------------------------------------------
; One small color popup for both the window background and the accent color (opened from the Background / Accent buttons on the
; General tab): ready-made swatches, "Pick from screen" (the eyedropper) and "More colors" (the Windows color dialog) in one place.
; kind = "bg" (window background) or "accent".
; ------------------------------------------------------------------------------
ColorPopupState() {
    static st := {gui: 0, kind: "", swatches: Map()}
    return st
}

ColorPopupClose() {
    st := ColorPopupState()
    try OnMessage(0x0201, ColorPopupClick, 0)
    g := st.gui
    st.gui := 0
    st.kind := ""
    st.swatches := Map()
    if IsObject(g) {
        try g.Destroy()
    }
}

ShowColorPopup(kind, anchorCtrl) {
    global UI_Dark_Mode, UI_Custom_Color, UI_Accent_Mode, UI_Accent_Color, SettingsGui, ThemeBgRgb, ThemeTextRgb, ThemeAccentRgb
    st := ColorPopupState()
    if (IsObject(st.gui) && st.kind = kind) {    ; clicking the same button again closes it
        ColorPopupClose()
        return
    }
    ColorPopupClose()
    dark := UI_Dark_Mode
    isBg := (kind = "bg")
    presets := isBg
        ? ["0A0A0A", "1A1A1F", "0D1B2A", "10261C", "24132B", "2B1618", "2A2418", "ECEFF4"]
        : ["0078D4", "E5484D", "F76B15", "F5C400", "30A46C", "12A594", "8E4EC6", "E93D82"]
    curHex := isBg ? (RegExMatch(UI_Custom_Color, "i)^[0-9a-f]{6}$") ? UI_Custom_Color : "")
        : ((UI_Accent_Mode = "custom" && RegExMatch(UI_Accent_Color, "i)^[0-9a-f]{6}$")) ? UI_Accent_Color : "")
    shownRgb := (curHex != "") ? Integer("0x" curHex) : (isBg ? ThemeBgRgb : (IsInteger(ThemeAccentRgb) ? ThemeAccentRgb : 0x0078D4))
    curLabel := (curHex != "") ? ("#" StrUpper(curHex)) : (isBg ? (dark ? "Default (Dark)" : "Default (Light)") : "Windows accent")

    owner := IsObject(SettingsGui) ? (" +Owner" SettingsGui.Hwnd) : ""
    pg := Gui("+DPIScale -MaximizeBox -MinimizeBox +AlwaysOnTop" owner, isBg ? "Background color" : "Accent color")
    ApplyGuiTheme(pg, dark)
    pg.MarginX := 16
    pg.MarginY := 14

    t0 := pg.AddText("x16 y14 w251 +0x100", isBg ? "Choose the window background" : "Choose the accent color")
    StyleControlTheme(t0, dark)
    curSw := pg.AddProgress("x16 y40 w14 h14 -E0x20000 Background" Format("{:06X}", shownRgb))
    t1 := pg.AddText("x38 y38 w229 h18 +0x200", "Current:  " curLabel)
    StyleControlTheme(t1, dark, true)

    st.swatches := Map()
    for i, hex in presets {
        col := Mod(i - 1, 4)
        row := (i - 1) // 4
        x := 16 + col * 64
        y := 68 + row * 46
        isCur := (curHex != "" && StrLower(curHex) = StrLower(hex))
        frame := pg.AddProgress("x" (x - 3) " y" (y - 3) " w62 h40 -E0x20000 Background" Format("{:06X}", isCur ? ThemeTextRgb : PaintBgRgb()))
        sw := pg.AddProgress("x" x " y" y " w56 h34 -E0x20000 Background" hex)
        st.swatches[sw.Hwnd] := hex
        st.swatches[frame.Hwnd] := hex
    }

    btnEye  := pg.AddButton("x16 y164 w251 h28", "Pick from screen")
    btnMore := pg.AddButton("x16 y198 w251 h28", "More colors")
    btnDef  := pg.AddButton("x16 y232 w251 h28", isBg ? "Default (Dark / Light)" : "Follow Windows accent")
    for c in [btnEye, btnMore, btnDef] {
        StyleControlTheme(c, dark)
    }
    btnEye.OnEvent("Click", (*) => (ColorPopupClose(), SetTimer(ColorPopupStartEyedropper.Bind(kind), -150)))
    btnMore.OnEvent("Click", (*) => (ColorPopupClose(), SetTimer(isBg ? PickCustomUiColor : PickCustomAccentColor, -60)))
    btnDef.OnEvent("Click", (*) => (ColorPopupClose(), SetTimer(ColorPopupApplyPick.Bind(kind, ""), -1)))
    pg.OnEvent("Escape", (*) => ColorPopupClose())
    pg.OnEvent("Close", (*) => ColorPopupClose())

    st.gui := pg
    st.kind := kind
    OnMessage(0x0201, ColorPopupClick)    ; WM_LBUTTONDOWN: a click on a swatch

    pg.Show("AutoSize Hide")
    wr := Buffer(16, 0)
    DllCall("GetWindowRect", "Ptr", pg.Hwnd, "Ptr", wr)
    pw := NumGet(wr, 8, "Int") - NumGet(wr, 0, "Int")
    ph := NumGet(wr, 12, "Int") - NumGet(wr, 4, "Int")
    px := 0, py := 0
    ar := Buffer(16, 0)
    if DllCall("GetWindowRect", "Ptr", anchorCtrl.Hwnd, "Ptr", ar) {
        px := NumGet(ar, 0, "Int")
        py := NumGet(ar, 12, "Int") + 4
        mi := Buffer(40, 0)
        NumPut("UInt", 40, mi)
        hMon := DllCall("MonitorFromWindow", "Ptr", anchorCtrl.Hwnd, "UInt", 2, "Ptr")
        if (hMon && DllCall("GetMonitorInfoW", "Ptr", hMon, "Ptr", mi)) {
            workL := NumGet(mi, 20, "Int"), workT := NumGet(mi, 24, "Int"), workR := NumGet(mi, 28, "Int"), workB := NumGet(mi, 32, "Int")
            px := Max(workL, Min(px, workR - pw))
            if (py + ph > workB) {
                py := Max(workT, NumGet(ar, 4, "Int") - ph - 4)
            }
        }
    }
    DllCall("SetWindowPos", "Ptr", pg.Hwnd, "Ptr", 0, "Int", px, "Int", py, "Int", 0, "Int", 0, "UInt", 0x0045)    ; NOSIZE | NOZORDER | SHOWWINDOW
    try WinActivate("ahk_id " pg.Hwnd)
}

ColorPopupClick(wParam, lParam, msg, hwnd) {
    st := ColorPopupState()
    if !IsObject(st.gui) {
        return
    }
    hex := ""
    if st.swatches.Has(hwnd) {
        hex := st.swatches[hwnd]
    } else if (hwnd = st.gui.Hwnd) {    ; some controls let the click fall through to the window: find the swatch under the cursor
        pt := Buffer(8, 0)
        DllCall("GetCursorPos", "Ptr", pt)
        mx := NumGet(pt, 0, "Int"), my := NumGet(pt, 4, "Int")
        rc := Buffer(16, 0)
        for h, v in st.swatches {
            if (DllCall("GetWindowRect", "Ptr", h, "Ptr", rc)
                && mx >= NumGet(rc, 0, "Int") && mx < NumGet(rc, 8, "Int") && my >= NumGet(rc, 4, "Int") && my < NumGet(rc, 12, "Int")) {
                hex := v
                break
            }
        }
    }
    if (hex = "") {
        return
    }
    SetTimer(ColorPopupApplyPick.Bind(st.kind, hex), -1)    ; never destroy the popup from inside its own message
    return 0
}

ColorPopupApplyPick(kind, hex) {
    ColorPopupClose()
    if (kind = "bg") {
        ApplyCustomUiColor(hex)
    } else {
        ApplyAccentChoice(hex = "" ? "windows" : "custom", hex)
    }
}

ColorPopupStartEyedropper(kind) {
    if (kind = "bg") {
        StartColorEyedropper()
    } else {
        StartColorEyedropper((hex) => ApplyAccentChoice("custom", hex))
    }
}

ResetUiColors() {
    global UI_Custom_Color, UI_Accent_Mode
    UI_Custom_Color := ""
    UI_Accent_Mode := "windows"
    ReapplyUiTheme()
    DebugLogEvent("Colors reset: plain Dark / Light background and the Windows accent color")
}

ShowAccentMenu(ctrl) {
    global UI_Accent_Mode
    m := Menu()
    m.Add("Use Windows accent color", (*) => ApplyAccentChoice("windows"))
    m.Add("Choose custom accent...", (*) => PickCustomAccentColor())
    m.Add("Pick accent with eyedropper", (*) => StartColorEyedropper((hex) => ApplyAccentChoice("custom", hex)))
    m.Check(UI_Accent_Mode = "custom" ? "Choose custom accent..." : "Use Windows accent color")
    rc := Buffer(16, 0)
    if DllCall("GetWindowRect", "Ptr", ctrl.Hwnd, "Ptr", rc.Ptr) {
        CoordMode("Menu", "Screen")
        m.Show(NumGet(rc, 0, "Int"), NumGet(rc, 12, "Int"))
    } else {
        ctrl.GetPos(&cx, &cy, , &ch)
        m.Show(cx, cy + ch)
    }
}

RgbToBgr(rgb) {
    return ((rgb & 0xFF) << 16) | (rgb & 0xFF00) | ((rgb >> 16) & 0xFF)
}

MixRgb(a, b, t) {
    r  := Round(((a >> 16) & 0xFF) * (1 - t) + ((b >> 16) & 0xFF) * t)
    gr := Round(((a >> 8) & 0xFF) * (1 - t) + ((b >> 8) & 0xFF) * t)
    bl := Round((a & 0xFF) * (1 - t) + (b & 0xFF) * t)
    return (r << 16) | (gr << 8) | bl
}

; --- contrast helpers (WCAG relative luminance / contrast ratio) ---
LinearChannel(c) {
    c := c / 255
    return (c <= 0.03928) ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4
}

RelLuminance(rgb) {
    return 0.2126 * LinearChannel((rgb >> 16) & 0xFF) + 0.7152 * LinearChannel((rgb >> 8) & 0xFF) + 0.0722 * LinearChannel(rgb & 0xFF)
}

ContrastRatio(a, b) {
    la := RelLuminance(a), lb := RelLuminance(b)
    return (Max(la, lb) + 0.05) / (Min(la, lb) + 0.05)
}

; Pushes fg lighter or darker (whichever helps) until it reaches minRatio against bg
EnsureContrast(fg, bg, minRatio := 3.0) {
    if (ContrastRatio(fg, bg) >= minRatio) {
        return fg
    }
    target := (RelLuminance(bg) < 0.179) ? 0xFFFFFF : 0x000000
    Loop 24 {
        fg := MixRgb(fg, target, 0.08)
        if (ContrastRatio(fg, bg) >= minRatio) {
            break
        }
    }
    return fg
}

; Palette for every window: plain Dark / Light preset, or a palette computed from the user's custom color.
RefreshThemeColors() {
    global UI_Dark_Mode, ThemeTextRgb, ThemeDisabledRgb, UI_Custom_Color, UI_Accent_Mode, UI_Accent_Color, UI_Backdrop, ThemeBackdropActive
    global ThemeBgRgb, ThemeSurfaceRgb, ThemeTextRgb, ThemeMutedRgb, ThemeDisabledRgb, ThemeBorderRgb, ThemeAccentRgb
    global themeBgBrush, themeSurfaceBrush

    if !(UI_Backdrop = "mica" || UI_Backdrop = "micaalt" || UI_Backdrop = "acrylic") {
        UI_Backdrop := "none"
    }
    ThemeBackdropActive := (UI_Backdrop != "none") && BackdropSupported()
if ThemeBackdropActive {
    UI_Dark_Mode := true    ; backdrop only reads well with light text, so Light mode is off while one is on
}

    ; with a backdrop on, the window background is the material itself, so the custom background color is kept in the
    ; settings but not used (Dark / Light mode decides the palette instead)
    if (!ThemeBackdropActive && RegExMatch(UI_Custom_Color, "i)^[0-9a-f]{6}$")) {
        bg := Integer("0x" UI_Custom_Color)
        UI_Dark_Mode := (RelLuminance(bg) < 0.179)          ; below this, white text has the better contrast
        text := UI_Dark_Mode ? 0xFFFFFF : 0x000000
        surface := MixRgb(bg, 0xFFFFFF, UI_Dark_Mode ? 0.10 : 0.55)   ; inputs / lists / group fills: lighter shade
        if (ContrastRatio(surface, bg) < 1.08) {                       ; near-white background: go darker instead
            surface := MixRgb(bg, 0x000000, 0.08)
        }
        if (ContrastRatio(text, surface) < 4.5) {                      ; mid-tone background: move away from the text color
            surface := MixRgb(bg, UI_Dark_Mode ? 0x000000 : 0xFFFFFF, 0.12)
        }
        ThemeBgRgb := bg
        ThemeSurfaceRgb := surface
    } else {
        if !ThemeBackdropActive {
            UI_Custom_Color := ""
        }
        if UI_Modern_Look {
            ThemeBgRgb := UI_Dark_Mode ? 0x17181C : 0xF2F3F7
            ThemeSurfaceRgb := UI_Dark_Mode ? 0x22242A : 0xFFFFFF
        } else {
            ThemeBgRgb := UI_Dark_Mode ? 0x1E1E1E : 0xF4F5F7
            ThemeSurfaceRgb := UI_Dark_Mode ? 0x282828 : 0xFFFFFF
        }
    }

    ThemeTextRgb     := UI_Dark_Mode ? 0xFFFFFF : 0x000000
    if (UI_Modern_Look && (UI_Custom_Color = "" || ThemeBackdropActive)) {
        ThemeTextRgb := UI_Dark_Mode ? 0xE9EAF0 : 0x1A1C22    ; slightly softer than pure white / black
    }
    if (ThemeBackdropActive && ThemeTextRgb = 0x000000) {
        ThemeTextRgb := 0x0A0A0A    ; pure black would be see-through on a backdrop
    }
    ThemeBorderRgb   := UI_Soft_Look ? EnsureContrast(MixRgb(ThemeBgRgb, ThemeTextRgb, 0.16), ThemeBgRgb, 1.25)
                                     : EnsureContrast(MixRgb(ThemeBgRgb, ThemeTextRgb, 0.30), ThemeBgRgb, 1.7)
    ThemeMutedRgb    := EnsureContrast(MixRgb(ThemeTextRgb, ThemeBgRgb, 0.28), ThemeSurfaceRgb, 4.5)
    ThemeDisabledRgb := MixRgb(ThemeTextRgb, ThemeBgRgb, 0.55)

    if (UI_Accent_Mode = "custom" && RegExMatch(UI_Accent_Color, "i)^[0-9a-f]{6}$")) {
        accent := Integer("0x" UI_Accent_Color)
    } else {
        accent := RgbToBgr(GetSystemAccentColorBGR())
    }
    ThemeAccentRgb := EnsureContrast(accent, ThemeBgRgb, 3.0)

    oldBg := IsSet(themeBgBrush) ? themeBgBrush : 0
    oldSurface := IsSet(themeSurfaceBrush) ? themeSurfaceBrush : 0
    themeBgBrush := DllCall("CreateSolidBrush", "UInt", RgbToBgr(PaintBgRgb()), "Ptr")
    themeSurfaceBrush := DllCall("CreateSolidBrush", "UInt", RgbToBgr(ThemeSurfaceRgb), "Ptr")
    for br in [oldBg, oldSurface] {
        if br {
            try DllCall("DeleteObject", "Ptr", br)
        }
    }
}

; ==============================================================================
; PART 2 - WINDOW BACKDROP (Mica / Mica Alt / Acrylic)
; Choosing: BackdropModes, BackdropIndex, BackdropSupported (Windows 11 22H2+), OnBackdropDropdownChange, ApplyBackdropChoice,
;           ResetWindowStyleFromTray.   Painting rule: PaintBgRgb (pure black where the backdrop must show through).
; Applying: ApplyBackdropSolid, ApplyBackdropGlass.   Monitor changes: OnSettingsEnterSizeMove / ExitSizeMove / DpiChanged / PosChanged,
;           BackdropCheckMonitorNow, BackdropTrailingCheck, BackdropDragMap, BackdropIsDragging, BackdropModeCache, BackdropSetCachedMode.
; Cover + fade: BackdropCoverPool, BackdropEnsureCover, BackdropGetVisibleRect, BackdropSyncCoverPos, BackdropHideCover,
;           BackdropFadeCache, BackdropFadeTransition, BackdropFadeTick.
; ==============================================================================

; Colour used to paint "window background" areas. A backdrop shows through wherever the app paints pure black.
PaintBgRgb(hwnd := 0) {
    global ThemeBackdropActive, ThemeBgRgb
    if (hwnd && DllCall("GetPropW", "Ptr", DllCall("GetAncestor", "Ptr", hwnd, "UInt", 2, "Ptr"), "Str", "OENoBackdrop", "Ptr")) {
        return ThemeBgRgb
    }
    return ThemeBackdropActive ? 0x000000 : ThemeBgRgb
}

BackdropSupported() {
    static ok := ""
    if (ok = "") {
        ok := (VerCompare(A_OSVersion, "10.0.22621") >= 0)    ; Windows 11 22H2 or newer
    }
    return ok
}

ResetWindowStyleFromTray() {
    global UI_Backdrop, SettingsGui
    UI_Backdrop := "none"
    if IsObject(SettingsGui) {
        ReapplyUiTheme()      ; Settings is open: it gets rebuilt without the backdrop
        return
    }
    DoReapplyUiTheme()        ; refresh palette, menus and tray right now, and queue the save
    OpenSettingsGui()         ; then show Settings with the plain style
}

BackdropModes() {
    return ["none", "mica", "micaalt", "acrylic"]
}

BackdropIndex() {
    global UI_Backdrop
    for i, m in BackdropModes() {
        if (m = UI_Backdrop) {
            return i
        }
    }
    return 1
}

OnBackdropDropdownChange(ddl) {
    global UI_Backdrop
    mode := BackdropModes()[ddl.Value]
    if (UI_Backdrop = "none" && mode != "none") {
        msg := "Window backdrops (Mica / Mica Alt / Acrylic) are experimental.`n`n"
        msg .= "On some systems the text in this window may not display.`n`n"
        msg .= "If that happens:`n"
        msg .= "  - Hold Shift while launching OLED Engine to start with the backdrop off, or`n"
        msg .= "  - Right-click the tray icon and choose 'Reset Window Style (Backdrop Off)'.`n`n"
        msg .= "Turn the backdrop on?"
        if (MsgBox(msg, "OLED Engine - Backdrop (experimental)", "YesNo Icon! 262144") != "Yes") {
            ddl.Choose(1)
            return
        }
    }
    ApplyBackdropChoice(mode)
}

; Mica / Mica Alt / Acrylic can fail to draw when the window lands on another monitor (different HDR mode, scale or graphics
; adapter). The app paints black on glass, so the window then turns see-through. After a move to another monitor, ask Windows
; to build the backdrop again for the new monitor.
OnSettingsEnterSizeMove(wParam, lParam, msg, hwnd) {
    global ThemeBackdropActive, SettingsGui
    if (!IsSet(ThemeBackdropActive) || !ThemeBackdropActive || !IsSet(SettingsGui) || !IsObject(SettingsGui) || hwnd != SettingsGui.Hwnd) {
        return
    }
    BackdropDragMap()[hwnd] := true
}

OnSettingsExitSizeMove(wParam, lParam, msg, hwnd) {
    global ThemeBackdropActive, SettingsGui
    if (!IsSet(ThemeBackdropActive) || !ThemeBackdropActive || !IsSet(SettingsGui) || !IsObject(SettingsGui) || hwnd != SettingsGui.Hwnd) {
        return
    }
    BackdropDragMap()[hwnd] := false
    BackdropCheckMonitorNow(hwnd, true)    ; re-check once when the drag ends (also refreshes the cached monitor layout)
}

OnSettingsDpiChanged(wParam, lParam, msg, hwnd) {
    global ThemeBackdropActive, SettingsGui
    if (!IsSet(ThemeBackdropActive) || !ThemeBackdropActive || !IsSet(SettingsGui) || !IsObject(SettingsGui) || hwnd != SettingsGui.Hwnd) {
        return
    }
    BackdropCheckMonitorNow(hwnd, true)
}

; WM_WINDOWPOSCHANGED: arrives on every step of a drag (and on Win+Shift+Arrow moves). It runs INSIDE the drag loop, so it must be
; nearly free: it is throttled to ~30 ms and the check itself only reads cached monitor data. A trailing check catches the last step.
OnSettingsPosChanged(wParam, lParam, msg, hwnd) {
    global ThemeBackdropActive, SettingsGui
    static lastTick := 0
    if (!IsSet(ThemeBackdropActive) || !ThemeBackdropActive || !IsSet(SettingsGui) || !IsObject(SettingsGui) || hwnd != SettingsGui.Hwnd) {
        return
    }
    now := A_TickCount
    if (now - lastTick < 30) {
        SetTimer(BackdropTrailingCheck, -80)
        return
    }
    lastTick := now
    BackdropCheckMonitorNow(hwnd)
}

BackdropTrailingCheck() {
    global ThemeBackdropActive, SettingsGui
    if (!IsSet(ThemeBackdropActive) || !ThemeBackdropActive || !IsSet(SettingsGui) || !IsObject(SettingsGui)) {
        return
    }
    try BackdropCheckMonitorNow(SettingsGui.Hwnd)
}

BackdropDragMap() {
    static d := Map()    ; hwnd -> true between WM_ENTERSIZEMOVE and WM_EXITSIZEMOVE
    return d
}

BackdropIsDragging(hwnd) {
    d := BackdropDragMap()
    return (d.Has(hwnd) && d[hwnd] && GetKeyState("LButton", "P"))    ; the button check un-sticks the flag if EXITSIZEMOVE never came
}

; Mica / Mica Alt / Acrylic over GDI-drawn controls does not survive on every monitor (observed: the controls vanish on a second
; monitor with another refresh rate, while a screenshot still shows them). So the glass is only used while the window is fully
; inside the MAIN monitor. As soon as any part of it reaches another monitor (any non-main monitor, however many there are), the
; SAME window switches to the plain solid style in place: no material, no extended glass. The app already paints every background
; black, so it simply becomes a solid black window with everything visible. No rebuild, so the window does not jump back to the
; center and unsaved edits are kept. Once it is fully back on the main monitor the backdrop returns.
BackdropModeCache() {
    static mode := Map()    ; hwnd -> "glass" / "solid"
    return mode
}

BackdropFadeCache() {
    static fades := Map()    ; hwnd -> active fade state
    return fades
}

BackdropCoverPool() {
    static pool := Map()     ; hwnd -> reusable hidden overlay Gui
    return pool
}

BackdropEnsureCover(hwnd) {
    pool := BackdropCoverPool()
    if pool.Has(hwnd) {
        existing := pool[hwnd]
        if (IsObject(existing) && DllCall("IsWindow", "Ptr", existing.Hwnd, "Int")) {
            return existing
        }
        pool.Delete(hwnd)
    }
    baseBg := PaintBgRgb()
    isDark := ((baseBg & 0xFF) < 0x80)
    cover := Gui("-Caption +ToolWindow +E0x08080020 +Owner" hwnd)    ; WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_NOACTIVATE
    cover.BackColor := isDark ? "161616" : "F3F3F3"
    try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", cover.Hwnd, "UInt", 33, "Int*", 2, "UInt", 4)    ; DWMWCP_ROUND
    DllCall("SetLayeredWindowAttributes", "Ptr", cover.Hwnd, "UInt", 0, "UChar", 0, "UInt", 0x2)
    cover.Show("x0 y0 w1 h1 Hide")
    pool[hwnd] := cover
    return cover
}

BackdropGetVisibleRect(hwnd, &x, &y, &w, &h) {
    rect := Buffer(16, 0)
    if (DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hwnd, "UInt", 9, "Ptr", rect, "UInt", 16) = 0) {
        x := NumGet(rect, 0, "Int")
        y := NumGet(rect, 4, "Int")
        w := NumGet(rect, 8, "Int") - x
        h := NumGet(rect, 12, "Int") - y
        return true
    }
    try {
        WinGetPos(&x, &y, &w, &h, hwnd)
        return true
    }
    return false
}

BackdropSyncCoverPos(state, showNow := false) {
    if (!IsObject(state) || !DllCall("IsWindow", "Ptr", state.hwnd, "Int") || !DllCall("IsWindow", "Ptr", state.cover.Hwnd, "Int")) {
        return
    }
    if BackdropGetVisibleRect(state.hwnd, &x, &y, &w, &h) {
        key := x "," y "," w "," h
        if (!showNow && key = state.lastRect) {    ; window did not move: no SetWindowPos
            return
        }
        state.lastRect := key
        flags := showNow ? 0x0054 : 0x0014    ; SWP_SHOWWINDOW | SWP_NOACTIVATE | SWP_NOZORDER
        DllCall("SetWindowPos", "Ptr", state.cover.Hwnd, "Ptr", 0, "Int", x, "Int", y, "Int", w, "Int", h, "UInt", flags)
    }
}

BackdropHideCover(cover) {
    if (IsObject(cover) && DllCall("IsWindow", "Ptr", cover.Hwnd, "Int")) {
        DllCall("SetLayeredWindowAttributes", "Ptr", cover.Hwnd, "UInt", 0, "UChar", 0, "UInt", 0x2)
        DllCall("SetWindowPos", "Ptr", cover.Hwnd, "Ptr", 0, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x0097)    ; SWP_HIDEWINDOW | SWP_NOACTIVATE | SWP_NOZORDER | SWP_NOMOVE | SWP_NOSIZE
    }
}

; Glass <-> solid switch hidden behind a short dip: the cover fades in (time based, eased), the style is swapped while it is nearly
; opaque, it holds a beat so the repaint finishes unseen, then fades out. Everything is driven by the clock (not by tick counts), so a
; slow frame just skips ahead instead of making the fade look choppy.
BackdropFadeTransition(hwnd, targetMode) {
    static IN_MS := 140, HOLD_MS := 40, OUT_MS := 260, PEAK := 130
    fades := BackdropFadeCache()
    if fades.Has(hwnd) {
        state := fades[hwnd]
        if (state.target = targetMode) {
            return
        }
        state.target := targetMode
        if (state.swapped) {    ; already swapped to the old style: dip again from where the fade is now
            state.phase := "in"
            state.swapped := false
            state.t0 := A_TickCount
            state.a0 := state.alpha
        }
        return
    }

    cover := BackdropEnsureCover(hwnd)
    state := {
        hwnd: hwnd,
        cover: cover,
        target: targetMode,
        phase: "in",
        alpha: 0,
        a0: 0,
        t0: A_TickCount,
        swapped: false,
        lastRect: "",
        shown: -1,
        timer: 0
    }
    DllCall("SetLayeredWindowAttributes", "Ptr", cover.Hwnd, "UInt", 0, "UChar", 0, "UInt", 0x2)
    BackdropSyncCoverPos(state, true)

    tickFn := (*) => BackdropFadeTick(state)
    state.timer := tickFn
    fades[hwnd] := state
    SetTimer(tickFn, 15)
}

BackdropFadeTick(state) {
    static IN_MS := 140, HOLD_MS := 40, OUT_MS := 260, PEAK := 130
    fades := BackdropFadeCache()
    hwnd := state.hwnd
    cover := state.cover

    if (!DllCall("IsWindow", "Ptr", hwnd, "Int") || !IsObject(cover) || !DllCall("IsWindow", "Ptr", cover.Hwnd, "Int")) {
        SetTimer(state.timer, 0)
        if fades.Has(hwnd) {
            fades.Delete(hwnd)
        }
        return
    }

    BackdropSyncCoverPos(state, false)
    now := A_TickCount

    if (state.phase = "in") {
        p := Min(1.0, (now - state.t0) / IN_MS)
        e := p * (2 - p)    ; ease-out
        state.alpha := Round(state.a0 + (PEAK - state.a0) * e)
        if (p >= 1.0) {
            state.alpha := PEAK
            if !state.swapped {
                state.swapped := true
                if (state.target = "solid") {
                    ApplyBackdropSolid(hwnd)
                } else {
                    ApplyBackdropGlass(hwnd)
                }
            }
            state.phase := "hold"
            state.t0 := A_TickCount
        }
    } else if (state.phase = "hold") {
        if (now - state.t0 >= HOLD_MS) {
            state.phase := "out"
            state.t0 := now
        }
    } else {
        p := Min(1.0, (now - state.t0) / OUT_MS)
        e := p * p * (3 - 2 * p)    ; smoothstep
        state.alpha := Round(PEAK * (1.0 - e))
        if (p >= 1.0) {
            SetTimer(state.timer, 0)
            BackdropHideCover(cover)
            if fades.Has(hwnd) {
                fades.Delete(hwnd)
            }
            return
        }
    }
    if (state.alpha != state.shown) {    ; only touch the cover when its opacity really changed
        state.shown := state.alpha
        DllCall("SetLayeredWindowAttributes", "Ptr", cover.Hwnd, "UInt", 0, "UChar", state.alpha, "UInt", 0x2)
    }
}
BackdropSetCachedMode(hwnd, val) {
    mode := BackdropModeCache()
    fades := BackdropFadeCache()
    pool := BackdropCoverPool()
    if (val = "") {
        if fades.Has(hwnd) {
            SetTimer(fades[hwnd].timer, 0)
            fades.Delete(hwnd)
        }
        if pool.Has(hwnd) {
            try pool[hwnd].Destroy()
            pool.Delete(hwnd)
        }
        if mode.Has(hwnd) {
            mode.Delete(hwnd)
        }
    } else {
        mode[hwnd] := val
    }
}

BackdropCheckMonitorNow(hwnd, refreshHdr := false) {
    global ThemeBackdropActive, cachedHdrState, lastHdrCheckTick
    static monTick := 0, monCount := 1, pl := 0, pt := 0, pr := 0, pb := 0
    mode := BackdropModeCache()
    fades := BackdropFadeCache()
    if (!ThemeBackdropActive || !hwnd || !DllCall("IsWindow", "Ptr", hwnd, "Int") || DllCall("IsIconic", "Ptr", hwnd, "Int")) {
        return
    }
    if refreshHdr {
        cachedHdrState := QueryWindowsPrimaryHdrState()
        lastHdrCheckTick := A_TickCount
    }
    ; Monitor layout is cached (refreshed at most once a second, and on every drop / DPI change) so the per-drag-step cost is tiny.
    if (refreshHdr || A_TickCount - monTick > 1000) {
        try {
            monCount := MonitorGetCount()
            MonitorGet(MonitorGetPrimary(), &pl, &pt, &pr, &pb)
        } catch {
            return
        }
        monTick := A_TickCount
    }
    onPrimaryOnly := true
    if (monCount > 1) {    ; single monitor: nothing to switch, the glass always stays
        if !BackdropGetVisibleRect(hwnd, &wx, &wy, &ww, &wh) {
            return
        }
        onPrimaryOnly := (wx >= pl && wy >= pt && wx + ww <= pr && wy + wh <= pb)    ; visible frame only, not the invisible resize border
        if (!BackdropCoverPool().Has(hwnd) && !BackdropIsDragging(hwnd)) {
            BackdropEnsureCover(hwnd)    ; built before it is needed, never in the middle of a drag
        }
    }
    want := (!cachedHdrState && onPrimaryOnly) ? "glass" : "solid"
    have := mode.Has(hwnd) ? mode[hwnd] : "glass"
    if (want = have) {
        return
    }
    ; Leaving the main monitor switches at once (otherwise the controls vanish). Coming back waits for the drop, so the heavy
    ; style swap never runs inside the drag loop (that was the stutter) and the window cannot flap at the screen edge.
    if (want = "glass" && BackdropIsDragging(hwnd)) {
        SetTimer(BackdropTrailingCheck, -150)
        return
    }
    mode[hwnd] := want
    BackdropFadeTransition(hwnd, want)
}

ApplyBackdropSolid(hwnd) {
    global ThemeBorderRgb
    noMargins := Buffer(16, 0)
    try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd, "UInt", 38, "Int*", 1, "UInt", 4)    ; DWMSBT_NONE
    try DllCall("dwmapi\DwmExtendFrameIntoClientArea", "Ptr", hwnd, "Ptr", noMargins)
    try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd, "UInt", 35, "UInt*", 0x000000, "UInt", 4)    ; black title bar
    try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd, "UInt", 34, "UInt*", RgbToBgr(ThemeBorderRgb), "UInt", 4)
    DllCall("InvalidateRect", "Ptr", hwnd, "Ptr", 0, "Int", 0)
}
ApplyBackdropGlass(hwnd) {
    global UI_Backdrop, ThemeTextRgb
    backdropType := (UI_Backdrop = "mica") ? 2 : (UI_Backdrop = "acrylic") ? 3 : 4
    margins := Buffer(16, 0xFF)
    try DllCall("dwmapi\DwmExtendFrameIntoClientArea", "Ptr", hwnd, "Ptr", margins)
    try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd, "UInt", 38, "Int*", backdropType, "UInt", 4)
    try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd, "UInt", 35, "UInt*", 0xFFFFFFFE, "UInt", 4)
    try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd, "UInt", 36, "UInt*", RgbToBgr(ThemeTextRgb), "UInt", 4)
    try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd, "UInt", 34, "UInt*", 0xFFFFFFFE, "UInt", 4)
    SetTimer(() => (DllCall("IsWindow", "Ptr", hwnd, "Int") ? DllCall("RedrawWindow", "Ptr", hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x0581) : 0), -20)    ; one no-erase repaint, outside the move message
}

ApplyBackdropChoice(mode) {
    global UI_Backdrop, SettingsGui, StatsPromptGui, RefreshPromptGui
    prev := UI_Backdrop
    UI_Backdrop := mode
    DebugLogEvent("Window backdrop set to " mode)
    if (prev != "none" && mode != "none" && BackdropSupported()) {
        hwnds := []
        try {
            if IsObject(SettingsGui)
                hwnds.Push(SettingsGui.Hwnd)
        }
        try {
            if IsObject(StatsPromptGui)
                hwnds.Push(StatsPromptGui.gui.Hwnd)
        }
        try {
            if IsObject(RefreshPromptGui)
                hwnds.Push(RefreshPromptGui.Hwnd)
        }
        for h in hwnds {
            BackdropSetCachedMode(h, "solid")
            BackdropCheckMonitorNow(h, true)
        }
        QueueSettingsSave()
        return
    }
    ReapplyUiTheme()
}


; ==============================================================================
; PART 3 - CONTROL SKINNING AND WINDOW HELPERS
; How the Settings window (and the Stats / Refresh popups) draw their controls, plus the helpers that show and theme a window.
; Message hooks that call into this part (OnMessage for OnCtlColor / OnTabDrawItem) are registered in OLED_Engine.ahk.
; ==============================================================================

; ---- GDI+ helpers (anti-aliased toggle drawing) ------------------------------
GdipStart(shutdown := false) {
    static token := 0
    if shutdown {
        if token {
            DllCall("gdiplus\GdiplusShutdown", "Ptr", token)
            token := 0
        }
        return 0
    }
    if !token {
        si := Buffer(A_PtrSize = 8 ? 24 : 16, 0)
        NumPut("UInt", 1, si, 0)
        DllCall("gdiplus\GdiplusStartup", "Ptr*", &token, "Ptr", si, "Ptr", 0)
    }
    return token
}

GdipFillPill(gfx, x, y, w, h, argb) {
    br := 0
    DllCall("gdiplus\GdipCreateSolidFill", "UInt", argb, "Ptr*", &br)
    DllCall("gdiplus\GdipFillEllipseI", "Ptr", gfx, "Ptr", br, "Int", x, "Int", y, "Int", h, "Int", h)
    DllCall("gdiplus\GdipFillEllipseI", "Ptr", gfx, "Ptr", br, "Int", x + w - h, "Int", y, "Int", h, "Int", h)
    DllCall("gdiplus\GdipFillRectangleI", "Ptr", gfx, "Ptr", br, "Int", x + h // 2, "Int", y, "Int", w - h, "Int", h)
    DllCall("gdiplus\GdipDeleteBrush", "Ptr", br)
}

GdipFillCircle(gfx, x, y, d, argb) {
    br := 0
    DllCall("gdiplus\GdipCreateSolidFill", "UInt", argb, "Ptr*", &br)
    DllCall("gdiplus\GdipFillEllipseI", "Ptr", gfx, "Ptr", br, "Int", x, "Int", y, "Int", d, "Int", d)
    DllCall("gdiplus\GdipDeleteBrush", "Ptr", br)
}

BgrToArgb(bgr, alpha := 0xFF) {
    return (alpha << 24) | ((bgr & 0xFF) << 16) | (bgr & 0xFF00) | ((bgr >> 16) & 0xFF)
}

; ---- Settings window animation engine -------------------------------------------------------------------------------
; Any custom-drawn control in the Settings window can animate by asking UiAnimTrack(hwnd, target) for its current progress
; (0..1, eased) while it draws; the same call with a key ("en") tracks a second value on that control, used for the enabled / disabled fade. target is where the control should end up (0 = off / left, 1 = on / right). The first time a
; control is seen it simply sits at its target (no animation on open). When the target changes, the progress runs over ~120 ms.
; [anim-fix] The progress is read from the clock and each paint asks for the next one until the move is done. It no longer
; depends on a timer: the tooltip bubble's 1 ms / priority-100 timer (FloatTip.ahk) starved the old 15 ms animation timer while the
; pointer was over a control, so the switch stayed stuck at its old position after a click.
UiAnimStore() {
    static s := {m: Map(), fade: false, inst: Map(), dis: Map()}    ; fade: SetControlsEnabled is running its enabled / disabled fade; inst: text labels switch colour at once (see SetControlsEnabled)
    return s
}

UiAnimTrack(hwnd, target, key := "", ms := 120) {
    global SettingsGui
    ; only controls inside the Settings window, or a window marked OEAnimate, animate
    try {
        root := DllCall("GetAncestor", "Ptr", hwnd, "UInt", 2, "Ptr")
        if (!DllCall("GetPropW", "Ptr", root, "Str", "OEAnimate", "Ptr") && (!IsObject(SettingsGui) || root != SettingsGui.Hwnd)) {
            return target
        }
    } catch {
        return target
    }
    s := UiAnimStore()
    id := (key = "") ? hwnd : hwnd ":" key    ; one control can carry several tracks (switch position, enabled fade)
    if !s.m.Has(id) {
        if (s.m.Count > 300) {    ; forget controls of windows that no longer exist
            dead := []
            for k, v in s.m {
                if !DllCall("IsWindow", "Ptr", v.hwnd, "Int") {
                    dead.Push(k)
                }
            }
            for k in dead {
                s.m.Delete(k)
            }
        }
        s.m[id] := {hwnd: hwnd, cur: target, tgt: target, from: target, t0: 0}
        return target
    }
    e := s.m[id]
    if (e.tgt != target) {
        e.from := e.cur    ; a click in the middle of a move turns around from where the knob is now
        e.tgt := target
        e.t0 := A_TickCount
        if (key != "" && (!s.fade || s.inst.Has(hwnd))) {    ; an enabled / disabled change nobody is driving (or a text label, which is never faded): show it at once
            e.cur := e.tgt
        }
    }
    if (e.cur != e.tgt) {
        p := Min(1.0, (A_TickCount - e.t0) / ms)
        e.cur := (p >= 1.0) ? e.tgt : e.from + (e.tgt - e.from) * p
        if (e.cur != e.tgt) {
            if (key = "") {
                DllCall("InvalidateRect", "Ptr", hwnd, "Ptr", 0, "Int", 0)    ; the next frame is drawn right after this paint
            }    ; keyed (enabled fade) tracks are stepped together by SetControlsEnabled
        }
    }
    return e.cur * e.cur * (3 - 2 * e.cur)
}

; Blends two 0xAARRGGBB colours (p = 0 gives a, p = 1 gives b)
BlendArgb(a, b, p) {
    out := 0
    for sh in [24, 16, 8, 0] {
        ca := (a >> sh) & 0xFF
        cb := (b >> sh) & 0xFF
        out |= (Round(ca + (cb - ca) * p) & 0xFF) << sh
    }
    return out
}

; [flicker-fix] Off-screen painting for the custom-drawn controls. Drawing the background, track, knob and text straight onto the
; screen showed every step on every click / hover / drag (the flicker). Now each control is drawn into a memory bitmap and copied once.
BufferedPaintBegin(hdc, l, t, r, b, &bp) {
    bp := {mem: 0, bmp: 0, old: 0, screen: hdc, x: l, y: t, w: r - l, h: b - t}
    if (bp.w <= 0 || bp.h <= 0) {
        return hdc
    }
    mem := DllCall("CreateCompatibleDC", "Ptr", hdc, "Ptr")
    if !mem {
        return hdc
    }
    bmp := DllCall("CreateCompatibleBitmap", "Ptr", hdc, "Int", bp.w, "Int", bp.h, "Ptr")
    if !bmp {
        DllCall("DeleteDC", "Ptr", mem)
        return hdc
    }
    bp.old := DllCall("SelectObject", "Ptr", mem, "Ptr", bmp, "Ptr")
    bp.mem := mem
    bp.bmp := bmp
    return mem
}

BufferedPaintEnd(bp) {
    if !IsObject(bp) || !bp.mem {
        return
    }
    DllCall("BitBlt", "Ptr", bp.screen, "Int", bp.x, "Int", bp.y, "Int", bp.w, "Int", bp.h, "Ptr", bp.mem, "Int", 0, "Int", 0, "UInt", 0x00CC0020)
    DllCall("SelectObject", "Ptr", bp.mem, "Ptr", bp.old)
    DllCall("DeleteObject", "Ptr", bp.bmp)
    DllCall("DeleteDC", "Ptr", bp.mem)
    bp.mem := 0
}

; Paints the NM_CUSTOMDRAW checkbox as a modern on/off switch followed by its label.
OnCheckboxCustomDraw(chkCtrl, lParam) {
    global UI_Dark_Mode, ThemeTextRgb, ThemeDisabledRgb
    static nmh := (A_PtrSize = 8) ? 24 : 12
    stage := NumGet(lParam + nmh, 0, "UInt")
    if (stage != 0x00000001) {
        return 0
    }
    hdcOff := nmh + A_PtrSize
    rcOff  := hdcOff + A_PtrSize
    hdc    := NumGet(lParam, hdcOff, "Ptr")
    l := NumGet(lParam, rcOff, "Int")
    t := NumGet(lParam, rcOff + 4, "Int")
    r := NumGet(lParam, rcOff + 8, "Int")
    b := NumGet(lParam, rcOff + 12, "Int")
    state := NumGet(lParam, rcOff + 16 + A_PtrSize, "UInt")

    enabled := DllCall("IsWindowEnabled", "Ptr", chkCtrl.Hwnd, "Int")
    checked := DllCall("SendMessage", "Ptr", chkCtrl.Hwnd, "UInt", 0x00F0, "Ptr", 0, "Ptr", 0, "Ptr") = 1

    ; [flicker-fix] draw off-screen, copy once at the end
    bp := ""
    hdc := BufferedPaintBegin(hdc, l, t, r, b, &bp)
    if bp.mem {
        l := 0, t := 0, r := bp.w, b := bp.h
    }
    ; background (same colour the page uses)
    bgRc := Buffer(16, 0)
    NumPut("Int", l, "Int", t, "Int", r, "Int", b, bgRc)
    bgBrush := DllCall("CreateSolidBrush", "UInt", RgbToBgr(PaintBgRgb(chkCtrl.Hwnd)), "Ptr")
    DllCall("FillRect", "Ptr", hdc, "Ptr", bgRc.Ptr, "Ptr", bgBrush)
    DllCall("DeleteObject", "Ptr", bgBrush)

    if MasterSwitches().Has(chkCtrl.Hwnd) {
        PaintMasterSwitch(chkCtrl, hdc, l, t, r, b, checked, enabled, MasterSwitches()[chkCtrl.Hwnd])
        BufferedPaintEnd(bp)
        return 0x00000004
    }

    ; switch geometry
    tw := 32, th := 18
    tx := l + 1
    ty := ((t + b) // 2) - (th // 2)

    accent := BgrToArgb(GetWindowsAccentColorBGR())
    ; [fade] enabled <-> disabled look blends over ~180 ms instead of snapping
    ; [grey-toggle-fix2] The enabled look is taken straight from the real state (1 or 0), never from a half-finished fade, so a greyed
    ; switch can not be left part-way (that showed up as a dull red track with a light knob). All controls now change state at once anyway.
    enP := enabled ? 1 : 0
    offCol  := BlendArgb(UI_Dark_Mode ? 0xFF2F2F34 : 0xFFE2E4E8, UI_Dark_Mode ? 0xFF4A4A52 : 0xFFC4C7CE, enP)
    ; [grey-toggle-fix] A greyed-out switch that is ON used to be the accent colour at 33% opacity: a muddy dark red with a grey knob.
    ; It is now a plain neutral grey (a bit lighter than the OFF track, so ON still reads from the knob position) and fades to the accent when enabled.
    onCol   := BlendArgb(UI_Dark_Mode ? 0xFF55555C : 0xFFB4B7BF, accent, enP)
    knobCol := BlendArgb(UI_Dark_Mode ? 0xFF8C8C95 : 0xFFF4F4F6, 0xFFFFFFFF, enP)
    ; [anim] knob slides and the track colour blends instead of snapping (progress 0 = off, 1 = on)
    prog := UiAnimTrack(chkCtrl.Hwnd, checked ? 1 : 0)
    trackCol := BlendArgb(offCol, onCol, prog)

    GdipStart()
    gfx := 0
    DllCall("gdiplus\GdipCreateFromHDC", "Ptr", hdc, "Ptr*", &gfx)
    DllCall("gdiplus\GdipSetSmoothingMode", "Ptr", gfx, "Int", 4)
    if (state & 0x0010) && enabled {
        GdipFillPill(gfx, tx - 2, ty - 2, tw + 4, th + 4, BgrToArgb(GetWindowsAccentColorBGR(), 0x55))
    }
    GdipFillPill(gfx, tx, ty, tw, th, trackCol)
    knobD := th - 6
    knobX := Round((tx + 3) + ((tx + tw - knobD - 3) - (tx + 3)) * prog)
    GdipFillCircle(gfx, knobX, ty + 3, knobD, knobCol)
    DllCall("gdiplus\GdipDeleteGraphics", "Ptr", gfx)

; label
    hFont := DllCall("SendMessage", "Ptr", chkCtrl.Hwnd, "UInt", 0x0031, "Ptr", 0, "Ptr", 0, "Ptr")
    oldFont := hFont ? DllCall("SelectObject", "Ptr", hdc, "Ptr", hFont, "Ptr") : 0
    txtCol := RgbToBgr(MixRgb(ThemeDisabledRgb, ThemeTextRgb, enP))
    DllCall("SetBkMode", "Ptr", hdc, "Int", 1)
    DllCall("SetTextColor", "Ptr", hdc, "UInt", txtCol)
    textRc := Buffer(16, 0)
    NumPut("Int", l + tw + 10, "Int", t, "Int", r, "Int", b, textRc)
    DllCall("DrawTextW", "Ptr", hdc, "Str", chkCtrl.Text, "Int", -1, "Ptr", textRc.Ptr, "UInt", 0x8024)   ; LEFT|VCENTER|SINGLELINE|END_ELLIPSIS
    if oldFont {
        DllCall("SelectObject", "Ptr", hdc, "Ptr", oldFont)
    }
    BufferedPaintEnd(bp)
    return 0x00000004   ; CDRF_SKIPDEFAULT
}

; The main on / off switch of a tab: a full-width bar holding the switch, the title and the current state.
; It is still an ordinary checkbox, so .Value and Click work as before.
MasterSwitches() {
    static m := Map()
    return m
}

MakeMasterSwitch(chk, offText := "", onText := "", lineW := 0) {
    global UI_Dark_Mode
    if lineW {    ; [master-line] thin full-width divider under the header row
        chk.GetPos(&cx, &cy, , &ch)
    }
    MasterSwitches()[chk.Hwnd] := {on: onText, off: offText}
    chk.Redraw()
}

PaintMasterSwitch(chk, hdc, l, t, r, b, checked, enabled, words) {
    global UI_Dark_Mode, ThemeTextRgb, ThemeDisabledRgb, ThemeMutedRgb, ThemeBgRgb
    accentArgb := BgrToArgb(GetWindowsAccentColorBGR())
    prog := UiAnimTrack(chk.Hwnd, checked ? 1 : 0)
    h := b - t
    th := 18, tw := 32
    pad := Round(14 * A_ScreenDPI / 96)    ; same inset as the controls inside the section boxes
    tx := l + pad + 1, ty := t + (h - th) // 2
    GdipStart()
    gfx := 0
    DllCall("gdiplus\GdipCreateFromHDC", "Ptr", hdc, "Ptr*", &gfx)
    DllCall("gdiplus\GdipSetSmoothingMode", "Ptr", gfx, "Int", 4)
    GdipFillPill(gfx, tx, ty, tw, th, BlendArgb(UI_Dark_Mode ? 0xFF4A4A52 : 0xFFC4C7CE, enabled ? accentArgb : 0xFF77777F, prog))
    knobD := th - 6
    GdipFillCircle(gfx, Round(tx + 3 + (tw - knobD - 6) * prog), ty + 3, knobD, 0xFFFFFFFF)
    DllCall("gdiplus\GdipDeleteGraphics", "Ptr", gfx)

    hFont := DllCall("SendMessage", "Ptr", chk.Hwnd, "UInt", 0x0031, "Ptr", 0, "Ptr", 0, "Ptr")
    oldFont := hFont ? DllCall("SelectObject", "Ptr", hdc, "Ptr", hFont, "Ptr") : 0
    DllCall("SetBkMode", "Ptr", hdc, "Int", 1)
    rc := Buffer(16, 0)
    NumPut("Int", tx + tw + 9, "Int", t, "Int", r - pad, "Int", b, rc)
    DllCall("SetTextColor", "Ptr", hdc, "UInt", RgbToBgr(enabled ? ThemeTextRgb : ThemeDisabledRgb))
    DllCall("DrawTextW", "Ptr", hdc, "Str", chk.Text, "Int", -1, "Ptr", rc.Ptr, "UInt", 0x8024)    ; left
    note := checked ? words.on : words.off
    if (note != "") {    ; sits right after the title
        size := Buffer(8, 0)
        label := StrReplace(chk.Text, "&&", "&")
        DllCall("GetTextExtentPoint32W", "Ptr", hdc, "Str", label, "Int", StrLen(label), "Ptr", size)
        NumPut("Int", tx + tw + 9 + NumGet(size, 0, "Int") + pad, rc, 0)
        DllCall("SetTextColor", "Ptr", hdc, "UInt", RgbToBgr(ThemeMutedRgb))
        DllCall("DrawTextW", "Ptr", hdc, "Str", note, "Int", -1, "Ptr", rc.Ptr, "UInt", 0x24)
    }
    if oldFont {
        DllCall("SelectObject", "Ptr", hdc, "Ptr", oldFont)
    }
}

; Paints the SDR | HDR button as a two-segment pill: the active side is highlighted.
OnSdrHdrSwitchDraw(swCtrl, lParam) {
    global UI_Dark_Mode, ThemeTextRgb, ThemeDisabledRgb, HdrSwitchMap
    static nmh := (A_PtrSize = 8) ? 24 : 12
    stage := NumGet(lParam + nmh, 0, "UInt")
    if (stage != 0x00000001) {
        return 0
    }
    hdcOff := nmh + A_PtrSize
    rcOff  := hdcOff + A_PtrSize
    hdc    := NumGet(lParam, hdcOff, "Ptr")
    l := NumGet(lParam, rcOff, "Int")
    t := NumGet(lParam, rcOff + 4, "Int")
    r := NumGet(lParam, rcOff + 8, "Int")
    b := NumGet(lParam, rcOff + 12, "Int")

    info := HdrSwitchMap.Has(swCtrl.Hwnd) ? HdrSwitchMap[swCtrl.Hwnd] : ""
    supported := IsObject(info) ? info.supported : false
    isHdr     := IsObject(info) ? (info.supported && info.enabled) : false
    active    := IsObject(info) ? (info.supported && info.masterEnabled) : false
    clickable := DllCall("IsWindowEnabled", "Ptr", swCtrl.Hwnd, "Int") && active

    ; [flicker-fix] draw off-screen, copy once at the end
    bp := ""
    hdc := BufferedPaintBegin(hdc, l, t, r, b, &bp)
    if bp.mem {
        l := 0, t := 0, r := bp.w, b := bp.h
    }
    bgRc := Buffer(16, 0)
    NumPut("Int", l, "Int", t, "Int", r, "Int", b, bgRc)
    bgBrush := DllCall("CreateSolidBrush", "UInt", RgbToBgr(PaintBgRgb()), "Ptr")
    DllCall("FillRect", "Ptr", hdc, "Ptr", bgRc.Ptr, "Ptr", bgBrush)
    DllCall("DeleteObject", "Ptr", bgBrush)

    w := r - l
    h := b - t
    half := w // 2
    GdipStart()
    gfx := 0
    DllCall("gdiplus\GdipCreateFromHDC", "Ptr", hdc, "Ptr*", &gfx)
    DllCall("gdiplus\GdipSetSmoothingMode", "Ptr", gfx, "Int", 4)
    GdipFillPill(gfx, l, t, w, h, UI_Dark_Mode ? 0xFF2B2B30 : 0xFFE4E6EB)    ; flat track, no outline
    ; [anim] the thumb slides between SDR (0) and HDR (1) while its colour blends from grey to the accent
    prog := UiAnimTrack(swCtrl.Hwnd, isHdr ? 1 : 0, "", 260)
    thumbW := half - 2
    thumbX := Round(l + 2 + (w - 4 - thumbW) * prog)
    hot := IsObject(info) && clickable && (NumGet(lParam, rcOff + 16 + 2 * A_PtrSize, "UInt") & 0x40)    ; CDIS_HOT
    if (hot && info.hot && (info.hot = 2) != isHdr) {    ; light up the side under the mouse
        GdipFillPill(gfx, l + 2 + (info.hot - 1) * (w - 4 - thumbW), t + 2, thumbW, h - 4, UI_Dark_Mode ? 0x18FFFFFF : 0x12000000)
    }
    if supported {
        accent := GetWindowsAccentColorBGR()    ; BGR, same accent as the sliders
        accentArgb := 0xFF000000 | ((accent & 0xFF) << 16) | (accent & 0xFF00) | ((accent >> 16) & 0xFF)
        fill := clickable ? BlendArgb(0xFF3B73D9, accentArgb, prog) : (UI_Dark_Mode ? 0xFF3F3F46 : 0xFFC9CDD4)
        GdipFillPill(gfx, thumbX, t + 2, thumbW, h - 4, fill)
    }
    DllCall("gdiplus\GdipDeleteGraphics", "Ptr", gfx)

    hFont := DllCall("SendMessage", "Ptr", swCtrl.Hwnd, "UInt", 0x0031, "Ptr", 0, "Ptr", 0, "Ptr")
    oldFont := hFont ? DllCall("SelectObject", "Ptr", hdc, "Ptr", hFont, "Ptr") : 0
    DllCall("SetBkMode", "Ptr", hdc, "Int", 1)
    mutedCol := UI_Dark_Mode ? 0x9A9A9A : 0x6B6B6B
    for idx, label in ["SDR", "HDR"] {
        segActive := supported && ((idx = 2) = (prog > 0.5))
        DllCall("SetTextColor", "Ptr", hdc, "UInt", (segActive && clickable) ? 0xFFFFFF : mutedCol)
        rc := Buffer(16, 0)
        NumPut("Int", l + (idx - 1) * half, "Int", t, "Int", l + idx * half, "Int", b, rc)
        DllCall("DrawTextW", "Ptr", hdc, "Str", label, "Int", -1, "Ptr", rc.Ptr, "UInt", 0x25)   ; CENTER|VCENTER|SINGLELINE
    }
    if oldFont {
        DllCall("SelectObject", "Ptr", hdc, "Ptr", oldFont)
    }
    BufferedPaintEnd(bp)
    return 0x00000004
}

; [slider-box-fix] The custom slider paint already fills its whole area off-screen (OnSliderCustomDraw), so the system's own
; background erase is never needed. It used to run first, in the default light / grey brush, and flashed as a box behind the
; slider whenever it was dragged quickly. SliderSwallowErase turns that erase off; SliderRedrawNoErase repaints without it.
SliderSwallowErase(hwnd) {
    static cb := 0
    if !cb {
        cb := CallbackCreate(SliderEraseSubclassProc, "Fast", 6)
    }
    DllCall("comctl32\SetWindowSubclass", "Ptr", hwnd, "Ptr", cb, "UPtr", 0x534C44, "UPtr", cb)
}

SliderEraseSubclassProc(hwnd, msg, wParam, lParam, idSubclass, refData) {
    if (msg = 0x0082) {    ; WM_NCDESTROY: remove subclass before teardown
        DllCall("comctl32\RemoveWindowSubclass", "Ptr", hwnd, "Ptr", refData, "UPtr", idSubclass)
        return DllCall("comctl32\DefSubclassProc", "Ptr", hwnd, "UInt", msg, "UPtr", wParam, "Ptr", lParam, "Ptr")
    }
    if (msg = 0x0014) {    ; WM_ERASEBKGND: claim it is already done
        return 1
    }
    return DllCall("comctl32\DefSubclassProc", "Ptr", hwnd, "UInt", msg, "UPtr", wParam, "Ptr", lParam, "Ptr")
}

SliderRedrawNoErase(ctrl) {
    ; RDW_INVALIDATE | RDW_UPDATENOW, no RDW_ERASE
    DllCall("RedrawWindow", "Ptr", ctrl.Hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x0101)
}

OnSliderCustomDraw(sldCtrl, lParam) {
    global UI_Dark_Mode, ThemeTextRgb, ThemeDisabledRgb
    nmhdrSize := (A_PtrSize = 8) ? 24 : 12
    drawStage := NumGet(lParam + nmhdrSize, 0, "UInt")

    if (drawStage = 0x00000001) {
        ; [flicker-fix] draw channel + thumb together into one off-screen bitmap (was: background fill, then channel, then thumb, each visible)
        hdc0 := NumGet(lParam + nmhdrSize + A_PtrSize, 0, "Ptr")
        cliRc0 := Buffer(16, 0)
        DllCall("GetClientRect", "Ptr", sldCtrl.Hwnd, "Ptr", cliRc0.Ptr)
        bp := ""
        hdc := BufferedPaintBegin(hdc0, 0, 0, NumGet(cliRc0, 8, "Int"), NumGet(cliRc0, 12, "Int"), &bp)
        if !bp.mem {
            return 0x00000020    ; could not make a bitmap: fall back to the old per-part drawing
        }
        isEnabled := DllCall("IsWindowEnabled", "Ptr", sldCtrl.Hwnd, "Int")
        accentCol := MixRgb((UI_Dark_Mode ? 0x52525B : 0xB4B8C0), GetWindowsAccentColorBGR(), UiAnimTrack(sldCtrl.Hwnd, isEnabled ? 1 : 0, "en", 130))    ; fades between enabled and disabled
        bgBrush := DllCall("CreateSolidBrush", "UInt", RgbToBgr(PaintBgRgb()), "Ptr")
        DllCall("FillRect", "Ptr", hdc, "Ptr", cliRc0.Ptr, "Ptr", bgBrush)
        DllCall("DeleteObject", "Ptr", bgBrush)
        chRc := Buffer(16, 0)
        DllCall("SendMessage", "Ptr", sldCtrl.Hwnd, "UInt", 0x041A, "Ptr", 0, "Ptr", chRc.Ptr)
        cL := NumGet(chRc, 0, "Int")
        cR := NumGet(chRc, 8, "Int")
        midY := (NumGet(chRc, 4, "Int") + NumGet(chRc, 12, "Int")) // 2
        thRc := Buffer(16, 0)
        DllCall("SendMessage", "Ptr", sldCtrl.Hwnd, "UInt", 0x0419, "Ptr", 0, "Ptr", thRc.Ptr)
        thMidX := (NumGet(thRc, 0, "Int") + NumGet(thRc, 8, "Int")) // 2
        thMidY := (NumGet(thRc, 4, "Int") + NumGet(thRc, 12, "Int")) // 2
        tMidX := Max(cL, Min(cR, thMidX))
        trackBg := UI_Dark_Mode ? 0x3F3F46 : 0xD4D4D8
        DrawRoundedFillRect(hdc, cL, midY - 2, cR, midY + 2, 4, trackBg)
        if (tMidX > cL) {
            DrawRoundedFillRect(hdc, cL, midY - 2, tMidX, midY + 2, 4, accentCol)
        }
        outerBg := UI_Dark_Mode ? 0x2B2B30 : 0xFFFFFF
        outerBd := UI_Dark_Mode ? 0x52525B : 0xC4C7CE
        DrawRoundedRectWithBorder(hdc, thMidX - 7, thMidY - 7, thMidX + 7, thMidY + 7, 14, outerBg, outerBd)
        DrawRoundedFillRect(hdc, thMidX - 4, thMidY - 4, thMidX + 4, thMidY + 4, 8, accentCol)
        BufferedPaintEnd(bp)
        return 0x00000004
    }
    if (drawStage = 0x00010001) {
        hdc      := NumGet(lParam + nmhdrSize + A_PtrSize, 0, "Ptr")
        rcPtr    := lParam + nmhdrSize + A_PtrSize + A_PtrSize
        left     := NumGet(rcPtr, 0, "Int")
        top      := NumGet(rcPtr, 4, "Int")
        right    := NumGet(rcPtr, 8, "Int")
        bottom   := NumGet(rcPtr, 12, "Int")
        itemSpec := NumGet(lParam + nmhdrSize + A_PtrSize + A_PtrSize + 16, 0, "UPtr")

        isEnabled := DllCall("IsWindowEnabled", "Ptr", sldCtrl.Hwnd, "Int")
        accentCol := MixRgb((UI_Dark_Mode ? 0x52525B : 0xB4B8C0), GetWindowsAccentColorBGR(), UiAnimTrack(sldCtrl.Hwnd, isEnabled ? 1 : 0, "en", 130))    ; fades between enabled and disabled

        if (itemSpec = 3) {
            cliRc := Buffer(16, 0)
            DllCall("GetClientRect", "Ptr", sldCtrl.Hwnd, "Ptr", cliRc.Ptr)
            bgBrush := DllCall("CreateSolidBrush", "UInt", RgbToBgr(PaintBgRgb()), "Ptr")
            DllCall("FillRect", "Ptr", hdc, "Ptr", cliRc.Ptr, "Ptr", bgBrush)
            DllCall("DeleteObject", "Ptr", bgBrush)

            chRc := Buffer(16, 0)
            DllCall("SendMessage", "Ptr", sldCtrl.Hwnd, "UInt", 0x041A, "Ptr", 0, "Ptr", chRc.Ptr)
            cL := NumGet(chRc, 0, "Int")
            cR := NumGet(chRc, 8, "Int")
            midY := (top + bottom) // 2

            thRc := Buffer(16, 0)
            DllCall("SendMessage", "Ptr", sldCtrl.Hwnd, "UInt", 0x0419, "Ptr", 0, "Ptr", thRc.Ptr)
            tMidX := (NumGet(thRc, 0, "Int") + NumGet(thRc, 8, "Int")) // 2
            tMidX := Max(cL, Min(cR, tMidX))

            trackBg := UI_Dark_Mode ? 0x3F3F46 : 0xD4D4D8
            DrawRoundedFillRect(hdc, cL, midY - 2, cR, midY + 2, 4, trackBg)
            if (tMidX > cL) {
                DrawRoundedFillRect(hdc, cL, midY - 2, tMidX, midY + 2, 4, accentCol)
            }
            return 0x00000004
        }
        if (itemSpec = 2) {
            cx := (left + right) // 2
            cy := (top + bottom) // 2
            outerBg := UI_Dark_Mode ? 0x2B2B30 : 0xFFFFFF
            outerBd := UI_Dark_Mode ? 0x52525B : 0xC4C7CE
            DrawRoundedRectWithBorder(hdc, cx - 7, cy - 7, cx + 7, cy + 7, 14, outerBg, outerBd)
            DrawRoundedFillRect(hdc, cx - 4, cy - 4, cx + 4, cy + 4, 8, accentCol)
            return 0x00000004
        }
    }
    return 0
}

DrawRoundedFillRect(hdc, l, t, r, b, radius, fillCol) {
    hPen   := DllCall("CreatePen", "Int", 0, "Int", 1, "UInt", fillCol, "Ptr")
    hBrush := DllCall("CreateSolidBrush", "UInt", fillCol, "Ptr")
    oldP   := DllCall("SelectObject", "Ptr", hdc, "Ptr", hPen, "Ptr")
    oldB   := DllCall("SelectObject", "Ptr", hdc, "Ptr", hBrush, "Ptr")
    DllCall("RoundRect", "Ptr", hdc, "Int", l, "Int", t, "Int", r, "Int", b, "Int", radius, "Int", radius)
    DllCall("SelectObject", "Ptr", hdc, "Ptr", oldP)
    DllCall("SelectObject", "Ptr", hdc, "Ptr", oldB)
    DllCall("DeleteObject", "Ptr", hPen)
    DllCall("DeleteObject", "Ptr", hBrush)
}

DrawRoundedRectWithBorder(hdc, l, t, r, b, radius, fillCol, borderCol) {
    hPen   := DllCall("CreatePen", "Int", 0, "Int", 1, "UInt", borderCol, "Ptr")
    hBrush := DllCall("CreateSolidBrush", "UInt", fillCol, "Ptr")
    oldP   := DllCall("SelectObject", "Ptr", hdc, "Ptr", hPen, "Ptr")
    oldB   := DllCall("SelectObject", "Ptr", hdc, "Ptr", hBrush, "Ptr")
    DllCall("RoundRect", "Ptr", hdc, "Int", l, "Int", t, "Int", r, "Int", b, "Int", radius, "Int", radius)
    DllCall("SelectObject", "Ptr", hdc, "Ptr", oldP)
    DllCall("SelectObject", "Ptr", hdc, "Ptr", oldB)
    DllCall("DeleteObject", "Ptr", hPen)
    DllCall("DeleteObject", "Ptr", hBrush)
}

; [tab-aa] Rounded rectangle with a smooth (anti-aliased) edge, drawn with GDI+. Same box rules as GDI's RoundRect (right and bottom edges
; exclusive, 1 px outline inside the box), so it can replace DrawRoundedRectWithBorder without moving anything. fillBgr / borderBgr are BGR.
DrawRoundedRectAA(hdc, l, t, r, b, diameter, fillBgr, borderBgr) {
    w := r - l - 1
    h := b - t - 1
    if (w < 2 || h < 2) {
        return
    }
    GdipStart()
    gfx := 0
    if (DllCall("gdiplus\GdipCreateFromHDC", "Ptr", hdc, "Ptr*", &gfx, "Int") != 0 || !gfx) {
        DrawRoundedRectWithBorder(hdc, l, t, r, b, diameter, fillBgr, borderBgr)    ; GDI+ unavailable: old (jagged) drawing
        return
    }
    DllCall("gdiplus\GdipSetSmoothingMode", "Ptr", gfx, "Int", 4)    ; AntiAlias
    d := Min(diameter, w, h)
    x := l + 0.5
    y := t + 0.5
    path := 0
    DllCall("gdiplus\GdipCreatePath", "Int", 0, "Ptr*", &path)
    DllCall("gdiplus\GdipAddPathArc", "Ptr", path, "Float", x, "Float", y, "Float", d, "Float", d, "Float", 180, "Float", 90)
    DllCall("gdiplus\GdipAddPathArc", "Ptr", path, "Float", x + w - d, "Float", y, "Float", d, "Float", d, "Float", 270, "Float", 90)
    DllCall("gdiplus\GdipAddPathArc", "Ptr", path, "Float", x + w - d, "Float", y + h - d, "Float", d, "Float", d, "Float", 0, "Float", 90)
    DllCall("gdiplus\GdipAddPathArc", "Ptr", path, "Float", x, "Float", y + h - d, "Float", d, "Float", d, "Float", 90, "Float", 90)
    DllCall("gdiplus\GdipClosePathFigure", "Ptr", path)
    br := 0
    DllCall("gdiplus\GdipCreateSolidFill", "UInt", BgrToArgb(fillBgr), "Ptr*", &br)
    DllCall("gdiplus\GdipFillPath", "Ptr", gfx, "Ptr", br, "Ptr", path)
    DllCall("gdiplus\GdipDeleteBrush", "Ptr", br)
    pen := 0
    DllCall("gdiplus\GdipCreatePen1", "UInt", BgrToArgb(borderBgr), "Float", 1, "Int", 2, "Ptr*", &pen)    ; width 1, UnitPixel
    DllCall("gdiplus\GdipDrawPath", "Ptr", gfx, "Ptr", pen, "Ptr", path)
    DllCall("gdiplus\GdipDeletePen", "Ptr", pen)
    DllCall("gdiplus\GdipDeletePath", "Ptr", path)
    DllCall("gdiplus\GdipDeleteGraphics", "Ptr", gfx)
}

OnTabDrawItem(wParam, lParam, msg, hwnd) {
         global SettingsTabsCtrl, SectionBoxTitles, UI_Dark_Mode, ThemeBgRgb, ThemeSurfaceRgb, ThemeTextRgb, ThemeBorderRgb, ThemeAccentRgb
    ctype := NumGet(lParam, 0, "UInt")               ; 101 = tab item, 5 = static
    if (ctype != 101 && ctype != 5) {
        return
    }
    o := (A_PtrSize = 8) ? 24 : 20
    hwndItem := NumGet(lParam, o, "Ptr")
    hdc := NumGet(lParam, o + A_PtrSize, "Ptr")
    rc  := lParam + o + 2 * A_PtrSize
    l := NumGet(rc, 0, "Int"), t := NumGet(rc, 4, "Int"), r := NumGet(rc, 8, "Int"), b := NumGet(rc, 12, "Int")

    ; ---------- rounded section box ----------
    if (ctype = 5) {
        if !SectionBoxTitles.Has(hwndItem) {
            return
        }
        title := StrReplace(SectionBoxTitles[hwndItem], "&&", "&")
        hFont := SendMessage(0x31, 0, 0, hwndItem)
        oldF := hFont ? DllCall("SelectObject", "Ptr", hdc, "Ptr", hFont, "Ptr") : 0
        trc := Buffer(16, 0)
        DllCall("DrawTextW", "Ptr", hdc, "Str", title, "Int", -1, "Ptr", trc.Ptr, "UInt", 0x800 | 0x400 | 0x20)
        tw := NumGet(trc, 8, "Int"), th := NumGet(trc, 12, "Int")
                borderCol := ThemeBorderRgb
        saved := DllCall("SaveDC", "Ptr", hdc)
        DllCall("ExcludeClipRect", "Ptr", hdc, "Int", l + 10, "Int", t, "Int", l + 18 + tw, "Int", t + th + 2)
        hPen := DllCall("CreatePen", "Int", 0, "Int", 1, "UInt", RgbToBgr(borderCol), "Ptr")
        DllCall("SelectObject", "Ptr", hdc, "Ptr", hPen)
        DllCall("SelectObject", "Ptr", hdc, "Ptr", DllCall("GetStockObject", "Int", 5, "Ptr"))   ; NULL_BRUSH
        DllCall("RoundRect", "Ptr", hdc, "Int", l, "Int", t + th // 2, "Int", r - 1, "Int", b - 1, "Int", 12, "Int", 12)
        DllCall("RestoreDC", "Ptr", hdc, "Int", saved)
        DllCall("DeleteObject", "Ptr", hPen)
        DllCall("SetBkMode", "Ptr", hdc, "Int", 1)
                DllCall("SetTextColor", "Ptr", hdc, "UInt", RgbToBgr(UI_Modern_Look ? MixRgb(ThemeTextRgb, ThemeAccentRgb, 0.40) : ThemeTextRgb))    ; accent-tinted headings
        NumPut("Int", l + 14, trc, 0), NumPut("Int", t, trc, 4), NumPut("Int", r, trc, 8), NumPut("Int", t + th, trc, 12)
        DllCall("DrawTextW", "Ptr", hdc, "Str", title, "Int", -1, "Ptr", trc.Ptr, "UInt", 0x800 | 0x20)
        if oldF {
            DllCall("SelectObject", "Ptr", hdc, "Ptr", oldF)
        }
        return 1
    }

    ; ---------- rounded pill tab ----------
    if !IsObject(SettingsTabsCtrl) {
        return
    }
    try {
        if (hwndItem != SettingsTabsCtrl.Hwnd) {
            return
        }
    } catch {
        return
    }
    itemId := NumGet(lParam, 8, "UInt")
    state  := NumGet(lParam, 16, "UInt")
    tciOff := (A_PtrSize = 8) ? 16 : 12
    tci := Buffer((A_PtrSize = 8) ? 40 : 28, 0)
    txt := Buffer(512, 0)
    NumPut("UInt", 1, tci, 0)
    NumPut("Ptr", txt.Ptr, tci, tciOff)
    NumPut("Int", 256, tci, tciOff + A_PtrSize)
    SendMessage(0x133C, itemId, tci.Ptr, hwndItem)
    label := StrGet(txt, "UTF-16")

    ; [flicker-fix] draw the tab off-screen and copy it once; hover progress (0..1) comes from the hover animation
    tabProg := TabHoverState().prog.Get(itemId + 1, 0)
    hov := tabProg    ; [hover-smooth] the easing is done in TabHoverFrame
    bp := ""
    ox := l - 2, oy := t - 2
    hdc := BufferedPaintBegin(hdc, ox, oy, r + 2, b + 2, &bp)
    if bp.mem {
        l -= ox, t -= oy, r -= ox, b -= oy
    }
    pill := TabPillState()
    ; [tab-fade] how lit this tab's pill is (0 = plain, 1 = selected). While the fade runs, the old tab dims and the new one lights up.
    wLit := pill.anim ? pill.wcur.Get(itemId + 1, 0) : ((state & 1) ? 1.0 : 0.0)
    bg := DllCall("CreateSolidBrush", "UInt", RgbToBgr(PaintBgRgb()), "Ptr")
    fillRc := Buffer(16, 0)
    NumPut("Int", l - 2, fillRc, 0), NumPut("Int", t - 2, fillRc, 4), NumPut("Int", r + 2, fillRc, 8), NumPut("Int", b + 2, fillRc, 12)
    DllCall("FillRect", "Ptr", hdc, "Ptr", fillRc.Ptr, "Ptr", bg)
    DllCall("DeleteObject", "Ptr", bg)

    selFill   := MixRgb(ThemeSurfaceRgb, ThemeAccentRgb, UI_Modern_Look ? 0.90 : (UI_Dark_Mode ? 0.65 : 0.80))
    selBorder := MixRgb(ThemeSurfaceRgb, ThemeAccentRgb, 0.92)
    unFill    := hov > 0 ? MixRgb(ThemeSurfaceRgb, ThemeAccentRgb, 0.24 * hov) : ThemeSurfaceRgb
    unBorder  := MixRgb(ThemeBgRgb, UI_Dark_Mode ? 0xFFFFFF : 0x000000, 0.16)
    fillCol   := (wLit >= 1) ? selFill : ((wLit <= 0) ? unFill : MixRgb(unFill, selFill, wLit))
    borderCol := (wLit >= 1) ? selBorder : ((wLit <= 0) ? unBorder : MixRgb(unBorder, selBorder, wLit))
    if UI_Soft_Look {
        borderCol := fillCol    ; no outline around the pill
    }
    ; [tab-aa] The pill is drawn anti-aliased exactly INSIDE the box the tab's clip region leaves visible (region = l+2, t+2, r-2, b-2),
    ; so the region's hard edge never cuts it and Windows' separator line (the column at r-2) stays cropped away. Hover only changes colour.
    ; [tab-crossfade] The whole pill stays put and only its colour fades: the old tab dims while the new one lights up.
    DrawRoundedRectAA(hdc, l + 2, t + 2, r - 2, b - 2, 14, RgbToBgr(fillCol), RgbToBgr(borderCol))

    ; smaller font so long names fit
    hFont := SendMessage(0x31, 0, 0, hwndItem)
    small := 0
    static smallKey := 0, smallFont := 0    ; [tab-anim] the 84% font is built once per tab font, not on every frame of every tab
    if hFont {
        if (hFont != smallKey || !smallFont) {
            if smallFont {
                DllCall("DeleteObject", "Ptr", smallFont)
                smallFont := 0
            }
            lf := Buffer(92, 0)
            if DllCall("GetObject", "Ptr", hFont, "Int", 92, "Ptr", lf.Ptr) {
                NumPut("Int", Round(NumGet(lf, 0, "Int") * 0.84), lf, 0)
                smallFont := DllCall("CreateFontIndirectW", "Ptr", lf.Ptr, "Ptr")
            }
            smallKey := hFont
        }
        small := smallFont
    }
    oldF := DllCall("SelectObject", "Ptr", hdc, "Ptr", small ? small : hFont, "Ptr")
    DllCall("SetBkMode", "Ptr", hdc, "Int", 1)

    fillLum := (((selFill >> 16) & 0xFF) * 299 + ((selFill >> 8) & 0xFF) * 587 + (selFill & 0xFF) * 114) / 1000
    tabTxtCol := MixRgb(UI_Dark_Mode ? 0xD8D8D8 : 0x202020, (fillLum < 145) ? 0xFFFFFF : 0x111111, Max(0, Min(1, wLit)))    ; text fades too
    DllCall("SetTextColor", "Ptr", hdc, "UInt", RgbToBgr(tabTxtCol))

    txtRc := Buffer(16, 0)
    NumPut("Int", l + 2, txtRc, 0), NumPut("Int", t, txtRc, 4), NumPut("Int", r - 2, txtRc, 8), NumPut("Int", b, txtRc, 12)
    DllCall("DrawTextW", "Ptr", hdc, "Str", label, "Int", -1, "Ptr", txtRc.Ptr, "UInt", 0x8825)
    DllCall("SelectObject", "Ptr", hdc, "Ptr", oldF)
    BufferedPaintEnd(bp)
    return 1
}

OnLvCustomDraw(lvCtrl, lParam) {
    global trayDraftRef, UI_Dark_Mode
    nmhdrSize := (A_PtrSize = 8) ? 24 : 12
    drawStage := NumGet(lParam + nmhdrSize, 0, "UInt")

    if (drawStage = 0x00000001) {
        return 0x00000020
    }
    if (drawStage = 0x00010001) {
        itemSpecOff := (A_PtrSize = 8) ? 56 : 36
        clrTextOff := (A_PtrSize = 8) ? 80 : 48
        rowIdx := NumGet(lParam + itemSpecOff, 0, "UPtr") + 1
        if (rowIdx >= 1 && rowIdx <= trayDraftRef.Length) {
            isEnabled := trayDraftRef[rowIdx].enabled
            if !isEnabled {
                NumPut("UInt", RgbToBgr(UI_Dark_Mode ? 0x7A7A80 : 0x8C8C94), lParam + clrTextOff, 0)
            } else {
                NumPut("UInt", UI_Dark_Mode ? 0xFFFFFF : 0x000000, lParam + clrTextOff, 0)
            }
        }
        return 0x00000002
    }
    return 0
}

OnCtlColor(wParam, lParam, msg, hwnd) {
    global UI_Dark_Mode, ThemeTextRgb, ThemeDisabledRgb, SettingsGui, StatsPromptGui, RefreshPromptGui, HdrSwitchMap, CareUiRefs
    global themeBgBrush, themeSurfaceBrush, SectionTitleHwnds, ThemeAccentRgb, SettingsHintCtrl, LiveCountdownRedMap, LiveMutedMap, LiveFadeMap, UiTextColorMap

    isOurWindow := false
    if (IsObject(SettingsGui) && hwnd = SettingsGui.Hwnd) {
        isOurWindow := true
    } else if (IsObject(StatsPromptGui) && hwnd = StatsPromptGui.gui.Hwnd) {
        isOurWindow := true
    } else if (IsObject(NeverDim.Dlg) && hwnd = NeverDim.Dlg.Hwnd) {
        isOurWindow := true
    }
    if !isOurWindow {
        ; [popup-colors] the zone editor popups: their boxes (greyed ones too) follow the theme instead of Windows' white
        if !DllCall("GetPropW", "Ptr", hwnd, "Str", "OENoBackdrop", "Ptr") {
            return
        }
        cls := ""
        try cls := WinGetClass("ahk_id " lParam)
        isBox := (msg = 0x0133 || msg = 0x0134 || cls = "Edit")
        rgb := isBox ? ThemeSurfaceRgb : ThemeBgRgb
        DllCall("SetTextColor", "Ptr", wParam, "UInt", RgbToBgr(DllCall("IsWindowEnabled", "Ptr", lParam) ? ThemeTextRgb : ThemeDisabledRgb))
        DllCall("SetBkColor", "Ptr", wParam, "UInt", RgbToBgr(rgb))
        DllCall("SetDCBrushColor", "Ptr", wParam, "UInt", RgbToBgr(rgb))
        return DllCall("GetStockObject", "Int", 18, "Ptr")    ; DC_BRUSH
    }

    hdc := wParam
    ; windows built elsewhere (e.g. Never Dim) get their boxes styled on first paint
    if !DllCall("GetPropW", "Ptr", hwnd, "Str", "OEBoxQueued", "Ptr") {
        DllCall("SetPropW", "Ptr", hwnd, "Str", "OEBoxQueued", "Ptr", 1)
        SetTimer(SkinWindow.Bind(hwnd), -60)
    }

    isRedAlertText := false
    if lParam {
        if (CareUiRefs.Has("secBang") && IsObject(CareUiRefs["secBang"]) && lParam = CareUiRefs["secBang"].Hwnd) {
            isRedAlertText := true
        } else if (CareUiRefs.Has("btnBang") && IsObject(CareUiRefs["btnBang"]) && lParam = CareUiRefs["btnBang"].Hwnd) {
            isRedAlertText := true
        } else if (LiveCountdownRedMap.Has(lParam) && LiveCountdownRedMap[lParam]) {    ; Live Status countdown at 3 s or less
            isRedAlertText := true
        }
    }

    isCtrlEnabled := lParam ? (DllCall("IsWindowEnabled", "Ptr", lParam, "Int") && !UiSoftDisabled(lParam)) : true

       textColor := isRedAlertText ? RgbToBgr(EnsureContrast(0xFF3B30, ThemeBgRgb, 3.0)) : RgbToBgr(MixRgb(ThemeDisabledRgb, ThemeTextRgb, lParam ? UiAnimTrack(lParam, isCtrlEnabled ? 1 : 0, "en", 130) : 1))
    if (lParam && LiveMutedMap.Has(lParam)) {    ; [live-grid] Live Status labels ("Now", "State", ...) in the muted colour
        textColor := RgbToBgr(ThemeMutedRgb)
    }
    if (lParam && LiveFadeMap.Has(lParam)) {    ; [live-fade] new Live Status text easing in from the background colour
        textColor := RgbToBgr(MixRgb(PaintBgRgb(), (LiveMutedMap.Has(lParam) ? ThemeMutedRgb : ThemeTextRgb), LiveFadeMap[lParam]))
    }
    if (UI_Modern_Look && lParam && isCtrlEnabled && SectionTitleHwnds.Has(lParam)) {
        textColor := RgbToBgr(MixRgb(ThemeTextRgb, ThemeAccentRgb, 0.45))    ; accent-tinted section heading
    }
   if (lParam && IsObject(SettingsHintCtrl) && lParam = SettingsHintCtrl.Hwnd) {    ; [anim] status line cross-fade
        textColor := RgbToBgr(MixRgb(ThemeBgRgb, ThemeTextRgb, BannerFadeState().prog))
    }
    global SettingsUnsavedCtrl
    if (lParam && IsObject(SettingsUnsavedCtrl) && lParam = SettingsUnsavedCtrl.Hwnd) {    ; [anim] unsaved changes fade
        textColor := RgbToBgr(MixRgb(PaintBgRgb(lParam), ThemeMutedRgb, UnsavedFadeState().prog))
    }
    if (lParam && isCtrlEnabled && IsObject(UiTextColorMap) && UiTextColorMap.Has(lParam)) {    ; per-label accent colour (Stats tab values)
        textColor := RgbToBgr(UiTextColorMap[lParam])
    }
    DllCall("SetTextColor", "Ptr", hdc, "UInt", textColor)
  if (msg = 0x0133 || msg = 0x0134) {
        surfRgb := (ThemeSurfaceRgb = 0x000000) ? 0x121212 : ThemeSurfaceRgb
        DllCall("SetBkColor", "Ptr", hdc, "UInt", RgbToBgr(surfRgb))
        DllCall("SetBkMode", "Ptr", hdc, "Int", 2)
        return (ThemeSurfaceRgb = 0x000000) ? DllCall("GetStockObject", "Int", 3, "Ptr") : themeSurfaceBrush    ; DKGRAY_BRUSH fallback prevents DWM alpha=0 punch-through on pure black
    }
    DllCall("SetBkColor", "Ptr", hdc, "UInt", RgbToBgr(PaintBgRgb()))
    DllCall("SetBkMode", "Ptr", hdc, "Int", 1)
    return themeBgBrush
}

; ------------------------------------------------------------------------------
; Adaptive boxes: buttons, dropdowns, spin arrows and edit borders use a shade of the theme background
; (lighter on dark themes, darker on light themes). Colours are read at paint time, so they follow theme changes.
; ------------------------------------------------------------------------------
BoxColor(amount) {
    global ThemeBgRgb, UI_Dark_Mode
    return MixRgb(ThemeBgRgb, UI_Dark_Mode ? 0xFFFFFF : 0x000000, amount)
}

SkinWindow(hwnd) {
    child := DllCall("GetWindow", "Ptr", hwnd, "UInt", 5, "Ptr")        ; GW_CHILD
    while child {
        SkinControl(child)
        SkinWindow(child)
        child := DllCall("GetWindow", "Ptr", child, "UInt", 2, "Ptr")   ; GW_HWNDNEXT
    }
}

BoxSubclassCb() {
    static cb := CallbackCreate(BoxSubclassProc, , 6)
    return cb
}

SkinControl(hwnd) {
    global HdrSwitchMap
    if DllCall("GetPropW", "Ptr", hwnd, "Str", "OEBoxSkin", "Ptr") {
        return
    }
    cls := Buffer(128, 0)
    DllCall("GetClassNameW", "Ptr", hwnd, "Ptr", cls, "Int", 64)
    name := StrLower(StrGet(cls, "UTF-16"))
    style := DllCall("GetWindowLongW", "Ptr", hwnd, "Int", -16, "Int")
    if (name = "button") {
        if ((style & 0xF) > 1 || HdrSwitchMap.Has(hwnd) || (MonSw().pic && hwnd = MonSw().pic.Hwnd)) {    ; only normal push buttons
            return
        }
        ctrl := ""
        try ctrl := GuiCtrlFromHwnd(hwnd)
        if !IsObject(ctrl) {
            return
        }
        ctrl.OnNotify(-12, OnPushButtonDraw)
    } else if (name = "combobox" || name = "msctls_updown32" || name = "edit" || name = "listbox"
        || name = "syslistview32" || name = "msctls_hotkey32") {
        if (name = "combobox" && (style & 0x3) < 2) {
            return
        }
        if (name = "edit" || name = "listbox") {
            exStyle := DllCall("GetWindowLongW", "Ptr", hwnd, "Int", -20, "Int")
            if !((style & 0x00800000) || (exStyle & 0x200)) {    ; borderless edits stay as they are
                return
            }
        }
        kind := (name = "combobox") ? 1 : (name = "msctls_updown32") ? 2 : (name = "syslistview32") ? 4
            : (name = "msctls_hotkey32") ? 5 : 3
        if (kind = 2) {    ; [spin-clip] the arrows sit on top of their number box: stop the box painting over them
            if (buddy := SendMessage(0x046A, 0, 0, hwnd)) {    ; UDM_GETBUDDY
                st := DllCall("GetWindowLongW", "Ptr", buddy, "Int", -16, "Int")
                DllCall("SetWindowLongW", "Ptr", buddy, "Int", -16, "Int", st | 0x04000000)    ; WS_CLIPSIBLINGS
                DllCall("SetWindowPos", "Ptr", hwnd, "Ptr", 0, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x13)    ; arrows to the top
            }
        }
        if (kind = 2) {    ; turn off native spin-button theme so Windows does not flash its own hover arrows
            DllCall("uxtheme\SetWindowTheme", "Ptr", hwnd, "Str", "", "Ptr", 0)
        }
        if (kind = 4) {    ; the white system grid lines cannot be recoloured, so they are switched off
            SendMessage(0x1036, 0x0001, 0, hwnd)    ; LVM_SETEXTENDEDLISTVIEWSTYLE, LVS_EX_GRIDLINES off
        }
        DllCall("comctl32\SetWindowSubclass", "Ptr", hwnd, "Ptr", BoxSubclassCb(), "UPtr", 0x424F58, "UPtr", kind)
        if (kind = 3 || kind = 4) {
            ScrollOverlayEnsure(hwnd)
        }
    } else {
        return
    }
    DllCall("SetPropW", "Ptr", hwnd, "Str", "OEBoxSkin", "Ptr", 1)
    DllCall("RedrawWindow", "Ptr", hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x0401)    ; INVALIDATE | FRAME
}
OnPushButtonDraw(btnCtrl, lParam) {
    global ThemeBgRgb, ThemeTextRgb, ThemeDisabledRgb, ThemeAccentRgb, ThemeBackdropActive, HdrSwitchMap
    if HdrSwitchMap.Has(btnCtrl.Hwnd) {    ; the SDR | HDR switch paints itself
        return ""
    }
    static nmh := (A_PtrSize = 8) ? 24 : 12
    if (NumGet(lParam + nmh, 0, "UInt") != 0x00000001) {    ; CDDS_PREPAINT
        return 0
    }
    if !DllCall("IsWindowVisible", "Ptr", btnCtrl.Hwnd, "Int") {
        return 0
    }
    hdcOff := nmh + A_PtrSize
    rcOff  := hdcOff + A_PtrSize
    hdc := NumGet(lParam, hdcOff, "Ptr")
    l := NumGet(lParam, rcOff, "Int"), t := NumGet(lParam, rcOff + 4, "Int")
    r := NumGet(lParam, rcOff + 8, "Int"), b := NumGet(lParam, rcOff + 12, "Int")
    state := NumGet(lParam, rcOff + 16 + A_PtrSize, "UInt")
    enabled := DllCall("IsWindowEnabled", "Ptr", btnCtrl.Hwnd, "Int")

    bp := ""
    hdc := BufferedPaintBegin(hdc, l, t, r, b, &bp)
    if bp.mem {
        l := 0, t := 0, r := bp.w, b := bp.h
    }
    DrawRoundedFillRect(hdc, l, t, r + 1, b + 1, 0, RgbToBgr(PaintBgRgb(btnCtrl.Hwnd)))
    enP := UiAnimTrack(btnCtrl.Hwnd, enabled ? 1 : 0, "en", 130)    ; [fade] enabled <-> disabled blends instead of snapping
    ; [glass-buttons] With a working backdrop PaintBgRgb is black, which the glass shows through, so a dim colour mixed
    ; from black reads as a light tint over the material. Normal themes mix the same amounts from the window background.
    glass := PaintBgRgb(btnCtrl.Hwnd) = 0x000000 && ThemeBackdropActive
    primary := InStr(btnCtrl.Text, "Save") && InStr(btnCtrl.Text, "Close")    ; the one solid button
    press := (state & 0x0001), hover := (state & 0x0040)
    amount := 0.07 + ((press ? 0.24 : hover ? 0.18 : 0.12) - 0.07) * enP
    fill := glass ? MixRgb(0x000000, 0xFFFFFF, amount) : BoxColor(amount)
    border := glass ? MixRgb(0x000000, 0xFFFFFF, 0.16 + 0.16 * enP) : BoxColor(0.18 + 0.12 * enP)
    textRgb := ThemeTextRgb
    if (primary && enabled) {
        fill := press ? MixRgb(ThemeAccentRgb, 0x000000, 0.18) : hover ? MixRgb(ThemeAccentRgb, 0xFFFFFF, 0.10) : ThemeAccentRgb
        border := fill
        ; white or near-black text, whichever is easier to read on this accent colour
        lum := 0.299 * (ThemeAccentRgb >> 16 & 255) + 0.587 * (ThemeAccentRgb >> 8 & 255) + 0.114 * (ThemeAccentRgb & 255)
        textRgb := lum > 150 ? 0x101010 : 0xFFFFFF
    }
    if (enabled && (state & 0x0010)) {    ; keyboard focus ring
        border := primary ? MixRgb(ThemeAccentRgb, 0xFFFFFF, 0.45) : ThemeAccentRgb
    }
    DrawRoundedRectWithBorder(hdc, l + 1, t + 1, r - 1, b - 1, 8, RgbToBgr(fill), RgbToBgr(border))

    hFont := SendMessage(0x31, 0, 0, btnCtrl.Hwnd)
    oldFont := hFont ? DllCall("SelectObject", "Ptr", hdc, "Ptr", hFont, "Ptr") : 0
    DllCall("SetBkMode", "Ptr", hdc, "Int", 1)
    DllCall("SetTextColor", "Ptr", hdc, "UInt", RgbToBgr(MixRgb(ThemeDisabledRgb, textRgb, enP)))
    rc := Buffer(16, 0)
    NumPut("Int", l + 4, "Int", t, "Int", r - 4, "Int", b, rc)
    DllCall("DrawTextW", "Ptr", hdc, "Str", btnCtrl.Text, "Int", -1, "Ptr", rc, "UInt", 0x8025)    ; CENTER|VCENTER|SINGLELINE|END_ELLIPSIS
    if oldFont {
        DllCall("SelectObject", "Ptr", hdc, "Ptr", oldFont)
    }
    BufferedPaintEnd(bp)
    return 0x00000004    ; CDRF_SKIPDEFAULT
}

BoxSubclassProc(hwnd, msg, wParam, lParam, idSubclass, kind) {
    static inPaint := Map()
    hasMap := false
    try hasMap := IsSet(inPaint) && IsObject(inPaint)
    if !hasMap {
        ; The script is exiting / reloading: AutoHotkey frees every function static (this one, the scroll-bar maps, the callback
        ; pointers ...) BEFORE it destroys the windows, and each box still sends messages here while it is destroyed. Reading any
        ; static now throws "This static variable has not been assigned a value" (one error per message = the error flood and the
        ; slow reload). Nothing may be painted any more, so just hand the message on.
        return DllCall("comctl32\DefSubclassProc", "Ptr", hwnd, "UInt", msg, "UPtr", wParam, "Ptr", lParam, "Ptr")
    }
    if (msg = 0x0082) {    ; WM_NCDESTROY
        if inPaint.Has(hwnd) {
            inPaint.Delete(hwnd)
        }
        DllCall("RemovePropW", "Ptr", hwnd, "Str", "OEBoxSkin", "Ptr")
        ScrollOverlayRemove(hwnd)
        result := DllCall("comctl32\DefSubclassProc", "Ptr", hwnd, "UInt", msg, "UPtr", wParam, "Ptr", lParam, "Ptr")
        DllCall("comctl32\RemoveWindowSubclass", "Ptr", hwnd, "Ptr", BoxSubclassCb(), "UPtr", 0x424F58)
        return result
    }
    if (kind = 1 || kind = 2 || kind = 5) {
        if (msg = 0x0014) {    ; WM_ERASEBKGND
            return 1
        }
        if (msg = 0x000F) {    ; WM_PAINT
            ps := Buffer(80, 0)
            hdc := DllCall("BeginPaint", "Ptr", hwnd, "Ptr", ps, "Ptr")
            if (!inPaint.Has(hwnd) && DllCall("IsWindowVisible", "Ptr", hwnd, "Int")) {
                inPaint[hwnd] := true
                try {
                    PaintBox(hwnd, hdc, kind)
                } finally {
                    try inPaint.Delete(hwnd)
                }
            }
            DllCall("EndPaint", "Ptr", hwnd, "Ptr", ps)
            return 0
        }
    }
    if (kind = 4 && msg = 0x004E) {    ; WM_NOTIFY from the column header inside a table
        drawn := ""
        try drawn := DrawListHeader(hwnd, lParam)
        if (drawn != "") {
            return drawn
        }
    }
    if (msg = 0x0085 && kind >= 3) {    ; WM_NCPAINT: draw only our border so Windows does not flash its own underneath
        if (!inPaint.Has(hwnd) && DllCall("IsWindowVisible", "Ptr", hwnd, "Int")) {
            inPaint[hwnd] := true
            try PaintEditBorder(hwnd, kind)
            if UnifiedScrollbarsOn() {
                try PaintUnifiedScrollBars(hwnd)    ; [scrollbar-unified] one look for every box
            } else {
                try PaintNativeScrollBars(hwnd)    ; [scrollbar-fix] this handler used to swallow the whole non-client paint, so the scroll bars stayed blank until hovered
            }
            inPaint.Delete(hwnd)
        }
        return 0
    }
    ; [scrollbar-wheel] Windows draws its own classic scroll bar the instant the box scrolls (inside the wheel handling itself), which
    ; showed for a moment on top of ours. For a wheel tick the box is told not to draw while it scrolls, then it is redrawn once, so
    ; the classic bar is never painted at all. try / finally guarantees drawing is always switched back on.
    ; [scrollbar-drag] Dragging the thumb, clicking the track or holding an arrow runs a Windows loop that draws the CLASSIC bar by
    ; itself and does not return until the mouse is released, so nothing of ours ran meanwhile and the old look stayed on screen. A
    ; window timer (delivered inside that loop) paints ours over it every 15 ms until the loop ends.
    if (msg = 0x0113 && wParam = 0x4F44 && (kind = 3 || kind = 4)) {    ; WM_TIMER of the drag guard
        try PaintUnifiedScrollBars(hwnd)
        return 0
    }
    dragGuard := false
    if (msg = 0x00A1 && wParam = 7 && (kind = 3 || kind = 4) && UnifiedScrollbarsOn()) {    ; WM_NCLBUTTONDOWN on HTVSCROLL
        dragGuard := true
        DllCall("SetTimer", "Ptr", hwnd, "UPtr", 0x4F44, "UInt", 15, "Ptr", 0)
    }
    wheelHold := false
    if (msg = 0x020A && (kind = 3 || kind = 4) && UnifiedScrollbarsOn()
        && (DllCall("GetWindowLongW", "Ptr", hwnd, "Int", -16, "Int") & 0x200000) && DllCall("IsWindowVisible", "Ptr", hwnd, "Int")) {
        wheelHold := true
        DllCall("SendMessageW", "Ptr", hwnd, "UInt", 0x000B, "UPtr", 0, "Ptr", 0, "Ptr")    ; WM_SETREDRAW off
    }
    result := 0
    try {
        result := DllCall("comctl32\DefSubclassProc", "Ptr", hwnd, "UInt", msg, "UPtr", wParam, "Ptr", lParam, "Ptr")
    } finally {
        if dragGuard {
            DllCall("KillTimer", "Ptr", hwnd, "UPtr", 0x4F44)
            try PaintUnifiedScrollBars(hwnd)
            ScrollbarRepaintLater(hwnd)
        }
        if wheelHold {
            DllCall("SendMessageW", "Ptr", hwnd, "UInt", 0x000B, "UPtr", 1, "Ptr", 0, "Ptr")    ; WM_SETREDRAW on
            DllCall("RedrawWindow", "Ptr", hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x0501)    ; INVALIDATE | FRAME | UPDATENOW
        }
    }
    if (kind = 3 && (msg = 0x0007 || msg = 0x0008) && FieldStyleUnified()) {    ; focus changed: redraw the frame (accent ring) and the spin arrows beside it
        DllCall("RedrawWindow", "Ptr", hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x0401)    ; INVALIDATE | FRAME
        FieldBuddyRepaint(hwnd)
    }
    if (kind = 5) {
        switch msg {
            case 0x0007, 0x0008, 0x000A, 0x0100, 0x0101, 0x0102, 0x0104, 0x0105, 0x0106, 0x0201, 0x0202, 0x0401:
                DllCall("HideCaret", "Ptr", hwnd)
                DllCall("InvalidateRect", "Ptr", hwnd, "Ptr", 0, "Int", 0)
        }
    } else if (kind < 3) {
        switch msg {
            ; these can make Windows draw the control directly, so paint over it again
            case 0x0007, 0x0008, 0x000A, 0x0100, 0x0101, 0x014D, 0x014E, 0x014F, 0x0201, 0x0202, 0x020A, 0x02A3, 0x0469, 0x0471:
                DllCall("InvalidateRect", "Ptr", hwnd, "Ptr", 0, "Int", 0)
        }
    }
    if ((kind = 3 || kind = 4) && UnifiedScrollbarsOn()) {
        ; [scrollbar-unified] Windows redraws its own scroll bar after these (scrolling, typing, hover, drag, show / move / style / focus,
        ; table rows added / removed / selected / scrolled into view): put ours back on top. (A "case" line takes at most 20 values, so a Map.)
        if ScrollRedrawMsgs().Has(msg) {
            try PaintUnifiedScrollBars(hwnd)
        }
        ; [scrollbar-wheel] Windows draws its own (classic) scroll bar a moment AFTER a wheel / scroll message has returned, so painting
        ; once right away is not enough: paint again shortly after, so the bar never stays in the Windows look.
        if (msg = 0x020A || msg = 0x0115 || msg = 0x0114 || msg = 0x00B5 || msg = 0x00B6 || msg = 0x0018 || msg = 0x0047 || msg = 0x1009 || msg = 0x104D || msg = 0x102B || msg = 0x1013) {
            ScrollbarRepaintLater(hwnd)
        }
    }
    return result
}

; Messages after which Windows redraws its own scroll bar. Kept in its own function: a static declared inside an if-block
; is only initialised when execution reaches it, which left it unassigned (this file, BoxSubclassProc).
ScrollRedrawMsgs() {
    static m := Map(0x0005,1, 0x000C,1, 0x0100,1, 0x0101,1, 0x0102,1, 0x0115,1, 0x0201,1, 0x0202,1, 0x0203,1, 0x020A,1
            , 0x0300,1, 0x00A0,1, 0x00A1,1, 0x00A2,1, 0x02A2,1, 0x00B5,1, 0x00B6,1, 0x00B7,1, 0x1014,1
            , 0x0018,1, 0x0047,1, 0x007D,1, 0x0007,1, 0x0008,1, 0x1009,1, 0x104D,1, 0x102B,1, 0x102F,1, 0x1013,1)
    return m
}

; [scrollbar-overlay] THE FIX for Windows' classic bar showing through. Painting over Windows' bar can never win: Windows draws it by itself
; while the mouse hovers / drags it, and there is always a moment before ours is back. So the bar of every box is now covered by a small
; window of ours (a sibling of the box, placed on top of it exactly over its scroll bar, mouse-transparent so the box keeps handling
; clicks, dragging and the wheel). The box is given WS_CLIPSIBLINGS, so Windows cannot draw anything where our window sits: the classic
; bar is cut out instead of painted over, and what the person sees there is only our bar. A timer keeps the windows lined up with their
; boxes (position, shown / hidden, thumb position, hover). Set UnifiedScrollbarsOn() to false to switch all of this off.
; If anything in the overlay code ever fails, it switches itself off (no error boxes) and the older repaint-over method keeps working.
ScrollOverlayOn(why := "") {
    static on := true
    if (why != "") {
        if on {
            try DebugLogEvent("scrollbar-overlay: switched off after an error: " why, "DEBUG")
        }
        on := false
    }
    return on && UnifiedScrollbarsOn()
}

ScrollOverlayMap() {
    static m := Map()
    return m
}

ScrollOverlayState() {
    static m := Map()
    return m
}

ScrollOverlayCb() {
    static cb := CallbackCreate(ScrollOverlayProc, , 6)
    return cb
}

ScrollOverlayEnsure(box) {
    omap := ScrollOverlayMap()
    if (omap.Has(box) || !ScrollOverlayOn()) {
        return
    }
    try {
        ScrollOverlayEnsureRun(box)
    } catch as e {
        ScrollOverlayOn(e.Message)
    }
}

ScrollOverlayEnsureRun(box) {
    omap := ScrollOverlayMap()
    parent := DllCall("GetParent", "Ptr", box, "Ptr")
    if !parent {
        return
    }
    st := DllCall("GetWindowLongW", "Ptr", box, "Int", -16, "Int")
    if !(st & 0x04000000) {    ; WS_CLIPSIBLINGS: Windows' drawing is cut out wherever a sibling window sits on top of the box
        DllCall("SetWindowLongW", "Ptr", box, "Int", -16, "Int", st | 0x04000000)
        DllCall("SetWindowPos", "Ptr", box, "Ptr", 0, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x37)    ; NOMOVE | NOSIZE | NOZORDER | NOACTIVATE | FRAMECHANGED
    }
    sib := DllCall("CreateWindowExW", "UInt", 0, "Str", "Static", "Str", "", "UInt", 0x44000000    ; WS_CHILD | WS_CLIPSIBLINGS, hidden until placed
        , "Int", 0, "Int", 0, "Int", 1, "Int", 1, "Ptr", parent, "Ptr", 0, "Ptr", 0, "Ptr", 0, "Ptr")
    if !sib {
        return
    }
    DllCall("comctl32\SetWindowSubclass", "Ptr", sib, "Ptr", ScrollOverlayCb(), "UPtr", 0x4F56, "UPtr", box)
    omap[box] := sib
    ScrollbarGuardStart()
}

ScrollOverlayRemove(box) {
    try ScrollOverlayRemoveRun(box)
}

ScrollOverlayRemoveRun(box) {
    omap := ScrollOverlayMap()
    if omap.Has(box) {
        sib := omap[box]
        omap.Delete(box)
        if ScrollOverlayState().Has(box) {    ; Map.Delete throws when the key is missing: this used to raise an error box for every box that was destroyed
            ScrollOverlayState().Delete(box)
        }
        if DllCall("IsWindow", "Ptr", sib, "Int") {
            DllCall("DestroyWindow", "Ptr", sib)
        }
    }
}

ScrollOverlayProc(hwnd, msg, wParam, lParam, idSubclass, box) {
    if (msg = 0x0084) {    ; WM_NCHITTEST: HTTRANSPARENT, the mouse goes to the box underneath (its own bar keeps working)
        return -1
    }
    if (msg = 0x0014) {    ; WM_ERASEBKGND
        return 1
    }
    if (msg = 0x000F) {    ; WM_PAINT
        ps := Buffer(80, 0)
        hdc := DllCall("BeginPaint", "Ptr", hwnd, "Ptr", ps, "Ptr")
        try PaintUnifiedScrollBars(box, hdc)
        DllCall("EndPaint", "Ptr", hwnd, "Ptr", ps)
        return 0
    }
    if (msg = 0x0082) {    ; WM_NCDESTROY
        DllCall("comctl32\RemoveWindowSubclass", "Ptr", hwnd, "Ptr", ScrollOverlayCb(), "UPtr", 0x4F56)
    }
    return DllCall("comctl32\DefSubclassProc", "Ptr", hwnd, "UInt", msg, "UPtr", wParam, "Ptr", lParam, "Ptr")
}

; Keeps every overlay window on its box's scroll bar: shown only while the box and its bar are visible, moved with the bar, repainted
; when the thumb moved, the hover changed or the colours changed.
ScrollOverlaySync() {
    if !ScrollOverlayOn() {
        ScrollOverlayHideAll()
        return
    }
    try {
        ScrollOverlaySyncRun()
    } catch as e {
        ScrollOverlayOn(e.Message)
        ScrollOverlayHideAll()
    }
}

ScrollOverlayHideAll() {
    omap := ScrollOverlayMap()
    for box, sib in omap {
        try DllCall("ShowWindow", "Ptr", sib, "Int", 0)
    }
}

ScrollOverlaySyncRun() {
    global ThemeSurfaceRgb, UI_Dark_Mode
    omap := ScrollOverlayMap()
    if !omap.Count {
        return
    }
    ostates := ScrollOverlayState()
    boxes := []
    for box in omap {
        boxes.Push(box)
    }
    pt := Buffer(8, 0)
    DllCall("GetCursorPos", "Ptr", pt)
    mx := NumGet(pt, 0, "Int"), my := NumGet(pt, 4, "Int")
    for box in boxes {
        sib := omap[box]
        if (!DllCall("IsWindow", "Ptr", box, "Int") || !DllCall("IsWindow", "Ptr", sib, "Int")) {
            ScrollOverlayRemove(box)
            continue
        }
        st := DllCall("GetWindowLongW", "Ptr", box, "Int", -16, "Int")
        sbi := Buffer(60, 0)
        NumPut("UInt", 60, sbi)
        show := (st & 0x10000000) && (st & 0x200000)    ; WS_VISIBLE, WS_VSCROLL
        if (show && (!DllCall("GetScrollBarInfo", "Ptr", box, "Int", -5, "Ptr", sbi, "Int") || (NumGet(sbi, 36, "UInt") & 0x8000))) {
            show := false
        }
        sibVisible := !!(DllCall("GetWindowLongW", "Ptr", sib, "Int", -16, "Int") & 0x10000000)
        if !show {
            if sibVisible {
                DllCall("ShowWindow", "Ptr", sib, "Int", 0)
                if ostates.Has(box) {
                    ostates.Delete(box)
                }
            }
            continue
        }
        sl := NumGet(sbi, 4, "Int"), stp := NumGet(sbi, 8, "Int"), sr := NumGet(sbi, 12, "Int"), sbt := NumGet(sbi, 16, "Int")
        if (sr <= sl || sbt <= stp) {
            continue
        }
        parent := DllCall("GetParent", "Ptr", box, "Ptr")
        p1 := Buffer(8, 0), p2 := Buffer(8, 0)
        NumPut("Int", sl, "Int", stp, p1)
        NumPut("Int", sr, "Int", sbt, p2)
        DllCall("ScreenToClient", "Ptr", parent, "Ptr", p1)
        DllCall("ScreenToClient", "Ptr", parent, "Ptr", p2)
        x := NumGet(p1, 0, "Int"), y := NumGet(p1, 4, "Int"), w := NumGet(p2, 0, "Int") - x, h := NumGet(p2, 4, "Int") - y
        hot := (mx >= sl && mx < sr && my >= stp && my < sbt) ? 1 : 0
        sig := x "," y "," w "," h "," NumGet(sbi, 24, "Int") "," NumGet(sbi, 28, "Int") "," NumGet(sbi, 36, "UInt") "," NumGet(sbi, 48, "UInt") "," hot "," ThemeSurfaceRgb "," UI_Dark_Mode
        if (!sibVisible || !ostates.Has(box)) {
            DllCall("SetWindowPos", "Ptr", sib, "Ptr", 0, "Int", x, "Int", y, "Int", w, "Int", h, "UInt", 0x50)    ; HWND_TOP | NOACTIVATE | SHOWWINDOW
            ostates[box] := ""
        } else if (!InStr(ostates[box], x "," y "," w "," h ",") || SubStr(ostates[box], 1, StrLen(x "," y "," w "," h ",")) != x "," y "," w "," h ",") {
            DllCall("SetWindowPos", "Ptr", sib, "Ptr", 0, "Int", x, "Int", y, "Int", w, "Int", h, "UInt", 0x50)
            ostates[box] := ""
        }
        if (ostates[box] != sig) {
            ostates[box] := sig
            DllCall("InvalidateRect", "Ptr", sib, "Ptr", 0, "Int", 0)
            DllCall("UpdateWindow", "Ptr", sib)
        }
    }
}

;[scrollbar-guard] Windows draws its own bar (white track, arrow button, light thumb) the moment the mouse is over a scroll bar or drags it, from
; inside its own hover / drag handling, where no message of ours runs afterwards. So messages alone cannot keep it away. A small system
; timer (it keeps firing inside Windows' drag loop too, unlike a script timer) paints our bar again every 15 ms for the box the mouse is
; over or holds captured, and once more after the mouse leaves it. Set UnifiedScrollbarsOn() to false and it does nothing.
ScrollbarGuardStart() {
    static started := false, cb := 0
    if started {
        return
    }
    started := true
    cb := CallbackCreate(ScrollbarGuardTick, , 4)
    DllCall("SetTimer", "Ptr", 0, "UPtr", 0, "UInt", 15, "Ptr", cb, "UPtr")
}

ScrollbarGuardTick(hTimerWnd, msg, id, tick) {
    static last := 0, busy := false
    if (busy || !UnifiedScrollbarsOn()) {
        return
    }
    busy := true
    try ScrollOverlaySync()
    try {
        h := DllCall("GetCapture", "Ptr")    ; the box while its bar is being dragged, even when the mouse leaves it
        if !h {
            pt := Buffer(8, 0)
            DllCall("GetCursorPos", "Ptr", pt)
            h := DllCall("WindowFromPoint", "Int64", NumGet(pt, 0, "Int64"), "Ptr")
        }
        now := 0
        if (h && DllCall("GetPropW", "Ptr", h, "Str", "OEBoxSkin", "Ptr")
            && (DllCall("GetWindowLongW", "Ptr", h, "Int", -16, "Int") & 0x200000) && DllCall("IsWindowVisible", "Ptr", h, "Int")) {
            now := h
        }
        if now {
            PaintUnifiedScrollBars(now)
        }
        if (last && last != now && DllCall("IsWindow", "Ptr", last, "Int") && DllCall("IsWindowVisible", "Ptr", last, "Int")) {
            PaintUnifiedScrollBars(last)    ; the mouse just left it: leave it in our look
        }
        last := now
    }
    busy := false
}

ScrollbarRepaintLater(hwnd) {
    static last := Map()
    now := A_TickCount
    if (last.Has(hwnd) && now - last[hwnd] < 12) {    ; a fast wheel spin sends many messages: do not pile up timers
        return
    }
    last[hwnd] := now
    SetTimer(ScrollbarRepaintTick.Bind(hwnd), -25)
    SetTimer(ScrollbarRepaintTick.Bind(hwnd), -110)
}

ScrollbarRepaintTick(hwnd) {
    if (!DllCall("IsWindow", "Ptr", hwnd, "Int") || !DllCall("IsWindowVisible", "Ptr", hwnd, "Int")) {
        return
    }
    try PaintUnifiedScrollBars(hwnd)
}

; [scrollbar-unified] The scroll bars of the boxes used to look different from each other: some had arrow buttons, some were thin, some
; were dark with no thumb, depending on what Windows happened to draw last. Every text box, list box and table now gets the same one: a
; plain track in the box colour with a slim rounded thumb (brighter while hovered or dragged), no arrow buttons, and nothing but the empty
; track when there is nothing to scroll. Wheel, dragging and clicking the track work as before (Windows still handles those).
; Set to false to go back to the Windows scroll bars.
UnifiedScrollbarsOn() {
    static on := true
    return on
}

PaintUnifiedScrollBars(hwnd, hdcDest := 0) {    ; hdcDest: draw into the overlay window of this box (see ScrollOverlay...), else straight onto the box
    global ThemeSurfaceRgb, UI_Dark_Mode
    style := DllCall("GetWindowLongW", "Ptr", hwnd, "Int", -16, "Int")
    if !(style & 0x200000) {    ; WS_VSCROLL
        return
    }
    sbi := Buffer(60, 0)
    NumPut("UInt", 60, sbi)
    if (!DllCall("GetScrollBarInfo", "Ptr", hwnd, "Int", -5, "Ptr", sbi, "Int") || (NumGet(sbi, 36, "UInt") & 0x8000)) {    ; OBJID_VSCROLL / invisible
        return
    }
    sl := NumGet(sbi, 4, "Int"), stp := NumGet(sbi, 8, "Int"), sr := NumGet(sbi, 12, "Int"), sbt := NumGet(sbi, 16, "Int")
    wr := Buffer(16, 0)
    DllCall("GetWindowRect", "Ptr", hwnd, "Ptr", wr)
    ox := NumGet(wr, 0, "Int"), oy := NumGet(wr, 4, "Int")
    l := sl - ox, t := stp - oy, r := sr - ox, b := sbt - oy
    if (r <= l || b <= t) {
        return
    }
    hdcWin := hdcDest ? hdcDest : DllCall("GetWindowDC", "Ptr", hwnd, "Ptr")
    if !hdcWin {
        return
    }
    bw := r - l
    bh := b - t
    ; [scrollbar-header] A table's scroll bar runs the full height of the box, but its header sits across the top of the rows. The thumb
    ; used to run up beside the header (looking cut off at the top, next to the column titles). The bar now starts under the header, and
    ; the strip beside the header is drawn like a header cell, so the header reads as one band to the edge of the box.
    headH := 0
    cls := Buffer(64, 0)
    DllCall("GetClassNameW", "Ptr", hwnd, "Ptr", cls, "Int", 30)
    if (StrGet(cls, "UTF-16") = "SysListView32" && (DllCall("GetWindowLongW", "Ptr", hwnd, "Int", -16, "Int") & 0x3) = 1) {    ; LVS_REPORT
        hHdr := SendMessage(0x101F, 0, 0, hwnd)    ; LVM_GETHEADER
        if (hHdr && DllCall("IsWindowVisible", "Ptr", hHdr, "Int")) {
            hr := Buffer(16, 0)
            DllCall("GetWindowRect", "Ptr", hHdr, "Ptr", hr)
            headH := NumGet(hr, 12, "Int") - NumGet(hr, 4, "Int")
            if (headH < 0 || headH > bh - 20) {
                headH := 0
            }
        }
    }
    ; [scrollbar-sync] The track uses the same colour the box paints its own surface with (ThemeSurfaceRgb), so bar and box always match.
    ; Reading colours back from the screen / window turned out unreliable on Mica / Acrylic windows, so nothing is sampled any more.
    ; Pure black is never used: it is see-through on a backdrop window.
    trackRgb := (ThemeSurfaceRgb = 0x000000) ? 0x121212 : ThemeSurfaceRgb
    ; [scrollbar-flicker] Everything is drawn into a memory bitmap and copied to the box with ONE BitBlt, so the bar never shows a
    ; half-drawn state (a bare track, then the thumb) that looked like flickering / going black.
    hdc := DllCall("CreateCompatibleDC", "Ptr", hdcWin, "Ptr")
    hBmp := DllCall("CreateCompatibleBitmap", "Ptr", hdcWin, "Int", bw, "Int", bh, "Ptr")
    hOld := DllCall("SelectObject", "Ptr", hdc, "Ptr", hBmp, "Ptr")
    FieldFillRect(hdc, 0, 0, bw, bh, trackRgb)    ; track (also covers Windows' arrow buttons)
    unavailable := NumGet(sbi, 36, "UInt") & 0x1    ; STATE_SYSTEM_UNAVAILABLE: everything fits, nothing to scroll
    thumbTop := NumGet(sbi, 24, "Int")
    thumbBot := NumGet(sbi, 28, "Int")
    if (headH > 0) {
        FieldFillRect(hdc, 0, 0, bw, headH, BoxColor(0.12))    ; beside the header: same fill and bottom line as the header cells
        FieldFillRect(hdc, 0, headH - 1, bw, headH, BoxColor(0.28))
        thumbTop := headH + Round(thumbTop * (bh - headH) / bh)    ; thumb squeezed into the part under the header
        thumbBot := headH + Round(thumbBot * (bh - headH) / bh)
    }
    if (unavailable) {
        ; [scrollbar-always] nothing to scroll: keep the bar visible as one full-length, dimmed thumb so every box looks the same
        thumbTop := headH
        thumbBot := bh
    }
    if (unavailable || thumbBot - thumbTop > 3) {
        tw := Max(4, Round(6 * A_ScreenDPI / 96))
        tl := (bw - tw) // 2
        tt := thumbTop + 1
        tb := thumbBot - 1
        ; [scrollbar-consistent] Windows keeps room for the (hidden) arrow buttons, so in short boxes the thumb it reports is a few
        ; pixels tall and looked like a diamond. Every box gets the same minimum thumb length, grown evenly around the real
        ; position and kept inside the track, so all boxes look alike.
        minLen := Round(26 * A_ScreenDPI / 96)
        if (tb - tt < minLen) {
            mid := (tt + tb) // 2
            tt := mid - minLen // 2
            tb := tt + minLen
            if (tt < 1) {
                tt := 1
                tb := tt + minLen
            }
            if (tb > bh - 1) {
                tb := bh - 1
                tt := tb - minLen
            }
        }
        pressed := NumGet(sbi, 48, "UInt") & 0x8    ; thumb state: STATE_SYSTEM_PRESSED
        pt := Buffer(8, 0)
        DllCall("GetCursorPos", "Ptr", pt)
        mx := NumGet(pt, 0, "Int"), my := NumGet(pt, 4, "Int")
        hot := (mx >= sl && mx < sr && my >= stp + thumbTop && my < stp + thumbBot)
        col := MixRgb(trackRgb, UI_Dark_Mode ? 0xFFFFFF : 0x000000, unavailable ? 0.10 : ((pressed || hot) ? 0.40 : 0.24))
        DrawRoundedFillRect(hdc, tl, tt, tl + tw + 1, tb + 1, tw, RgbToBgr(col))
    }
    if hdcDest {
        DllCall("BitBlt", "Ptr", hdcWin, "Int", 0, "Int", 0, "Int", bw, "Int", bh, "Ptr", hdc, "Int", 0, "Int", 0, "UInt", 0x00CC0020)
    } else {
        DllCall("IntersectClipRect", "Ptr", hdcWin, "Int", l, "Int", t, "Int", r, "Int", b)
        DllCall("BitBlt", "Ptr", hdcWin, "Int", l, "Int", t, "Int", bw, "Int", bh, "Ptr", hdc, "Int", 0, "Int", 0, "UInt", 0x00CC0020)
    }
    DllCall("SelectObject", "Ptr", hdc, "Ptr", hOld)
    DllCall("DeleteObject", "Ptr", hBmp)
    DllCall("DeleteDC", "Ptr", hdc)
    if !hdcDest {
        DllCall("ReleaseDC", "Ptr", hwnd, "Ptr", hdcWin)
    }
}

; Lets Windows paint ONLY the scroll bars of an edit / table: the default non-client paint is run with a region that covers just the
; scroll bar rectangles (the border stays ours, so Windows' own border never flashes underneath).
PaintNativeScrollBars(hwnd) {
    style := DllCall("GetWindowLongW", "Ptr", hwnd, "Int", -16, "Int")
    for spec in [[0x200000, -5], [0x100000, -6]] {    ; WS_VSCROLL / OBJID_VSCROLL, WS_HSCROLL / OBJID_HSCROLL
        if !(style & spec[1]) {
            continue
        }
        sbi := Buffer(60, 0)
        NumPut("UInt", 60, sbi)
        if (!DllCall("GetScrollBarInfo", "Ptr", hwnd, "Int", spec[2], "Ptr", sbi, "Int") || (NumGet(sbi, 36, "UInt") & 0x8000)) {    ; none / STATE_SYSTEM_INVISIBLE
            continue
        }
        rgn := DllCall("CreateRectRgn", "Int", NumGet(sbi, 4, "Int"), "Int", NumGet(sbi, 8, "Int"), "Int", NumGet(sbi, 12, "Int"), "Int", NumGet(sbi, 16, "Int"), "Ptr")
        if rgn {
            DllCall("comctl32\DefSubclassProc", "Ptr", hwnd, "UInt", 0x0085, "UPtr", rgn, "Ptr", 0, "Ptr")
            DllCall("DeleteObject", "Ptr", rgn)
        }
    }
}

PaintBox(hwnd, hdc, kind) {
    global ThemeBgRgb, ThemeSurfaceRgb, ThemeTextRgb, ThemeDisabledRgb, ThemeAccentRgb, ThemeBackdropActive
    rc := Buffer(16, 0)
    DllCall("GetClientRect", "Ptr", hwnd, "Ptr", rc)
    w := NumGet(rc, 8, "Int"), h := NumGet(rc, 12, "Int")
    enabled := DllCall("IsWindowEnabled", "Ptr", hwnd, "Int")
    editable := false
    if (kind = 1) {
        editable := (DllCall("GetWindowLongW", "Ptr", hwnd, "Int", -16, "Int") & 0x3) = 2
    }
    if (w <= 2 || h <= 2) {    ; [stray-dot] a collapsed control (seen: a 1x1 up-down) would show as a white dot
        brush := DllCall("CreateSolidBrush", "UInt", RgbToBgr(PaintBgRgb(hwnd)), "Ptr")
        DllCall("FillRect", "Ptr", hdc, "Ptr", rc, "Ptr", brush)
        DllCall("DeleteObject", "Ptr", brush)
        return
    }
    saved := DllCall("SaveDC", "Ptr", hdc)
    if editable {    ; never paint over the text field inside a typeable dropdown
        child := DllCall("GetWindow", "Ptr", hwnd, "UInt", 5, "Ptr")
        if child {
            cr := Buffer(16, 0)
            DllCall("GetWindowRect", "Ptr", child, "Ptr", cr)
            DllCall("MapWindowPoints", "Ptr", 0, "Ptr", hwnd, "Ptr", cr, "UInt", 2)
            DllCall("ExcludeClipRect", "Ptr", hdc, "Int", NumGet(cr, 0, "Int"), "Int", NumGet(cr, 4, "Int"), "Int", NumGet(cr, 8, "Int"), "Int", NumGet(cr, 12, "Int"))
        }
    }
    bp := ""
    dc := BufferedPaintBegin(hdc, 0, 0, w, h, &bp)
    DrawRoundedFillRect(dc, 0, 0, w + 1, h + 1, 0, RgbToBgr(PaintBgRgb()))
    enP := UiAnimTrack(hwnd, enabled ? 1 : 0, "en", 130)    ; [fade] enabled <-> disabled blends instead of snapping
    textCol := MixRgb(ThemeDisabledRgb, ThemeTextRgb, enP)
    fill := BoxColor(0.05 + 0.07 * enP)
    border := BoxColor(0.14 + 0.14 * enP)
    pt := Buffer(8, 0)
    DllCall("GetCursorPos", "Ptr", pt)
    DllCall("ScreenToClient", "Ptr", hwnd, "Ptr", pt)
    mx := NumGet(pt, 0, "Int"), my := NumGet(pt, 4, "Int")
    hot := enabled && mx >= 0 && my >= 0 && mx < w && my < h
    if (kind = 5) {    ; hotkey box
        edge := (DllCall("GetFocus", "Ptr") = hwnd) ? ThemeAccentRgb : fill
        DrawRoundedRectWithBorder(dc, 0, 0, w, h, 0, RgbToBgr(fill), RgbToBgr(edge))
        DrawBoxText(dc, hwnd, HotkeyLabel(hwnd), 7, 0, w - 4, h, textCol)
    } else if (kind = 1) {    ; dropdown
        ; [glass-dropdowns] same tint and border as the push buttons, over the backdrop or the plain background
        glass := PaintBgRgb(hwnd) = 0x000000 && ThemeBackdropActive
        if glass {
            DrawRoundedFillRect(dc, 0, 0, w + 1, h + 1, 0, 0)
        } else {
            DrawRoundedFillRect(dc, 0, 0, w + 1, h + 1, 0, RgbToBgr(PaintBgRgb(hwnd)))
        }
        amount := 0.07 + ((hot ? 0.18 : 0.12) - 0.07) * enP
        fill := glass ? MixRgb(0x000000, 0xFFFFFF, amount) : BoxColor(amount)
        border := glass ? MixRgb(0x000000, 0xFFFFFF, 0.16 + 0.16 * enP) : BoxColor(0.18 + 0.12 * enP)
        if (DllCall("GetFocus", "Ptr") = hwnd) {
            border := ThemeAccentRgb
        }
        if editable {
            DrawRoundedRectWithBorder(dc, 0, 0, w, h, 0, RgbToBgr(fill), RgbToBgr(border))
        } else {
            DrawRoundedRectWithBorder(dc, 0, 0, w, h, 8, RgbToBgr(fill), RgbToBgr(border))
            sel := SendMessage(0x0147, 0, 0, hwnd)    ; CB_GETCURSEL
            if (sel >= 0 && sel < 0x7FFFFFFF) {
                len := SendMessage(0x0149, sel, 0, hwnd)
                if (len > 0 && len < 4096) {
                    txt := Buffer((len + 1) * 2, 0)
                    SendMessage(0x0148, sel, txt.Ptr, hwnd)
                    hFont := SendMessage(0x31, 0, 0, hwnd)
                    oldFont := hFont ? DllCall("SelectObject", "Ptr", dc, "Ptr", hFont, "Ptr") : 0
                    DllCall("SetBkMode", "Ptr", dc, "Int", 1)
                    DllCall("SetTextColor", "Ptr", dc, "UInt", RgbToBgr(textCol))
                    tr := Buffer(16, 0)
                    NumPut("Int", 7, "Int", 0, "Int", w - h, "Int", h, tr)
                    DllCall("DrawTextW", "Ptr", dc, "Ptr", txt, "Int", -1, "Ptr", tr, "UInt", 0x8824)    ; NOPREFIX|VCENTER|SINGLELINE|END_ELLIPSIS
                    if oldFont {
                        DllCall("SelectObject", "Ptr", dc, "Ptr", oldFont)
                    }
                }
            }
        }
        DrawBoxArrow(dc, w - Min(h, 24) // 2 - 2, h // 2, Max(3, Min(h, 24) // 6), false, textCol)
    } else {    ; up / down spin arrows
        half := h // 2
        down := enabled && DllCall("GetKeyState", "Int", 1, "Short") < 0
        unified := FieldStyleUnified()
        if unified {
            ; one field together with the edit beside it: same fill as the edit, the edit's own frame is the left edge,
            ; thin divider between the arrows, hover / pressed shade per arrow, accent frame while the edit has focus
            buddy := SendMessage(0x046A, 0, 0, hwnd)    ; UDM_GETBUDDY
            focused := enabled && buddy && (DllCall("GetFocus", "Ptr") = buddy)
            base := MixRgb(PaintBgRgb(), (ThemeSurfaceRgb = 0x000000) ? 0x121212 : ThemeSurfaceRgb, enP)
            edge := focused ? ThemeAccentRgb : border
            FieldFillRect(dc, 0, 0, w, h, base)
            if hot {
                shade := MixRgb(base, ThemeTextRgb, down ? 0.20 : 0.11)
                if (my < half) {
                    FieldFillRect(dc, 1, 1, w - 1, half, shade)
                } else {
                    FieldFillRect(dc, 1, half + 1, w - 1, h - 1, shade)
                }
            }
           FieldFillRect(dc, 1, half, w - 1, half + 1, BoxColor(0.10 + 0.08 * enP))
            FieldFillRect(dc, 0, 0, 1, h, edge)    ; left divider: always visible so it never pops in on hover
            FieldFillRect(dc, 0, 0, w, 1, edge)
            FieldFillRect(dc, 0, h - 1, w, h, edge)
            FieldFillRect(dc, w - 1, 0, w, h, edge)
        }
        for isUp in [true, false] {
            top := isUp ? 0 : half
            bot := isUp ? half : h
            if !unified {
                over := hot && my >= top && my < bot
                f := over ? BoxColor(down ? 0.28 : 0.20) : fill
                DrawRoundedRectWithBorder(dc, 0, top, w, bot, 4, RgbToBgr(f), RgbToBgr(border))
            }
            DrawBoxArrow(dc, w // 2, (top + bot) // 2, Max(2, Min(w, bot - top) // 4), isUp, textCol)
        }
    }
    BufferedPaintEnd(bp)
    DllCall("RestoreDC", "Ptr", hdc, "Int", saved)
}

DrawBoxText(hdc, hwnd, text, l, t, r, b, rgb) {
    hFont := SendMessage(0x31, 0, 0, hwnd)
    oldFont := hFont ? DllCall("SelectObject", "Ptr", hdc, "Ptr", hFont, "Ptr") : 0
    DllCall("SetBkMode", "Ptr", hdc, "Int", 1)
    DllCall("SetTextColor", "Ptr", hdc, "UInt", RgbToBgr(rgb))
    rc := Buffer(16, 0)
    NumPut("Int", l, "Int", t, "Int", r, "Int", b, rc)
    DllCall("DrawTextW", "Ptr", hdc, "Str", text, "Int", -1, "Ptr", rc, "UInt", 0x8824)    ; NOPREFIX|VCENTER|SINGLELINE|END_ELLIPSIS
    if oldFont {
        DllCall("SelectObject", "Ptr", hdc, "Ptr", oldFont)
    }
}

; Turns the hotkey box value (for example ^!c) into readable text
HotkeyLabel(hwnd) {
    value := ""
    try value := GuiCtrlFromHwnd(hwnd).Value
    if (value = "") {
        return "None"
    }
  label := ""
    while (StrLen(value) >= 1) {
        ch := SubStr(value, 1, 1)
        part := (ch = "^") ? "Ctrl" : (ch = "!") ? "Alt" : (ch = "+") ? "Shift" : (ch = "#") ? "Win" : ""
        if (part = "") {
            break
        }
        label .= part " + "
        value := SubStr(value, 2)
    }
    return (value = "") ? RTrim(label, " +") : (label (StrLen(value) = 1 ? StrUpper(value) : value))
}

; Themed column headers for tables. Returns "" for notifications that are not ours.
DrawListHeader(lvHwnd, lParam) {
    global ThemeTextRgb
    static nmh := (A_PtrSize = 8) ? 24 : 12
    header := SendMessage(0x101F, 0, 0, lvHwnd)    ; LVM_GETHEADER
    if (!header || NumGet(lParam, 0, "Ptr") != header || NumGet(lParam, 2 * A_PtrSize, "Int") != -12) {
        return ""
    }
    stage := NumGet(lParam, nmh, "UInt")
    hdc := NumGet(lParam, nmh + A_PtrSize, "Ptr")
    rcOff := nmh + 2 * A_PtrSize
    if (stage = 0x00000001) {    ; CDDS_PREPAINT: ask for each column and a final pass
        return 0x00000030
    }
    if (stage = 0x00010001) {    ; one column
        l := NumGet(lParam, rcOff, "Int"), t := NumGet(lParam, rcOff + 4, "Int")
        r := NumGet(lParam, rcOff + 8, "Int"), b := NumGet(lParam, rcOff + 12, "Int")
        index := NumGet(lParam, rcOff + 16, "UPtr")
        DrawRoundedRectWithBorder(hdc, l, t, r + 1, b, 0, RgbToBgr(BoxColor(0.12)), RgbToBgr(BoxColor(0.28)))
        txt := Buffer(512, 0)
        item := Buffer(96, 0)
        NumPut("UInt", 0x0002, item, 0)    ; HDI_TEXT
        NumPut("Ptr", txt.Ptr, item, 8)
        NumPut("Int", 255, item, 8 + 2 * A_PtrSize)
        SendMessage(0x120B, index, item.Ptr, header)    ; HDM_GETITEMW
        DrawBoxText(hdc, header, StrGet(txt, "UTF-16"), l + 7, t, r - 4, b, ThemeTextRgb)
        return 0x00000004    ; CDRF_SKIPDEFAULT
    }
    if (stage = 0x00000002) {    ; CDDS_POSTPAINT: fill the empty strip after the last column
        client := Buffer(16, 0)
        DllCall("GetClientRect", "Ptr", header, "Ptr", client)
        used := 0
        Loop SendMessage(0x1200, 0, 0, header) {    ; HDM_GETITEMCOUNT
            rc := Buffer(16, 0)
            SendMessage(0x1207, A_Index - 1, rc.Ptr, header)    ; HDM_GETITEMRECT
            used := Max(used, NumGet(rc, 8, "Int"))
        }
        w := NumGet(client, 8, "Int"), h := NumGet(client, 12, "Int")
        if (used < w) {
            DrawRoundedRectWithBorder(hdc, used, 0, w, h, 0, RgbToBgr(BoxColor(0.12)), RgbToBgr(BoxColor(0.28)))
        }
        return 0
    }
    return ""
}

DrawBoxArrow(hdc, cx, cy, s, pointUp, rgb) {
    dy := (s + 1) // 2
    pts := Buffer(24, 0)
    baseY := pointUp ? cy + dy : cy - dy
    tipY  := pointUp ? cy - dy : cy + dy
    NumPut("Int", cx - s, "Int", baseY, "Int", cx + s, "Int", baseY, "Int", cx, "Int", tipY, pts)
    pen := DllCall("CreatePen", "Int", 0, "Int", 1, "UInt", RgbToBgr(rgb), "Ptr")
    brush := DllCall("CreateSolidBrush", "UInt", RgbToBgr(rgb), "Ptr")
    oldP := DllCall("SelectObject", "Ptr", hdc, "Ptr", pen, "Ptr")
    oldB := DllCall("SelectObject", "Ptr", hdc, "Ptr", brush, "Ptr")
    DllCall("Polygon", "Ptr", hdc, "Ptr", pts, "Int", 3)
    DllCall("SelectObject", "Ptr", hdc, "Ptr", oldP)
    DllCall("SelectObject", "Ptr", hdc, "Ptr", oldB)
    DllCall("DeleteObject", "Ptr", pen)
    DllCall("DeleteObject", "Ptr", brush)
}

PaintEditBorder(hwnd, kind := 3) {
    global ThemeSurfaceRgb, ThemeAccentRgb
    wr := Buffer(16, 0)
    DllCall("GetWindowRect", "Ptr", hwnd, "Ptr", wr)
    w := NumGet(wr, 8, "Int") - NumGet(wr, 0, "Int")
    h := NumGet(wr, 12, "Int") - NumGet(wr, 4, "Int")
    exStyle := DllCall("GetWindowLongW", "Ptr", hwnd, "Int", -20, "Int")
    rings := (exStyle & 0x200) ? 2 : 1
    unified := (kind = 3) && FieldStyleUnified()
    focused := unified && (DllCall("GetFocus", "Ptr") = hwnd)    ; accent ring while the field has focus
    enP := UiAnimTrack(hwnd, DllCall("IsWindowEnabled", "Ptr", hwnd, "Int") ? 1 : 0, "en", 130)    ; [fade]
    dimmed := unified && (enP < 1)
    hdc := DllCall("GetWindowDC", "Ptr", hwnd, "Ptr")
    if !hdc {
        return
    }
    Loop rings {
        i := A_Index - 1
        rc := Buffer(16, 0)
        NumPut("Int", i, "Int", i, "Int", w - i, "Int", h - i, rc)
        if (i = 0) {
            col := focused ? ThemeAccentRgb : BoxColor(unified ? 0.14 + 0.14 * enP : 0.28)
        } else {
            col := focused ? MixRgb(ThemeSurfaceRgb, ThemeAccentRgb, 0.30) : ThemeSurfaceRgb    ; inner ring: soft glow when focused
        }
        brush := DllCall("CreateSolidBrush", "UInt", RgbToBgr(col), "Ptr")
        DllCall("FrameRect", "Ptr", hdc, "Ptr", rc, "Ptr", brush)
        DllCall("DeleteObject", "Ptr", brush)
    }
    DllCall("ReleaseDC", "Ptr", hwnd, "Ptr", hdc)
}

; Number / text field look (accent ring on focus, dimmed frame when disabled, spin arrows drawn as one unit with the field).
; Set to false to go back to the previous look.
FieldStyleUnified() {
    static on := true
    return on
}

; Fills the rectangle l,t,r,b (right / bottom excluded) with an RGB color
FieldFillRect(hdc, l, t, r, b, rgb) {
    rc := Buffer(16, 0)
    NumPut("Int", l, "Int", t, "Int", r, "Int", b, rc)
    brush := DllCall("CreateSolidBrush", "UInt", RgbToBgr(rgb), "Ptr")
    DllCall("FillRect", "Ptr", hdc, "Ptr", rc, "Ptr", brush)
    DllCall("DeleteObject", "Ptr", brush)
}

; The spin arrows next to an edit sit right before or after it among its siblings: repaint them when the edit gains / loses focus
FieldBuddyRepaint(editHwnd) {
    for gw in [3, 2] {    ; GW_HWNDPREV, GW_HWNDNEXT
        sib := DllCall("GetWindow", "Ptr", editHwnd, "UInt", gw, "Ptr")
        if !sib {
            continue
        }
        cls := Buffer(128, 0)
        DllCall("GetClassNameW", "Ptr", sib, "Ptr", cls, "Int", 64)
        if (StrLower(StrGet(cls, "UTF-16")) = "msctls_updown32" && SendMessage(0x046A, 0, 0, sib) = editHwnd) {
            DllCall("InvalidateRect", "Ptr", sib, "Ptr", 0, "Int", 0)
            return
        }
    }
}

; [white-flash] Shows a window cloaked (Windows draws it, but it is not on screen yet) and reveals it once it has painted
ShowPainted(guiObj, opts := "") {
    hwnd := guiObj.Hwnd
    try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd, "UInt", 13, "Int*", 1, "UInt", 4)    ; DWMWA_CLOAK
    try {
        guiObj.Show(opts)
        DllCall("RedrawWindow", "Ptr", hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x0181)    ; paint the window and its controls now
        DllCall("dwmapi\DwmFlush")
    } finally {
        try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd, "UInt", 13, "Int*", 0, "UInt", 4)
    }
}

ShowWithFade(guiObj, opts := "", ms := 160) {
    global ThemeRebuilding, ThemeBackdropActive
    hwnd := guiObj.Hwnd
    DebugLogEvent("Settings build C: skinning controls (+" SettingsBuildMs() " ms)", "DEBUG")
    SkinWindow(hwnd)
    DebugLogEvent("Settings build D: controls skinned (+" SettingsBuildMs() " ms)", "DEBUG")
    ; Theme rebuilds: no alpha fade (a layered window at alpha 0 leaves boxes/lines unpainted)
    ; Backdrop (Mica / Mica Alt / Acrylic) windows: no fade either, a layered window does not mix with the backdrop
  if (ThemeRebuilding || ThemeBackdropActive) {
        ShowPainted(guiObj, opts)    ; [white-flash]
        DebugLogEvent("Settings build E: window shown, repainting (+" SettingsBuildMs() " ms)", "DEBUG")
        ForceFullRepaint(hwnd, !ThemeBackdropActive)
        DllCall("RedrawWindow", "Ptr", hwnd, "Ptr", 0, "Ptr", 0, "UInt", ThemeBackdropActive ? 0x0181 : 0x0585)
        DebugLogEvent("Settings build F: repaint done (+" SettingsBuildMs() " ms)", "DEBUG")
        RefreshPushButtonsSoon(guiObj)    ; [button-dark-fix] this path had no delayed repaint (the fade path below has one)
        return
    }
    try WinSetTransparent(0, hwnd)
    guiObj.Show(opts)
    DllCall("RedrawWindow", "Ptr", hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x0485)
    start := A_TickCount
    Loop {
        p := Min(1.0, (A_TickCount - start) / ms)
        try WinSetTransparent(Round(255 * p * p * (3 - 2 * p)), hwnd)
        if (p >= 1.0) {
            break
        }
        Sleep(8)
    }
    if !WinExist(hwnd) {
        return
    }
    try WinSetTransparent("Off", hwnd)
    ForceFullRepaint(hwnd)
    SetTimer(() => (WinExist(hwnd) ? ForceFullRepaint(hwnd, false) : 0), -120)
    RefreshPushButtonsSoon(guiObj)    ; [button-dark-fix]
}

; [button-dark-fix] Push buttons get their dark / light look from OnPushButtonDraw (attached by SkinWindow). A paint that happens while the
; window is being shown can miss it and leave the buttons in the plain Windows look until the mouse touches them. This makes sure the
; handler is attached and repaints every visible push button, right after the window is shown and again shortly after (two separate
; timers, so the second one is not replaced by the first). Safe to call on a window that is already gone or hidden.
RefreshPushButtons(guiObj) {
    try {
        if (!IsObject(guiObj) || !DllCall("IsWindow", "Ptr", guiObj.Hwnd, "Int") || !DllCall("IsWindowVisible", "Ptr", guiObj.Hwnd, "Int")) {
            return
        }
        SkinWindow(guiObj.Hwnd)    ; idempotent: only buttons that do not have the handler yet get it
        for ctrl in guiObj {
            if (ctrl.Type != "Button" || !DllCall("IsWindowVisible", "Ptr", ctrl.Hwnd, "Int")) {
                continue
            }
            DllCall("InvalidateRect", "Ptr", ctrl.Hwnd, "Ptr", 0, "Int", 0)    ; no erase: the button paints its own background
            DllCall("UpdateWindow", "Ptr", ctrl.Hwnd)
        }
    }
}

RefreshPushButtonsSoon(guiObj) {
    RefreshPushButtons(guiObj)
    SetTimer(() => RefreshPushButtons(guiObj), -40)
    SetTimer(() => RefreshPushButtons(guiObj), -250)
}

; Repaints every child bottom-to-top (tab first, then boxes, then controls on top)
; [flicker-fix] erase := false repaints without wiping the background first, so already-correct controls do not blink.
; Only the first repaint after showing a window needs the erase; the delayed follow-up repaints do not.
ForceFullRepaint(hwnd, erase := true) {
    global ThemeBackdropActive
    static inRepaint := Map()
    if (!hwnd || !DllCall("IsWindow", "Ptr", hwnd, "Int") || inRepaint.Has(hwnd)) {
        return
    }
    inRepaint[hwnd] := true
    doErase := (erase && !ThemeBackdropActive)
    try {
        DebugLogEvent("ForceFullRepaint 1/3: SkinWindow (+" SettingsBuildMs() " ms)", "DEBUG")
        SkinWindow(hwnd)
        DebugLogEvent("ForceFullRepaint 2/3: RedrawWindow (+" SettingsBuildMs() " ms)", "DEBUG")
        DllCall("RedrawWindow", "Ptr", hwnd, "Ptr", 0, "Ptr", 0, "UInt", doErase ? 0x0485 : 0x0081)
        DebugLogEvent("ForceFullRepaint 3/3: child loop (+" SettingsBuildMs() " ms)", "DEBUG")
        _seenChildren := Map()
        child := DllCall("GetWindow", "Ptr", hwnd, "UInt", 5, "Ptr")        ; GW_CHILD
        while child {
            if _seenChildren.Has(child) {
                DebugLogEvent(Format("ForceFullRepaint loop broken on child 0x{:X}", child), "DEBUG")
                break
            }
            _seenChildren[child] := true
            DllCall("InvalidateRect", "Ptr", child, "Ptr", 0, "Int", doErase ? 1 : 0)
            child := DllCall("GetWindow", "Ptr", child, "UInt", 2, "Ptr")   ; GW_HWNDNEXT
        }
    } finally {
        inRepaint.Delete(hwnd)
    }
}

ApplyGuiTheme(guiObj, darkMode) {
    global ThemeBgRgb, ThemeTextRgb, ThemeBorderRgb
    ApplyWindowMonitorIcon(guiObj.Hwnd)
    SetTimer(SkinWindow.Bind(guiObj.Hwnd), -60)    ; after the caller has added its controls
    global ThemeBackdropActive, UI_Backdrop
    guiObj.BackColor := Format("{:06X}", PaintBgRgb())
    guiObj.SetFont("s9.5 c" Format("{:06X}", ThemeTextRgb), "Segoe UI")
    try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", guiObj.Hwnd, "UInt", 20, "Int*", darkMode ? 1 : 0, "UInt", 4)
    if ThemeBackdropActive {
        ; In HDR mode, DWM drops GDI-drawn controls on extended glass surfaces, so use solid dark until back in SDR.
        if QueryWindowsPrimaryHdrState() {
            ApplyBackdropSolid(guiObj.Hwnd)
            BackdropSetCachedMode(guiObj.Hwnd, "solid")
            return
        }
        backdropType := (UI_Backdrop = "mica") ? 2 : (UI_Backdrop = "acrylic") ? 3 : 4    ; DWMSBT_MAINWINDOW / TRANSIENTWINDOW / TABBEDWINDOW
        margins := Buffer(16, 0xFF)                                                      ; all four margins = -1 (sheet of glass)
        try DllCall("dwmapi\DwmExtendFrameIntoClientArea", "Ptr", guiObj.Hwnd, "Ptr", margins)
        try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", guiObj.Hwnd, "UInt", 38, "Int*", backdropType, "UInt", 4)
        try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", guiObj.Hwnd, "UInt", 35, "UInt*", 0xFFFFFFFE, "UInt", 4)    ; DWMWA_COLOR_NONE: no accent-coloured title bar when focused, the material shows through
        try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", guiObj.Hwnd, "UInt", 36, "UInt*", RgbToBgr(ThemeTextRgb), "UInt", 4)
        try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", guiObj.Hwnd, "UInt", 34, "UInt*", 0xFFFFFFFE, "UInt", 4)    ; DWMWA_COLOR_NONE: no accent-coloured border / line under the title bar, the material runs straight through
        BackdropSetCachedMode(guiObj.Hwnd, "glass")
        return
    }
    ; Windows 11 only (silently ignored on Windows 10): title bar and border follow the theme
    try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", guiObj.Hwnd, "UInt", 35, "UInt*", RgbToBgr(ThemeBgRgb), "UInt", 4)
    try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", guiObj.Hwnd, "UInt", 36, "UInt*", RgbToBgr(ThemeTextRgb), "UInt", 4)
    try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", guiObj.Hwnd, "UInt", 34, "UInt*", RgbToBgr(ThemeBorderRgb), "UInt", 4)
}


StyleControlTheme(ctrl, darkMode, muted := false) {
    global UI_Custom_Color, ThemeSurfaceRgb, ThemeTextRgb, ThemeMutedRgb
    try {
        modeStr := darkMode ? "DarkMode_Explorer" : "Explorer"
        cfdStr  := darkMode ? "DarkMode_CFD" : "CFD"          ; the theme class Windows itself uses for dark / light edits + combos
        txtHex  := Format("{:06X}", muted ? ThemeMutedRgb : ThemeTextRgb)
        if (ctrl.Type = "CheckBox") {
            DllCall("uxtheme\SetWindowTheme", "Ptr", ctrl.Hwnd, "Str", modeStr, "Ptr", 0)
            ctrl.OnNotify(-12, OnCheckboxCustomDraw)
        } else if (ctrl.Type = "Slider") {
            DllCall("uxtheme\SetWindowTheme", "Ptr", ctrl.Hwnd, "Str", modeStr, "Ptr", 0)
            ctrl.OnNotify(-12, OnSliderCustomDraw)
            SliderSwallowErase(ctrl.Hwnd)
        } else if (ctrl.Type = "Button") {
            ; [button-dark-fix] OnPushButtonDraw paints these, but any paint that skips it (the first one after the window is shown,
            ; e.g. when opened from the tray) is drawn by Windows with this theme. "Explorer" is the LIGHT style, so the buttons flashed
            ; light until the mouse touched them. They now carry the style that matches the current mode.
            DllCall("uxtheme\SetWindowTheme", "Ptr", ctrl.Hwnd, "Str", modeStr, "Ptr", 0)
        } else if ((ctrl.Type = "Edit" && (DllCall("GetWindowLongW", "Ptr", ctrl.Hwnd, "Int", -16, "Int") & 0x4)) || ctrl.Type = "ListBox") {
            ; [scrollbar-classic] Multi-line boxes and lists: the "Explorer" visual style makes Windows draw its own thin scroll bar that
            ; grows arrow buttons (up / down arrows) whenever the mouse is over it, and its box surface is a different grey from ours.
            ; The plain (classic) style has no hover animation, a fixed width for every box and uses our surface colour, and the script
            ; draws the scroll bar itself anyway (PaintUnifiedScrollBars).
            DllCall("uxtheme\SetWindowTheme", "Ptr", ctrl.Hwnd, "Str", "", "Ptr", StrPtr(""))
        } else if (ctrl.Type = "Edit" || ctrl.Type = "ComboBox" || ctrl.Type = "DDL" || ctrl.Type = "Hotkey") {
            if (UI_Custom_Color != "") {
                ; OnCtlColor paints the exact computed surface color. Dark mode: the dark Explorer theme keeps that
                ; (borders are drawn by BoxSubclassProc) and gives dark scrollbars instead of the white classic ones.
                DllCall("uxtheme\SetWindowTheme", "Ptr", ctrl.Hwnd, "Str", darkMode ? "DarkMode_Explorer" : "", "Ptr", darkMode ? 0 : StrPtr(""))
            } else {
                DllCall("uxtheme\SetWindowTheme", "Ptr", ctrl.Hwnd, "Str", cfdStr, "Ptr", 0)
            }
        } else if (ctrl.Type = "Tab3") {
            DllCall("uxtheme\SetWindowTheme", "Ptr", ctrl.Hwnd, "Str", modeStr, "Ptr", 0)
        } else if (ctrl.Type = "ListView") {
            ; dark Explorer theme = dark scrollbars (the table colors / header are still painted by the script)
            DllCall("uxtheme\SetWindowTheme", "Ptr", ctrl.Hwnd, "Str", "", "Ptr", StrPtr(""))    ; [scrollbar-classic] no hover arrows, same width as the text boxes
            ctrl.Opt("c" Format("{:06X}", ThemeTextRgb) " Background" Format("{:06X}", ThemeSurfaceRgb))
            return
        }
        ctrl.SetFont("s9.5 c" txtHex, "Segoe UI")
    }
}

; Group container built from real 1px line controls + a title, so no repaint can make the borders disappear
AddSectionBox(guiObj, x, y, w, h, titleText, darkMode) {
    return SectionBox(guiObj, x, y, w, h, titleText)
}

class SectionBox {
    __New(g, x, y, w, h, titleText) {
        global ThemeTextRgb, ThemeBorderRgb, ThemeBgRgb, SectionTitleHwnds
        ; Modern look: the box outline lines take the window background color, so sections are separated by
        ; spacing and an accent heading instead of a square frame (geometry is kept, so nothing else changes).
        opt := "x" x " y" y " w1 h1 -E0x20000 Background" Format("{:06X}", UI_Modern_Look ? PaintBgRgb() : ThemeBorderRgb)
        this.topL := g.AddProgress(opt)
        this.topR := g.AddProgress(opt)
        this.lft  := g.AddProgress(opt)
        this.rgt  := g.AddProgress(opt)
        this.btm  := g.AddProgress(opt)
        this.title := g.AddText("x" (x + 12) " y" y " w10 h18 +0x100", titleText)
        this.title.SetFont("s9.5 bold c" Format("{:06X}", ThemeTextRgb), "Segoe UI")
        SectionTitleHwnds[this.title.Hwnd] := true
        this.Layout(x, y, w, h)
    }

    Layout(x, y, w, h) {
        label := StrReplace(this.title.Text, "&&", "&")
        ; GUI units to pixels (works for both +DPIScale and -DPIScale windows)
        this.title.Move(, , 100)
        rc := Buffer(16, 0)
        DllCall("GetClientRect", "Ptr", this.title.Hwnd, "Ptr", rc)
        scale := NumGet(rc, 8, "Int") / 100
        ; Width of the bold title text
        hdc := DllCall("GetDC", "Ptr", this.title.Hwnd, "Ptr")
        hFont := SendMessage(0x31, 0, 0, this.title)
        oldFont := DllCall("SelectObject", "Ptr", hdc, "Ptr", hFont, "Ptr")
        size := Buffer(8, 0)
        DllCall("GetTextExtentPoint32W", "Ptr", hdc, "Str", label, "Int", StrLen(label), "Ptr", size)
        DllCall("SelectObject", "Ptr", hdc, "Ptr", oldFont)
        DllCall("ReleaseDC", "Ptr", this.title.Hwnd, "Ptr", hdc)
        tw := Ceil(NumGet(size, 0, "Int") / scale) + 4

        top := y + 8
        this.title.Move(x + 12, y, tw, 18)
        this.topL.Move(x, top, 8, 1)
        this.topR.Move(x + 16 + tw, top, Max(1, w - 16 - tw), 1)
        this.lft.Move(x, top, 1, h - 8)
        this.rgt.Move(x + w - 1, top, 1, h - 8)
        this.btm.Move(x, y + h - 1, w, 1)
    }

    GetPos(&x?, &y?, &w?, &h?) {
        this.lft.GetPos(&lx, &ly, , &lh)
        this.btm.GetPos(, , &bw)
        x := lx, y := ly - 8, w := bw, h := lh + 8
    }

    Move(x?, y?, w?, h?) {
        this.GetPos(&cx, &cy, &cw, &ch)
        this.Layout(x ?? cx, y ?? cy, w ?? cw, h ?? ch)
    }

    Hwnd => this.title.Hwnd
    Type => "SectionBox"

    Text {
        get => this.title.Text
        set {
            this.title.Text := value
            this.Move()
        }
    }

    Visible {
        get => this.title.Visible
        set {
            for part in [this.topL, this.topR, this.lft, this.rgt, this.btm, this.title] {
                part.Visible := value
            }
        }
    }

    Enabled {
        get => this.title.Enabled
        set => this.title.Enabled := value
    }

    Redraw() => this.title.Redraw()
    SetFont(*) => 0
    OnEvent(name, callback) => this.title.OnEvent(name, callback)
}

; ---- moved here from OLED_Engine.ahk ----
; App accent as BGR (0xBBGGRR): custom color or Windows accent, nudged so it stays visible on the current background
GetWindowsAccentColorBGR() {
    global ThemeAccentRgb
    if IsInteger(ThemeAccentRgb) {
        return RgbToBgr(ThemeAccentRgb)
    }
    return GetSystemAccentColorBGR()
}

GetSystemAccentColorBGR() {
    try {
        abgr := RegRead("HKCU\Software\Microsoft\Windows\DWM", "AccentColor")
        return abgr & 0x00FFFFFF
    }
    try {
        argb := RegRead("HKCU\Software\Microsoft\Windows\DWM", "ColorizationColor")
        r := (argb >> 16) & 0xFF
        g := (argb >> 8) & 0xFF
        b := argb & 0xFF
        return (b << 16) | (g << 8) | r
    }
    return 0xD47800
}

ApplyMenuTheme(darkMode) {
    ; [flicker-fix] Apply called this every time. The undocumented uxtheme flush repaints menus / windows (a brief dark flash),
    ; so it only runs when the dark / light mode really changed.
    static lastMode := ""
    if (lastMode !== "" && lastMode = !!darkMode) {
        return
    }
    lastMode := !!darkMode
    try {
        hUx := DllCall("GetModuleHandle", "Str", "uxtheme.dll", "Ptr")
        if !hUx {
            hUx := DllCall("LoadLibrary", "Str", "uxtheme.dll", "Ptr")
        }
        if hUx {
            pSetMode := DllCall("GetProcAddress", "Ptr", hUx, "Ptr", 135, "Ptr")
            pFlush   := DllCall("GetProcAddress", "Ptr", hUx, "Ptr", 136, "Ptr")
            if pSetMode {
                DllCall(pSetMode, "Int", darkMode ? 2 : 3)
            }
            if pFlush {
                DllCall(pFlush)
            }
        }
    }
}

RegisterTip(ctrl, tipText) {
    global HoverTipMap
    if IsObject(ctrl) && (tipText != "") {
        HoverTipMap[ctrl.Hwnd] := tipText
    }
}

RegisterGroupTitleTip(grpCtrl, titleWidthPx, tipText) {
    global GroupTitleTips
    if IsObject(grpCtrl) && (tipText != "") {
        GroupTitleTips.Push({ ctrl: grpCtrl, titleW: titleWidthPx, tip: tipText })
    }
}

; Repaint without wiping the background first (Control.Redraw() erases, which blinks on the themed window)
RedrawNoErase(ctrl) {
    DllCall("RedrawWindow", "Ptr", ctrl.Hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x0401)    ; INVALIDATE | FRAME
}

; [grey-ghost-fix] Plain text labels (Static) are drawn with a transparent background. Repainting them every 10 ms during the fade without
; erasing laid the same text over itself ~13 times, so the label turned bold / white / doubled while it greyed out. Labels now change
; colour in ONE pass and are repainted through the parent window WITH an erase of just their rectangle; only the custom-drawn controls
; (switches, sliders, boxes), which paint into a memory bitmap, still fade.
; [grey-label-fix] A label that is really disabled gets Windows' own disabled-text look: a white copy offset by one pixel under a grey copy,
; which is the bold, doubled, white text seen when settings grey out. Labels are therefore never disabled for real: SetControlsEnabled only
; records "greyed" here and OnCtlColor paints the label in the disabled colour (single, clean text).
UiSoftDisabled(h) {
    d := UiAnimStore().dis
    return d.Has(h) && d[h]
}

IsStaticTextCtl(h) {
    cls := Buffer(128, 0)
    DllCall("GetClassNameW", "Ptr", h, "Ptr", cls, "Int", 64)
    return (StrLower(StrGet(cls, "UTF-16")) = "static")
}

RepaintLabelsClean(hList, now := true) {
    for h in hList {
        parent := DllCall("GetAncestor", "Ptr", h, "UInt", 1, "Ptr")    ; GA_PARENT
        if !parent {
            continue
        }
        rc := Buffer(16, 0)
        DllCall("GetWindowRect", "Ptr", h, "Ptr", rc)
        DllCall("MapWindowPoints", "Ptr", 0, "Ptr", parent, "Ptr", rc, "UInt", 2)    ; screen -> parent client (both corners)
        ; INVALIDATE | ERASE | ALLCHILDREN | UPDATENOW on the label's own rectangle only: background first, then the label on top, in one call
        DllCall("RedrawWindow", "Ptr", parent, "Ptr", rc, "Ptr", 0, "UInt", now ? 0x0185 : 0x0085)    ; now = false: only mark it, the caller paints everything at once
    }
}

SetControlsEnabled(ctrlList, enabled) {
    ; [grey-together] Every linked control changes state in ONE batch and is repainted in ONE pass, so they all grey out (or come back)
    ; at the same moment. The old per-control fade made switches / sliders fade while labels, edits and spin boxes (drawn by Windows)
    ; changed instantly, which is what looked uneven. Nothing paints while the states are being switched (LockWindowUpdate).
    global SettingsGui
    target := !!enabled
    s := UiAnimStore()
    changed := []    ; [hwnd, isLabel]
    hGui := 0
    try hGui := SettingsGui.Hwnd
    locked := false
    for c in ctrlList {
        try {
            h := c.Hwnd
            isLabel := IsStaticTextCtl(h)
            if (isLabel ? (UiSoftDisabled(h) = !target) : (c.Enabled = target)) {
                continue
            }
            vis := DllCall("IsWindowVisible", "Ptr", h, "Int")
            s.inst[h] := true    ; its "en" track jumps straight to the new value
            if (vis && !locked && hGui) {
                locked := !!DllCall("user32\LockWindowUpdate", "Ptr", hGui)
            }
            if isLabel {
                s.dis[h] := !target    ; recorded only: the label itself stays enabled (see UiSoftDisabled)
            } else {
                c.Enabled := target
            }
            if vis {
                changed.Push([h, isLabel])
            }
        }
    }
    if locked {
        DllCall("user32\LockWindowUpdate", "Ptr", 0)
    }
    if (changed.Length = 0) {
        return
    }
    labels := []
    for it in changed {
        if it[2] {
            labels.Push(it[1])
        }
    }
    ; [grey-together-2] Mark every changed control as needing a repaint FIRST (labels with their background, boxes / spin arrows /
    ; switches / sliders with their frame), and only then paint them all in ONE call. Before, each control was painted by its own
    ; UPDATENOW call in turn, so a number box greyed a few frames before its own up / down arrows.
    if (labels.Length > 0) {
        RepaintLabelsClean(labels, false)
    }
    for it in changed {
        if !it[2] {
            DllCall("RedrawWindow", "Ptr", it[1], "Ptr", 0, "Ptr", 0, "UInt", 0x0401)    ; INVALIDATE | FRAME, no paint yet
        }
    }
    if hGui {
        DllCall("RedrawWindow", "Ptr", hGui, "Ptr", 0, "Ptr", 0, "UInt", 0x0180)    ; UPDATENOW | ALLCHILDREN: paints everything marked above in one pass
    }
}
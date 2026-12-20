; ==============================================================================
; WindowChrome.ahk - Minimized "dock" pill for the Settings window
; ------------------------------------------------------------------------------
; Minimize on the Settings window no longer drops it to the taskbar: the window hides and a small pill
; ("OLED Engine (Click to Restore)") fades in at the bottom-left of that monitor's work area, like the demo.
; Clicking the pill brings the window back. The pill is a layered window with per-pixel alpha (anti-aliased, soft shadow,
; colours from the window theme).
;   ChromeMinimizeSettings()   hides Settings and shows the pill (False when the pill could not be built: Windows then minimizes as usual)
;   ChromeRestoreSettings()    fades the pill out and shows Settings again
;   ChromeDockHide()           fades the pill out (the watcher also calls it when Settings is shown another way, e.g. from the tray, or closed)
; The OnMessage(...) registrations (OnChromeSysCommand, OnChromeDockClick, OnChromeDockCursor) stay in OLED_Engine.ahk.
; Every function declares the globals it uses and keeps its own static state, so nothing depends on where this file is included.
; ==============================================================================

ChromeDockState() {
    static st := Map("gui", "", "hwnd", 0, "hdc", 0, "hbm", 0, "oldBm", 0, "w", 0, "h", 0, "pad", 0, "pillH", 0, "sig", "", "s", 1
        , "x", 0, "baseY", 0, "p", 0.0, "target", 0, "running", false, "lastT", 0)
    return st
}

; Settings: Minimize -> dock pill
OnChromeSysCommand(wParam, lParam, msg, hwnd) {
    global SettingsGui
    if (!IsSet(SettingsGui) || !IsObject(SettingsGui) || hwnd != SettingsGui.Hwnd) {
        return
    }
    if ((wParam & 0xFFF0) != 0xF020) {    ; SC_MINIMIZE
        return
    }
    try {
        if ChromeMinimizeSettings() {
            return 0
        }
    }
}

ChromeMinimizeSettings() {
    global SettingsGui
    if (!IsSet(SettingsGui) || !IsObject(SettingsGui)) {
        return false
    }
    global Hide_Tray_Icon
    if (IsSet(Hide_Tray_Icon) && Hide_Tray_Icon) {    ; no tray icon to restore from: let Windows minimize normally
        return false
    }
    try FloatTipHide()
    SettingsGui.Hide()    ; minimize = hide to the tray; the tray icon / menu opens Settings again. No pill on screen any more.
    return true
}

ChromeRestoreSettings() {
    global SettingsGui
    SetTimer(ChromeDockWatch, 0)
    ChromeDockHide()
    if (IsSet(SettingsGui) && IsObject(SettingsGui)) {
        try ShowWithFade(SettingsGui, "", 110)
    }
}

; While the pill is up: if Settings is shown again by something else (tray, hotkey) or was closed, the pill goes away
ChromeDockWatch() {
    global SettingsGui
    st := ChromeDockState()
    if (st["target"] = 0) {
        SetTimer(ChromeDockWatch, 0)
        return
    }
    gone := true
    try gone := (!IsSet(SettingsGui) || !IsObject(SettingsGui) || DllCall("IsWindowVisible", "Ptr", SettingsGui.Hwnd, "Int"))
    if gone {
        SetTimer(ChromeDockWatch, 0)
        ChromeDockHide()
    }
}

; Click on the pill
OnChromeDockClick(wParam, lParam, msg, hwnd) {
    st := ChromeDockState()
    if (!st["hwnd"] || hwnd != st["hwnd"] || st["target"] != 1) {
        return
    }
    SetTimer(ChromeRestoreSettings, -1)    ; after this message has finished
    return 0
}

; Hand cursor over the pill
OnChromeDockCursor(wParam, lParam, msg, hwnd) {
    st := ChromeDockState()
    if (!st["hwnd"] || hwnd != st["hwnd"]) {
        return
    }
    DllCall("SetCursor", "Ptr", DllCall("LoadCursorW", "Ptr", 0, "Ptr", 32649, "Ptr"))    ; IDC_HAND
    return 1
}

; Monitor under a window: DPI scale (1.0 = 96 dpi) and work area
ChromeMonitor(hwnd) {
    hMon := DllCall("MonitorFromWindow", "Ptr", hwnd, "UInt", 2, "Ptr")
    dpiX := 96
    dpiY := 96
    try DllCall("shcore\GetDpiForMonitor", "Ptr", hMon, "Int", 0, "UInt*", &dpiX, "UInt*", &dpiY, "Int")
    if (dpiX < 96) {
        dpiX := 96
    }
    wl := 0
    wt := 0
    wr := A_ScreenWidth
    wb := A_ScreenHeight
    mi := Buffer(40, 0)
    NumPut("UInt", 40, mi, 0)
    if DllCall("GetMonitorInfoW", "Ptr", hMon, "Ptr", mi.Ptr) {
        wl := NumGet(mi, 20, "Int")
        wt := NumGet(mi, 24, "Int")
        wr := NumGet(mi, 28, "Int")
        wb := NumGet(mi, 32, "Int")
    }
    return { s: dpiX / 96, wl: wl, wt: wt, wr: wr, wb: wb }
}

ChromeDockShow(refHwnd) {
    st := ChromeDockState()
    try {
        mon := ChromeMonitor(refHwnd)
        if !ChromeDockBuild(st, mon.s) {
            return false
        }
        st["x"] := mon.wl + Round(16 * mon.s) - st["pad"]
        st["baseY"] := mon.wb - Round(16 * mon.s) - st["pillH"] - st["pad"]
        if (st["p"] <= 0) {
            slide := Round(14 * st["s"])
            ChromeDockPaint(st, 0, slide)
            DllCall("SetWindowPos", "Ptr", st["hwnd"], "Ptr", -1, "Int", st["x"], "Int", st["baseY"] + slide, "Int", st["w"], "Int", st["h"], "UInt", 0x10 | 0x40)    ; TOPMOST, NOACTIVATE | SHOWWINDOW
        }
        st["target"] := 1
        ChromeDockTimerStart(st)
        return true
    } catch {
        return false
    }
}

ChromeDockHide() {
    st := ChromeDockState()
    if (!st["hwnd"] || (st["p"] <= 0 && st["target"] = 0)) {
        return
    }
    st["target"] := 0
    ChromeDockTimerStart(st)
}

; Draws the pill into a 32-bit bitmap (anti-aliased, with a soft shadow) and keeps it for the fade / slide.
; Rebuilt only when the theme colours or the DPI change. Returns False when GDI+ is not available.
ChromeDockBuild(st, s) {
    global ThemeSurfaceRgb, ThemeTextRgb, ThemeAccentRgb
    if (!IsSet(ThemeSurfaceRgb) || !IsSet(ThemeTextRgb) || !IsSet(ThemeAccentRgb) || !ChromeGdip()) {
        return false
    }
    bg := MixRgb(ThemeSurfaceRgb, ThemeTextRgb, 0.06)
    edge := MixRgb(bg, ThemeAccentRgb, 0.55)
    dpi := Round(s * 96)
    sig := bg "|" ThemeTextRgb "|" ThemeAccentRgb "|" dpi
    if (IsObject(st["gui"]) && st["hdc"] && st["sig"] = sig) {
        return true
    }
    label := "OLED Engine (Click to Restore)"

    ; text size
    hdcScr := DllCall("GetDC", "Ptr", 0, "Ptr")
    fam := 0
    font := 0
    fmt := 0
    gM := 0
    DllCall("gdiplus\GdipCreateFontFamilyFromName", "WStr", "Segoe UI", "Ptr", 0, "Ptr*", &fam)
    DllCall("gdiplus\GdipCreateFont", "Ptr", fam, "Float", 12 * s, "Int", 1, "Int", 2, "Ptr*", &font)    ; bold, size in pixels
    DllCall("gdiplus\GdipCreateStringFormat", "Int", 0x1000, "UShort", 0, "Ptr*", &fmt)    ; no wrap
    DllCall("gdiplus\GdipSetStringFormatLineAlign", "Ptr", fmt, "Int", 1)    ; centered vertically
    DllCall("gdiplus\GdipCreateFromHDC", "Ptr", hdcScr, "Ptr*", &gM)
    lay := Buffer(16, 0)
    NumPut("Float", 1000, "Float", 100, lay, 8)
    bnd := Buffer(16, 0)
    DllCall("gdiplus\GdipMeasureString", "Ptr", gM, "WStr", label, "Int", -1, "Ptr", font, "Ptr", lay, "Ptr", fmt, "Ptr", bnd, "Ptr", 0, "Ptr", 0)
    textW := Ceil(NumGet(bnd, 8, "Float")) + 2
    DllCall("gdiplus\GdipDeleteGraphics", "Ptr", gM)
    DllCall("ReleaseDC", "Ptr", 0, "Ptr", hdcScr)
    if (textW < 20) {
        DllCall("gdiplus\GdipDeleteStringFormat", "Ptr", fmt)
        DllCall("gdiplus\GdipDeleteFont", "Ptr", font)
        DllCall("gdiplus\GdipDeleteFontFamily", "Ptr", fam)
        return false
    }

    ; geometry: pill + room around it for the shadow
    pillH := Round(32 * s)
    padX := Round(14 * s)
    dot := Round(8 * s)
    gap := Round(8 * s)
    pillW := 2 + 2 * padX + dot + gap + textW
    pad := Round(18 * s)
    W := pillW + 2 * pad
    H := pillH + 2 * pad

    ; 32-bit top-down bitmap the pill is drawn into
    hdcScr := DllCall("GetDC", "Ptr", 0, "Ptr")
    hdc := DllCall("CreateCompatibleDC", "Ptr", hdcScr, "Ptr")
    bmi := Buffer(40, 0)
    NumPut("UInt", 40, "Int", W, "Int", -H, "UShort", 1, "UShort", 32, bmi)
    bits := 0
    hbm := DllCall("CreateDIBSection", "Ptr", hdcScr, "Ptr", bmi, "UInt", 0, "Ptr*", &bits, "Ptr", 0, "UInt", 0, "Ptr")
    DllCall("ReleaseDC", "Ptr", 0, "Ptr", hdcScr)
    if (!hbm || !bits) {
        DllCall("DeleteDC", "Ptr", hdc)
        return false
    }
    oldBm := DllCall("SelectObject", "Ptr", hdc, "Ptr", hbm, "Ptr")

    bmp := 0
    gfx := 0
    DllCall("gdiplus\GdipCreateBitmapFromScan0", "Int", W, "Int", H, "Int", W * 4, "Int", 0xE200B, "Ptr", bits, "Ptr*", &bmp)    ; 32bppPARGB over our own memory
    if bmp {
        DllCall("gdiplus\GdipGetImageGraphicsContext", "Ptr", bmp, "Ptr*", &gfx)
    }
    if gfx {
        DllCall("gdiplus\GdipSetSmoothingMode", "Ptr", gfx, "Int", 4)
        DllCall("gdiplus\GdipSetTextRenderingHint", "Ptr", gfx, "Int", 4)
        DllCall("gdiplus\GdipGraphicsClear", "Ptr", gfx, "UInt", 0x00000000)
        off := Round(5 * s)
        Loop 7 {    ; soft shadow: stacked, slightly growing translucent pills
            e := A_Index * 1.6 * s
            ChromeFillPill(gfx, (10 << 24), pad - e, pad - e + off, pillW + 2 * e, pillH + 2 * e)
        }
        ChromeFillPill(gfx, 0xFF000000 | edge, pad, pad, pillW, pillH)
        ChromeFillPill(gfx, 0xFF000000 | bg, pad + 1, pad + 1, pillW - 2, pillH - 2)
        brDot := 0
        DllCall("gdiplus\GdipCreateSolidFill", "UInt", 0xFF000000 | ThemeAccentRgb, "Ptr*", &brDot)
        DllCall("gdiplus\GdipFillEllipse", "Ptr", gfx, "Ptr", brDot, "Float", pad + 1 + padX, "Float", pad + (pillH - dot) / 2, "Float", dot, "Float", dot)
        DllCall("gdiplus\GdipDeleteBrush", "Ptr", brDot)
        brTxt := 0
        DllCall("gdiplus\GdipCreateSolidFill", "UInt", 0xFF000000 | ThemeTextRgb, "Ptr*", &brTxt)
        rf := Buffer(16, 0)
        NumPut("Float", pad + 1 + padX + dot + gap, "Float", pad, "Float", textW + 8, "Float", pillH, rf)
        DllCall("gdiplus\GdipDrawString", "Ptr", gfx, "WStr", label, "Int", -1, "Ptr", font, "Ptr", rf, "Ptr", fmt, "Ptr", brTxt)
        DllCall("gdiplus\GdipDeleteBrush", "Ptr", brTxt)
        DllCall("gdiplus\GdipFlush", "Ptr", gfx, "Int", 1)
        DllCall("gdiplus\GdipDeleteGraphics", "Ptr", gfx)
    }
    if bmp {
        DllCall("gdiplus\GdipDisposeImage", "Ptr", bmp)    ; the pixels stay in our bitmap
    }
    DllCall("gdiplus\GdipDeleteStringFormat", "Ptr", fmt)
    DllCall("gdiplus\GdipDeleteFont", "Ptr", font)
    DllCall("gdiplus\GdipDeleteFontFamily", "Ptr", fam)
    if !gfx {
        DllCall("SelectObject", "Ptr", hdc, "Ptr", oldBm)
        DllCall("DeleteObject", "Ptr", hbm)
        DllCall("DeleteDC", "Ptr", hdc)
        return false
    }

    ; swap in the new bitmap, release the old one
    if st["hdc"] {
        DllCall("SelectObject", "Ptr", st["hdc"], "Ptr", st["oldBm"])
        DllCall("DeleteObject", "Ptr", st["hbm"])
        DllCall("DeleteDC", "Ptr", st["hdc"])
    }
    st["hdc"] := hdc
    st["hbm"] := hbm
    st["oldBm"] := oldBm
    st["w"] := W
    st["h"] := H
    st["pad"] := pad
    st["pillH"] := pillH
    st["s"] := s
    st["sig"] := sig
    if !IsObject(st["gui"]) {
        g := Gui("-Caption +ToolWindow +AlwaysOnTop -DPIScale +E0x80000 +E0x08000000")    ; layered, never takes focus
        st["gui"] := g
        st["hwnd"] := g.Hwnd
    }
    return true
}

; A pill (half circles on both ends) filled with an ARGB colour
ChromeFillPill(gfx, argb, x, y, w, h) {
    br := 0
    DllCall("gdiplus\GdipCreateSolidFill", "UInt", argb, "Ptr*", &br)
    if !br {
        return
    }
    path := 0
    DllCall("gdiplus\GdipCreatePath", "Int", 0, "Ptr*", &path)
    DllCall("gdiplus\GdipAddPathArc", "Ptr", path, "Float", x, "Float", y, "Float", h, "Float", h, "Float", 90, "Float", 180)
    DllCall("gdiplus\GdipAddPathArc", "Ptr", path, "Float", x + w - h, "Float", y, "Float", h, "Float", h, "Float", 270, "Float", 180)
    DllCall("gdiplus\GdipClosePathFigure", "Ptr", path)
    DllCall("gdiplus\GdipFillPath", "Ptr", gfx, "Ptr", br, "Ptr", path)
    DllCall("gdiplus\GdipDeletePath", "Ptr", path)
    DllCall("gdiplus\GdipDeleteBrush", "Ptr", br)
}

; Puts the pill on screen at the given opacity (0-255) and vertical offset (px below its resting place)
ChromeDockPaint(st, alpha, yoff) {
    pt := Buffer(8, 0)
    NumPut("Int", st["x"], "Int", Round(st["baseY"] + yoff), pt)
    sz := Buffer(8, 0)
    NumPut("Int", st["w"], "Int", st["h"], sz)
    src := Buffer(8, 0)
    bl := Buffer(4, 0)
    NumPut("UChar", 0, "UChar", 0, "UChar", alpha, "UChar", 1, bl)    ; AC_SRC_OVER, flags, opacity, AC_SRC_ALPHA
    DllCall("UpdateLayeredWindow", "Ptr", st["hwnd"], "Ptr", 0, "Ptr", pt, "Ptr", sz, "Ptr", st["hdc"], "Ptr", src, "UInt", 0, "Ptr", bl, "UInt", 2)
}

; Animation clock: milliseconds from the high-resolution counter
ChromeNowMs() {
    static freq := 0
    if !freq {
        DllCall("QueryPerformanceFrequency", "Int64*", &freq)
    }
    c := 0
    DllCall("QueryPerformanceCounter", "Int64*", &c)
    return c * 1000 / freq
}

ChromeDockTimerStart(st) {
    if st["running"] {
        return
    }
    st["running"] := true
    try DllCall("winmm\timeBeginPeriod", "UInt", 1)
    st["lastT"] := ChromeNowMs()
    SetTimer(ChromeDockTick, 10)
}

ChromeDockTimerStop(st) {
    SetTimer(ChromeDockTick, 0)
    if st["running"] {
        st["running"] := false
        try DllCall("winmm\timeEndPeriod", "UInt", 1)
    }
}

; One animation step: fade + a short slide up (show, ~170 ms) or back down (hide, ~120 ms), time based
ChromeDockTick() {
    st := ChromeDockState()
    try {
        now := ChromeNowMs()
        dt := now - st["lastT"]
        st["lastT"] := now
        if (dt < 1 || dt > 100) {
            dt := 10
        }
        p := st["p"]
        t := st["target"]
        if (p != t) {
            step := dt / ((t > p) ? 170 : 120)
            p := (p < t) ? Min(t, p + step) : Max(t, p - step)
            st["p"] := p
        }
        e := p * p * (3 - 2 * p)
        ChromeDockPaint(st, Round(255 * e), (1 - e) * 14 * st["s"])
        if (p = t) {
            ChromeDockTimerStop(st)
            if (t = 0) {
                DllCall("ShowWindow", "Ptr", st["hwnd"], "Int", 0)
            }
        }
    } catch {
        ChromeDockTimerStop(st)
    }
}

; Starts GDI+ once for this file (own token, kept for the life of the script); False when it cannot start
ChromeGdip() {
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

; ==============================================================================
; FloatTip.ahk - Themed floating hover tooltip for the Settings window and the other OLED Engine windows
; ------------------------------------------------------------------------------
; Replaces the plain Windows ToolTip() bubble with one that follows the window theme (palette from Theme.ahk), has rounded
; corners, wraps at 300 px and fades in / out. The first bubble appears ~150 ms after the pointer settles on a control; while a
; bubble is showing (or just faded), moving to the next control swaps its text at once. The bubble eases after the pointer.
; It is click-through and never takes focus, so it cannot interfere with the controls.
;   FloatTipShow(text)   shows / swaps the bubble next to the pointer (called when the hovered control changes)
;   FloatTipHide()       cancels a pending bubble and fades the visible one out
; Called from PollHoverTooltipInner and the close handlers (OLED_Engine.ahk, OledCare.ahk).
; Every function declares the globals it uses and keeps its own static state, so nothing depends on where this file is included.
; ==============================================================================

FloatTipState() {
    static st := Map("gui", "", "panel", "", "label", "", "sig", "", "text", "", "pending", false, "alpha", 0, "target", 0
        , "fallback", false, "lastHide", 0, "x", 0, "y", 0, "rx", 0, "ry", 0, "w", 0, "h", 0, "running", false, "lastT", 0)
    return st
}

FloatTipShow(text) {
    if (text = "") {
        FloatTipHide()
        return
    }
    st := FloatTipState()
    st["text"] := text
    st["pending"] := true
    if (st["alpha"] > 0 || A_TickCount - st["lastHide"] < 350) {    ; already showing or just faded: swap at once, no new delay
        SetTimer(FloatTipReveal, 0)
        FloatTipReveal()
    } else {
        SetTimer(FloatTipReveal, -150)
    }
}

FloatTipHide() {
    st := FloatTipState()
    st["pending"] := false
    st["text"] := ""
    SetTimer(FloatTipReveal, 0)
    if st["fallback"] {
        st["fallback"] := false
        try ToolTip()
    }
    if (!IsObject(st["gui"]) || (st["alpha"] = 0 && st["target"] = 0)) {
        return
    }
    st["lastHide"] := A_TickCount
    st["target"] := 0
    FloatTipTimerStart(st)
}

FloatTipReveal() {
    st := FloatTipState()
    if !st["pending"] {
        return
    }
    st["pending"] := false
    try {
        FloatTipRender(st["text"])
    } catch as e {
        st["fallback"] := true    ; the themed bubble failed: show the plain tooltip plus the error so nothing is lost and the cause is visible
        try ToolTip(st["text"] "`n[FloatTip error: " e.Message " | line " e.Line "]")
    }
}

; Monitor under the pointer: DPI scale (1.0 = 96 dpi) and work area
FloatTipMonitor(cx, cy, &s, &wl, &wt, &wr, &wb) {
    hMon := DllCall("MonitorFromPoint", "Int64", (cx & 0xFFFFFFFF) | (cy << 32), "UInt", 2, "Ptr")
    dpiX := 96
    dpiY := 96
    try DllCall("shcore\GetDpiForMonitor", "Ptr", hMon, "Int", 0, "UInt*", &dpiX, "UInt*", &dpiY, "Int")
    if (dpiX < 96) {
        dpiX := 96
    }
    s := dpiX / 96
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
}

; Where the bubble wants to sit for a pointer position: right / below it, flipped left / above near the monitor edge
FloatTipPlace(cx, cy, w, h, s, wl, wt, wr, wb, &x, &y) {
    x := cx + Round(12 * s)
    y := cy + Round(16 * s)
    edgePad := Round(8 * s)
    if (x + w > wr - edgePad) {
        x := cx - w - Round(12 * s)
    }
    if (y + h > wb - edgePad) {
        y := cy - h - Round(10 * s)
    }
    x := Max(wl + edgePad, Min(x, wr - w - edgePad))
    y := Max(wt + edgePad, Min(y, wb - h - edgePad))
}

; Measures the text, sizes the bubble and starts the fade-in (fresh) or resizes it in place (already showing)
FloatTipRender(text) {
    global ThemeSurfaceRgb, ThemeTextRgb
    st := FloatTipState()
    if (text = "" || !IsSet(ThemeSurfaceRgb) || !IsSet(ThemeTextRgb)) {
        return
    }
    pt := Buffer(8, 0)
    if !DllCall("GetCursorPos", "Ptr", pt.Ptr) {
        return
    }
    cx := NumGet(pt, 0, "Int")
    cy := NumGet(pt, 4, "Int")
    s := 1
    wl := 0
    wt := 0
    wr := 0
    wb := 0
    FloatTipMonitor(cx, cy, &s, &wl, &wt, &wr, &wb)
    dpiX := Round(s * 96)

    bg := MixRgb(ThemeSurfaceRgb, ThemeTextRgb, 0.06)
    fg := ThemeTextRgb
    edge := MixRgb(bg, ThemeTextRgb, 0.24)
    sig := bg "|" fg "|" dpiX
    if (!IsObject(st["gui"]) || st["sig"] != sig) {
        FloatTipBuild(st, bg, fg, edge, dpiX)
        st["sig"] := sig
    }
    g := st["gui"]
    label := st["label"]
    panel := st["panel"]

    padX := Round(10 * s)
    padY := Round(6 * s)
    label.Text := text
    size := FloatTipMeasure(label, text, Round(300 * s) - 2 * padX - 2)
    textW := size[1] + 2    ; 2 px slack so ClearType rounding never wraps the last word
    textH := size[2]
    totalW := textW + 2 * padX + 2
    totalH := textH + 2 * padY + 2
    panel.Move(0, 0, totalW, totalH)
    label.Move(padX + 1, padY + 1, textW, textH)
    st["w"] := totalW
    st["h"] := totalH

    hwnd := g.Hwnd
    if (st["alpha"] > 0) {
        ; already showing (or still fading out): keep the current spot, resize in place, the follow step glides it to the new pointer
        DllCall("SetWindowPos", "Ptr", hwnd, "Ptr", 0, "Int", 0, "Int", 0, "Int", totalW, "Int", totalH, "UInt", 0x2 | 0x4 | 0x10)    ; NOMOVE | NOZORDER | NOACTIVATE
    } else {
        x := 0
        y := 0
        FloatTipPlace(cx, cy, totalW, totalH, s, wl, wt, wr, wb, &x, &y)
        st["x"] := x
        st["y"] := y
        st["rx"] := x
        st["ry"] := y
        DllCall("SetLayeredWindowAttributes", "Ptr", hwnd, "UInt", 0, "UChar", 0, "UInt", 2)    ; LWA_ALPHA, fully clear before it is shown
        DllCall("SetWindowPos", "Ptr", hwnd, "Ptr", -1, "Int", x, "Int", y, "Int", totalW, "Int", totalH, "UInt", 0x10 | 0x40)    ; TOPMOST, NOACTIVATE | SHOWWINDOW
    }
    cornerPref := 2    ; DWMWCP_ROUND (use 3 for DWMWCP_ROUNDSMALL)
    DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd, "UInt", 33, "Int*", cornerPref, "UInt", 4)
    borderRef := ((edge & 0xFF) << 16) | (edge & 0xFF00) | ((edge >> 16) & 0xFF)    ; RGB -> COLORREF (BGR)
    DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd, "UInt", 34, "UInt*", borderRef, "UInt", 4)
    st["target"] := 255
    FloatTipTimerStart(st)
}

; Builds the bubble: a 1 px border color behind a filled panel and a text label on top (rebuilt when the theme or DPI changes)
FloatTipBuild(st, bg, fg, edge, dpi) {
    FloatTipTimerStop(st)
    old := st["gui"]
    st["gui"] := ""
    st["alpha"] := 0
    st["target"] := 0
    if IsObject(old) {
        try old.Destroy()
    }
    g := Gui("-Caption +ToolWindow +AlwaysOnTop -DPIScale +E0x80000 +E0x20 +E0x08000000")    ; layered, click-through, no-activate
    g.MarginX := 0
    g.MarginY := 0
    g.BackColor := Format("{:06X}", edge)
    g.SetFont("s" Round(9 * dpi / A_ScreenDPI, 2) " c" Format("{:06X}", fg), "Segoe UI")
    bgHex := Format("{:06X}", bg)
    panel := g.AddText("x0 y0 w10 h10 Background" bgHex)
    label := g.AddText("x0 y0 w10 h10 +0x80 Background" bgHex, " ")    ; 0x80 = SS_NOPREFIX: "&" is shown as is
    DllCall("SetLayeredWindowAttributes", "Ptr", g.Hwnd, "UInt", 0, "UChar", 0, "UInt", 2)
    st["gui"] := g
    st["panel"] := panel
    st["label"] := label
}

; Size the text needs when wrapped at maxW pixels, measured with the label's own font. Returns [width, height]
FloatTipMeasure(ctrl, text, maxW) {
    hwnd := ctrl.Hwnd
    hdc := DllCall("GetDC", "Ptr", hwnd, "Ptr")
    if !hdc {
        return [maxW, 20]
    }
    hFont := SendMessage(0x31, 0, 0, ctrl)    ; WM_GETFONT
    oldFont := hFont ? DllCall("SelectObject", "Ptr", hdc, "Ptr", hFont, "Ptr") : 0
    rc := Buffer(16, 0)
    NumPut("Int", maxW, rc, 8)
    DllCall("DrawTextW", "Ptr", hdc, "Str", text, "Int", -1, "Ptr", rc.Ptr, "UInt", 0x400 | 0x10 | 0x800)    ; DT_CALCRECT | DT_WORDBREAK | DT_NOPREFIX
    if oldFont {
        DllCall("SelectObject", "Ptr", hdc, "Ptr", oldFont, "Ptr")
    }
    DllCall("ReleaseDC", "Ptr", hwnd, "Ptr", hdc)
    return [NumGet(rc, 8, "Int") - NumGet(rc, 0, "Int"), NumGet(rc, 12, "Int") - NumGet(rc, 4, "Int")]
}

; Animation clock: milliseconds from the high-resolution counter
FloatTipNowMs() {
    static freq := 0
    if !freq {
        DllCall("QueryPerformanceFrequency", "Int64*", &freq)
    }
    c := 0
    DllCall("QueryPerformanceCounter", "Int64*", &c)
    return c * 1000 / freq
}

; The animation timer ticks every 10 ms (~100 fps) with the system timer raised to 1 ms, and only while a bubble is visible or fading
FloatTipTimerStart(st) {
    if st["running"] {
        return
    }
    st["running"] := true
    st["lastT"] := FloatTipNowMs()
    SetTimer(FloatTipTick, 1, 100)    ; [vsync] runs once per DWM frame via DwmFlush() below
}

FloatTipTimerStop(st) {
    SetTimer(FloatTipTick, 0)
    if st["running"] {
        st["running"] := false
    }
}

; One animation step synced to the compositor's vertical blank
FloatTipTick() {
    st := FloatTipState()
    g := st["gui"]
    if !IsObject(g) {
        FloatTipTimerStop(st)
        return
    }
    try {
        DllCall("dwmapi\DwmFlush")    ; wait for the next display frame before sampling cursor and moving
        now := FloatTipNowMs()
        dt := now - st["lastT"]
        st["lastT"] := now
        if (dt < 1 || dt > 100) {
            dt := 10
        }
        a := st["alpha"]
        t := st["target"]
        if (a != t) {
            step := Max(1, Round(3.1 * dt))
            a := (a < t) ? Min(t, a + step) : Max(t, a - step)
            st["alpha"] := a
            DllCall("SetLayeredWindowAttributes", "Ptr", g.Hwnd, "UInt", 0, "UChar", a, "UInt", 2)
        }
        if (t = 0 && a = 0) {
            FloatTipTimerStop(st)
            DllCall("ShowWindow", "Ptr", g.Hwnd, "Int", 0)
            return
        }
        if (t = 255) {
            FloatTipFollow(st, g.Hwnd, dt)
        }
    } catch {
        FloatTipTimerStop(st)
    }
}

; Eases the bubble toward where it wants to be (next to the pointer); the position is kept as a fraction so slow glides stay smooth
FloatTipFollow(st, hwnd, dt) {
    static pt := Buffer(8, 0)    ; [fps] one reused buffer instead of a new one every 10 ms
    if !DllCall("GetCursorPos", "Ptr", pt.Ptr) {
        return
    }
    cx := NumGet(pt, 0, "Int")
    cy := NumGet(pt, 4, "Int")
    static cs := 1, cl := 0, ct := 0, cr := 0, cb := 0, have := false    ; [fps] monitor info is cached: 3 API calls per tick are only needed when the pointer changes monitor
    if (!have || cx < cl || cx >= cr || cy < ct || cy >= cb) {
        FloatTipMonitor(cx, cy, &cs, &cl, &ct, &cr, &cb)
        have := true
    }
    s := cs, wl := cl, wt := ct, wr := cr, wb := cb
    tx := 0
    ty := 0
    FloatTipPlace(cx, cy, st["w"], st["h"], s, wl, wt, wr, wb, &tx, &ty)
 st["x"] := tx
    st["y"] := ty
    if (tx = st["rx"] && ty = st["ry"]) {
        return
    }
    st["rx"] := tx
    st["ry"] := ty
    DllCall("SetWindowPos", "Ptr", hwnd, "Ptr", 0, "Int", tx, "Int", ty, "Int", 0, "Int", 0, "UInt", 0x1 | 0x4 | 0x10 | 0x400)    ; NOSIZE | NOZORDER | NOACTIVATE | NOSENDCHANGING
}
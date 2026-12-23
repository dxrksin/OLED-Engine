; ==============================================================================
; MonitorSwitcher.ahk  -  one "Monitors" tab with a sliding selector; right-click a screen to rename / mark OLED
; Every monitor's controls are built on tab 1; only the selected set is shown.
; ==============================================================================

MonSw() {
    static s := {pages: Map(), shown: Map(), seen: Map(), names: Map(), oled: Map(), ids: Map(), order: [], sel: 0
        , pic: 0, pos: 1.0, from: 1.0, to: 1}
    return s
}

MonSwReset(g) {
    s := MonSw()
    for m in [s.pages, s.shown, s.seen, s.names, s.oled, s.ids]
        m.Clear()
    s.pic := 0
    s.order := []
    for c in g
        s.seen[c.Hwnd] := true
}

; Call right after a monitor page is built: everything new belongs to that monitor.
MonSwCapture(g, mIdx) {
    s := MonSw()
    list := []
    for c in g {
        if !s.seen.Has(c.Hwnd) {
            s.seen[c.Hwnd] := true
            list.Push(c)
        }
    }
    s.pages[mIdx] := list
    s.order.Push(mIdx)
}

; Hardware path of the screen, so a name follows the monitor when Windows renumbers.
MonSwHardwareId(mIdx) {
    try {
        dev := Buffer(840, 0)
        NumPut("UInt", 840, dev)
        if DllCall("user32\EnumDisplayDevicesW", "Str", MonitorGetName(mIdx), "UInt", 0, "Ptr", dev, "UInt", 1) {
            id := StrGet(dev.Ptr + 328, 128, "UTF-16")
            if (id != "")
                return id
        }
    }
    return "Monitor" mIdx
}

MonSwLabel(mIdx) {
    s := MonSw()
    name := s.names[mIdx]
    txt := name != "" ? mIdx " · " name : "Monitor " mIdx
    if s.oled[mIdx]
        txt .= " · OLED"
    return txt
}

MonSwRgbBgr(rgb) {
    return ((rgb & 0xFF) << 16) | (rgb & 0xFF00) | ((rgb >> 16) & 0xFF)
}

; Repaints the selector (the drawing itself is OnMonSwDraw).
MonSwRender() {
    s := MonSw()
    if (s.pic && DllCall("IsWindow", "Ptr", s.pic.Hwnd))
        DllCall("InvalidateRect", "Ptr", s.pic.Hwnd, "Ptr", 0, "Int", 0)
}

; Painted the same way as the SDR | HDR switch: a normal button drawn straight onto its own surface, flat track,
; inset thumb and Windows text, so there is no in-between bitmap to soften it.
OnMonSwDraw(ctrl, lParam) {
    global UI_Dark_Mode, ThemeAccentRgb
    static nmh := (A_PtrSize = 8) ? 24 : 12
    if (NumGet(lParam + nmh, 0, "UInt") != 0x00000001)    ; CDDS_PREPAINT
        return 0
    s := MonSw()
    count := s.order.Length
    if !count
        return 0
    hdcOff := nmh + A_PtrSize, rcOff := hdcOff + A_PtrSize
    hdc := NumGet(lParam, hdcOff, "Ptr")
    l := NumGet(lParam, rcOff, "Int"), t := NumGet(lParam, rcOff + 4, "Int")
    r := NumGet(lParam, rcOff + 8, "Int"), b := NumGet(lParam, rcOff + 12, "Int")
    bp := ""
    hdc := BufferedPaintBegin(hdc, l, t, r, b, &bp)
    if bp.mem
        l := 0, t := 0, r := bp.w, b := bp.h
    bgRc := Buffer(16, 0)
    NumPut("Int", l, "Int", t, "Int", r, "Int", b, bgRc)
    brush := DllCall("CreateSolidBrush", "UInt", RgbToBgr(PaintBgRgb(ctrl.Hwnd)), "Ptr")
    DllCall("FillRect", "Ptr", hdc, "Ptr", bgRc, "Ptr", brush)
    DllCall("DeleteObject", "Ptr", brush)

    w := r - l, h := b - t
    segW := (w - 4) / count
    GdipStart()
    gfx := 0
    DllCall("gdiplus\GdipCreateFromHDC", "Ptr", hdc, "Ptr*", &gfx)
    DllCall("gdiplus\GdipSetSmoothingMode", "Ptr", gfx, "Int", 4)
    GdipFillPill(gfx, l, t, w, h, UI_Dark_Mode ? 0xFF2B2B30 : 0xFFE4E6EB)
    GdipFillPill(gfx, Round(l + 2 + (s.pos - 1) * segW), t + 2, Round(segW), h - 4, 0xFF000000 | ThemeAccentRgb)
    DllCall("gdiplus\GdipDeleteGraphics", "Ptr", gfx)

    lum := 0.299 * (ThemeAccentRgb >> 16 & 255) + 0.587 * (ThemeAccentRgb >> 8 & 255) + 0.114 * (ThemeAccentRgb & 255)
    onAccent := lum > 150 ? 0x000000 : 0xFFFFFF
    muted := UI_Dark_Mode ? 0x9A9A9A : 0x6B6B6B
    hFont := DllCall("SendMessage", "Ptr", ctrl.Hwnd, "UInt", 0x0031, "Ptr", 0, "Ptr", 0, "Ptr")
    oldFont := hFont ? DllCall("SelectObject", "Ptr", hdc, "Ptr", hFont, "Ptr") : 0
    DllCall("SetBkMode", "Ptr", hdc, "Int", 1)
    rc := Buffer(16, 0)
    for i, mIdx in s.order {
        x := l + 2 + (i - 1) * segW
        NumPut("Int", Round(x) + 6, "Int", t, "Int", Round(x + segW) - 6, "Int", b, rc)
        col := Abs(s.pos - i) < 0.5 ? onAccent : muted    ; follows the highlight as it slides
        DllCall("SetTextColor", "Ptr", hdc, "UInt", MonSwRgbBgr(col))
        DllCall("DrawTextW", "Ptr", hdc, "Str", MonSwLabel(mIdx), "Int", -1, "Ptr", rc, "UInt", 0x8825)
    }
    if oldFont
        DllCall("SelectObject", "Ptr", hdc, "Ptr", oldFont)
    BufferedPaintEnd(bp)
    return 0x00000004    ; CDRF_SKIPDEFAULT
}

; Plays the slide right away, painting each frame immediately. A timer and normal repaint messages could be held
; back by the script's other timers, so the highlight moved long after the page had already switched.
MonSwAnimate() {
    static run := 0
    s := MonSw()
    mine := ++run, pic := s.pic, t0 := A_TickCount
    Loop {
        if (mine != run || s.pic != pic || !pic || !DllCall("IsWindow", "Ptr", pic.Hwnd))
            return    ; clicked again, or Settings was closed / rebuilt
        p := Min(1.0, (A_TickCount - t0) / 160)
        s.pos := s.from + (s.to - s.from) * (1 - (1 - p) ** 3)    ; ease-out: moves at once, lands softly
        MonSwRender()
        DllCall("RedrawWindow", "Ptr", pic.Hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x0101)    ; paint now
        if (p >= 1.0)
            return
        Sleep(10)
    }
}

; Puts the highlight on the selected monitor, or only sets the start and end for MonSwAnimate().
MonSwSlide(animate) {
    s := MonSw()
    for i, mIdx in s.order {
        if (mIdx != s.sel)
            continue
        s.from := s.pos, s.to := i
        if !animate
            s.pos := i
    }
    MonSwRender()
}

; Which monitor's segment is under the mouse pointer.
MonSwHit() {
    s := MonSw()
    pt := Buffer(8, 0)
    DllCall("GetCursorPos", "Ptr", pt)
    DllCall("ScreenToClient", "Ptr", s.pic.Hwnd, "Ptr", pt)
    rc := Buffer(16, 0)
    DllCall("GetClientRect", "Ptr", s.pic.Hwnd, "Ptr", rc)
    i := Floor(NumGet(pt, 0, "Int") * s.order.Length / Max(1, NumGet(rc, 8, "Int"))) + 1
    return s.order[Max(1, Min(s.order.Length, i))]
}

MonSwContext(g, ctrl, *) {
    s := MonSw()
    if (!ctrl || !s.pic || ctrl.Hwnd != s.pic.Hwnd)
        return
    mIdx := MonSwHit()
    m := Menu()
    title := "Monitor " mIdx
    m.Add(title, (*) => 0)
    m.Disable(title)
    m.Add()
    m.Add("Rename...", (*) => MonSwRename(g, mIdx))
    m.Add("This screen is OLED", (*) => MonSwToggleOled(mIdx))
    if s.oled[mIdx]
        m.Check("This screen is OLED")
    m.Show()
}

MonSwToggleOled(mIdx) {
    s := MonSw()
    s.oled[mIdx] := !s.oled[mIdx]
    MonSwRender()
    MarkSettingsDirty()
}

MonSwRename(owner, mIdx) {
    global UI_Dark_Mode
    s := MonSw()
    pic := s.pic
    pop := Gui("+DPIScale -MinimizeBox -MaximizeBox +AlwaysOnTop +Owner" owner.Hwnd, "Rename monitor " mIdx)
    ApplyGuiTheme(pop, UI_Dark_Mode)
    pop.MarginX := 14, pop.MarginY := 12
    lbl := pop.AddText("w220", "Name (leave blank for the default)")
    edt := pop.AddEdit("w220 Limit12", s.names[mIdx])
    ok := pop.AddButton("w106 h28 Default", "OK")
    cancel := pop.AddButton("x+8 yp w106 h28", "Cancel")
    for c in [lbl, edt, ok, cancel]
        StyleControlTheme(c, UI_Dark_Mode)
    done(*) {
        name := Trim(edt.Value)
        pop.Destroy()
        if (s.pic != pic || name == s.names[mIdx])    ; Settings was rebuilt meanwhile, or nothing changed
            return
        s.names[mIdx] := name
        MonSwRender()
        MarkSettingsDirty()
    }
    ok.OnEvent("Click", done)
    cancel.OnEvent("Click", (*) => pop.Destroy())
    pop.OnEvent("Escape", (*) => pop.Destroy())
    pop.Show()
    edt.Focus()
}

; The selector bar. Names and OLED marks are edited from its right-click menu.
MonSwBuildHeader(g, tabs, lay, darkMode) {
    global IniPath
    s := MonSw()
    tabs.UseTab(1)
    for mIdx in s.order {
        s.ids[mIdx] := MonSwHardwareId(mIdx)
        s.names[mIdx] := IniRead(IniPath, "MonitorNames", s.ids[mIdx], "")
        s.oled[mIdx] := IniRead(IniPath, "MonitorOled", s.ids[mIdx], "0") = "1"
    }
    barW := Min(lay.bw, 112 * s.order.Length)    ; only as wide as needed, centred; 5 screens still fit
    s.pic := g.AddButton("x" (lay.bx + (lay.bw - barW) // 2) " y43 w" barW " h24", "")
    s.pic.SetFont("s8.5", "Segoe UI")
    s.pic.OnNotify(-12, OnMonSwDraw)
    SliderSwallowErase(s.pic.Hwnd)    ; [no-flicker] the drawing fills the whole control, so never blank it first
    s.pic.OnEvent("Click", (*) => MonSwClick(MonSwHit()))
    s.pic.OnEvent("DoubleClick", (*) => MonSwClick(MonSwHit()))
    g.OnEvent("ContextMenu", MonSwContext)
    RegisterTip(s.pic, "Click to switch monitor. Right-click to rename it or mark it as OLED.")
}

MonSwClick(mIdx, *) {
    global SettingsGui
    if (mIdx = MonSw().sel)
        return
    cover := MonSwCover(SettingsGui)    ; [no-flicker] a still picture hides the controls while they swap
    ; [no-flicker] with the picture in place nothing else is needed. Redrawing the whole window here also wiped
    ; the selector itself for a frame, so that is only done when there is no picture.
    if !cover
        DllCall("SendMessage", "Ptr", SettingsGui.Hwnd, "UInt", 0x000B, "Ptr", 0, "Ptr", 0)
    MonSwShow(mIdx, true)
    if !cover {
        DllCall("SendMessage", "Ptr", SettingsGui.Hwnd, "UInt", 0x000B, "Ptr", 1, "Ptr", 0)
        DllCall("RedrawWindow", "Ptr", SettingsGui.Hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x0581)
    }
    SetStatusBannerText(GetDefaultBannerForTab(1), true)
    LiveStatusApplyNow()
    if cover {
        ; finish every pending paint underneath, then take the picture away in one go
        DllCall("RedrawWindow", "Ptr", SettingsGui.Hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x0180)    ; ALLCHILDREN | UPDATENOW
        DllCall("dwmapi\DwmFlush")
        cover.Destroy()
    }
    MonSwAnimate()
}

; A borderless picture of everything below the selector, laid exactly over it. Returns 0 if it could not be made
; (the switch then happens as before).
MonSwCover(owner) {
    s := MonSw()
    cover := 0, bmp := 0
    oldCtx := DllCall("SetThreadDpiAwarenessContext", "Ptr", -4, "Ptr")    ; physical pixels throughout
    try {
        pr := Buffer(16, 0), cr := Buffer(16, 0), org := Buffer(8, 0)
        DllCall("GetWindowRect", "Ptr", s.pic.Hwnd, "Ptr", pr)
        DllCall("GetClientRect", "Ptr", owner.Hwnd, "Ptr", cr)
        DllCall("ClientToScreen", "Ptr", owner.Hwnd, "Ptr", org)
        x := NumGet(org, 0, "Int"), y := NumGet(pr, 12, "Int")
        w := NumGet(cr, 8, "Int"), h := NumGet(org, 4, "Int") + NumGet(cr, 12, "Int") - y
        if (w > 0 && h > 0) {
            ToolTip()
            scr := DllCall("GetDC", "Ptr", 0, "Ptr")
            dc := DllCall("CreateCompatibleDC", "Ptr", scr, "Ptr")
            bmp := DllCall("CreateCompatibleBitmap", "Ptr", scr, "Int", w, "Int", h, "Ptr")
            old := DllCall("SelectObject", "Ptr", dc, "Ptr", bmp, "Ptr")
            DllCall("BitBlt", "Ptr", dc, "Int", 0, "Int", 0, "Int", w, "Int", h, "Ptr", scr, "Int", x, "Int", y, "UInt", 0x00CC0020)
            DllCall("SelectObject", "Ptr", dc, "Ptr", old)
            DllCall("DeleteDC", "Ptr", dc)
            DllCall("ReleaseDC", "Ptr", 0, "Ptr", scr)
            cover := Gui("-Caption +ToolWindow -DPIScale +E0x08000000 +Owner" owner.Hwnd)
            cover.MarginX := 0, cover.MarginY := 0
            cover.AddPicture("x0 y0 w" w " h" h, "HBITMAP:" bmp)    ; the control owns the bitmap now
            bmp := 0
            DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", cover.Hwnd, "UInt", 3, "Int*", 1, "UInt", 4)    ; no open / close animation
            cover.Show("NA x" x " y" y " w" w " h" h)
            DllCall("UpdateWindow", "Ptr", cover.Hwnd)
            DllCall("dwmapi\DwmFlush")
        }
    } catch {
        if cover
            cover.Destroy()
        cover := 0
    }
    if bmp
        DllCall("DeleteObject", "Ptr", bmp)
    if oldCtx
        DllCall("SetThreadDpiAwarenessContext", "Ptr", oldCtx, "Ptr")
    return cover
}

; Only call while tab 1 is the current tab.
MonSwShow(mIdx, animate := false) {
    global LiveStatusRefs, SettingsTabDefaultBanner, SettingsTabTipMap
    s := MonSw()
    if !s.pages.Has(mIdx)
        mIdx := s.order[1]
    for idx, list in s.pages {
        if (idx = mIdx || (s.sel && idx != s.sel))
            continue    ; already hidden, or about to be shown
        state := []
        for c in list {
            state.Push(!!(DllCall("GetWindowLongW", "Ptr", c.Hwnd, "Int", -16, "UInt") & 0x10000000))
            c.Visible := false
        }
        s.shown[idx] := state
    }
    if s.shown.Has(mIdx) {
        for i, c in s.pages[mIdx]
            c.Visible := s.shown[mIdx][i]
        for c in s.pages[mIdx] {    ; [spin-clip] arrows last, once their number boxes are back
            if (c.Type = "UpDown")
                DllCall("InvalidateRect", "Ptr", c.Hwnd, "Ptr", 0, "Int", 0)
        }
    }
    s.sel := mIdx
    for ref in LiveStatusRefs
        ref.tab := (ref.mon = mIdx) ? 1 : -1
    info := GetMonitorHoverInfo(mIdx)
    SettingsTabDefaultBanner[1] := info
    SettingsTabTipMap[1] := info
    store := TabResetStore()
    if store.Has(1)
        store[1].name := "Monitor " mIdx
    MonSwSlide(animate)
}

MonSwSave() {
    global IniPath
    s := MonSw()
    for mIdx, id in s.ids {
        if (s.names[mIdx] != "")
            IniWrite(s.names[mIdx], IniPath, "MonitorNames", id)
        else
            try IniDelete(IniPath, "MonitorNames", id)    ; name cleared: back to "Monitor N"
        IniWrite(s.oled[mIdx], IniPath, "MonitorOled", id)
    }
    RefreshTrackCommit()
    try RefreshTrackButton().Text := RefreshTrackedLabel()    ; [oled-track] newly marked screens show up at once
}

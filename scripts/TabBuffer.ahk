; TabBuffer.ahk - paints the whole tab strip off-screen and shows it in one copy, so it is never seen half drawn.
; The first paint is left to Windows, to learn the exact box it hands to each tab (so the tab shapes do not change).
TabBufferState() {
    static st := {hwnd: 0, cb: 0, gui: 0, cbGui: 0, d: Map()}
    return st
}

TabBufferStart(tabCtrl) {
    st := TabBufferState()
    if !st.cb {
        st.cb := CallbackCreate(TabBufferProc, "Fast", 6)
        st.cbGui := CallbackCreate(TabBufferGuiProc, "Fast", 6)
        OnExit(TabBufferStop)
    }
    st.hwnd := tabCtrl.Hwnd
    st.d := Map()    ; box offsets for unselected (0) and selected (1) tabs
    DllCall("comctl32\SetWindowSubclass", "Ptr", st.hwnd, "Ptr", st.cb, "UPtr", 0x5442, "UPtr", 0)
    st.gui := DllCall("GetParent", "Ptr", st.hwnd, "Ptr")
    DllCall("comctl32\SetWindowSubclass", "Ptr", st.gui, "Ptr", st.cbGui, "UPtr", 0x5443, "UPtr", 0)
}

TabBufferStop(*) {
    st := TabBufferState()
    if (st.cb && st.hwnd && DllCall("IsWindow", "Ptr", st.hwnd)) {
        DllCall("comctl32\RemoveWindowSubclass", "Ptr", st.hwnd, "Ptr", st.cb, "UPtr", 0x5442)
    }
    if (st.cbGui && st.gui && DllCall("IsWindow", "Ptr", st.gui)) {
        DllCall("comctl32\RemoveWindowSubclass", "Ptr", st.gui, "Ptr", st.cbGui, "UPtr", 0x5443)
    }
    return 0
}

; WM_ERASEBKGND of the Settings window: leave the tab shapes out, so switching tabs never wipes them.
TabBufferGuiProc(hwnd, msg, wParam, lParam, id, ref) {
    st := TabBufferState()
    if (msg = 0x0014 && DllCall("WindowFromDC", "Ptr", wParam, "Ptr") = hwnd && DllCall("IsWindowVisible", "Ptr", st.hwnd)) {
        rgn := DllCall("gdi32\CreateRectRgn", "Int", 0, "Int", 0, "Int", 0, "Int", 0, "Ptr")
        if DllCall("GetWindowRgn", "Ptr", st.hwnd, "Ptr", rgn) {    ; 0 = the tabs have no shape set
            wr := Buffer(16, 0)
            DllCall("GetWindowRect", "Ptr", st.hwnd, "Ptr", wr)
            DllCall("ScreenToClient", "Ptr", hwnd, "Ptr", wr)    ; its top-left corner
            DllCall("gdi32\OffsetRgn", "Ptr", rgn, "Int", NumGet(wr, 0, "Int"), "Int", NumGet(wr, 4, "Int"))
            saved := DllCall("gdi32\SaveDC", "Ptr", wParam)
            DllCall("gdi32\ExtSelectClipRgn", "Ptr", wParam, "Ptr", rgn, "Int", 4)    ; RGN_DIFF
            res := DllCall("comctl32\DefSubclassProc", "Ptr", hwnd, "UInt", msg, "UPtr", wParam, "Ptr", lParam, "Ptr")
            DllCall("gdi32\RestoreDC", "Ptr", wParam, "Int", saved)
            DllCall("gdi32\DeleteObject", "Ptr", rgn)
            return res
        }
        DllCall("gdi32\DeleteObject", "Ptr", rgn)
    }
    return DllCall("comctl32\DefSubclassProc", "Ptr", hwnd, "UInt", msg, "UPtr", wParam, "Ptr", lParam, "Ptr")
}

; WM_DRAWITEM: same drawing as before; also notes how Windows' box differs from the tab's own rectangle.
TabBufferDrawItem(wParam, lParam, msg, hwnd) {
    st := TabBufferState()
    if (NumGet(lParam, 0, "UInt") = 101) {
        o := (A_PtrSize = 8) ? 24 : 20
        if (NumGet(lParam, o, "Ptr") = st.hwnd) {
            sel := NumGet(lParam, 16, "UInt") & 1
            if !st.d.Has(sel) {
                item := Buffer(16, 0)
                DllCall("SendMessage", "Ptr", st.hwnd, "UInt", 0x130A, "Ptr", NumGet(lParam, 8, "UInt"), "Ptr", item)
                diff := []
                Loop 4 {
                    off := (A_Index - 1) * 4
                    diff.Push(NumGet(lParam, o + 2 * A_PtrSize + off, "Int") - NumGet(item, off, "Int"))
                }
                st.d[sel] := diff
            }
        }
    }
    return OnTabDrawItem(wParam, lParam, msg, hwnd)
}

TabBufferProc(hwnd, msg, wParam, lParam, id, ref) {
    st := TabBufferState()
    if (st.d.Has(0) && st.d.Has(1)) {
        if (msg = 0x0014) {    ; WM_ERASEBKGND: the buffer fills the background
            return 1
        }
        if (msg = 0x000F && !wParam) {    ; WM_PAINT
            ps := Buffer(80, 0)
            hdc := DllCall("BeginPaint", "Ptr", hwnd, "Ptr", ps, "Ptr")
            rc := Buffer(16, 0)
            DllCall("GetClientRect", "Ptr", hwnd, "Ptr", rc)
            bp := ""
            try {
                mem := BufferedPaintBegin(hdc, 0, 0, NumGet(rc, 8, "Int"), NumGet(rc, 12, "Int"), &bp)
                brush := DllCall("CreateSolidBrush", "UInt", RgbToBgr(PaintBgRgb(hwnd)), "Ptr")
                DllCall("FillRect", "Ptr", mem, "Ptr", rc, "Ptr", brush)
                DllCall("DeleteObject", "Ptr", brush)
                clip := Buffer(16, 0)    ; [hover-smooth] ps.rcPaint: the part that needs repainting
                DllCall("RtlMoveMemory", "Ptr", clip, "Ptr", ps.Ptr + A_PtrSize + 4, "UPtr", 16)
                TabBufferDrawAll(hwnd, mem, clip)
                BufferedPaintEnd(bp)
            }
            DllCall("EndPaint", "Ptr", hwnd, "Ptr", ps)
            return 0
        }
    }
    return DllCall("comctl32\DefSubclassProc", "Ptr", hwnd, "UInt", msg, "UPtr", wParam, "Ptr", lParam, "Ptr")
}

TabBufferDrawAll(hwnd, hdc, clip) {
    st := TabBufferState()
    o := (A_PtrSize = 8) ? 24 : 20
    count := DllCall("SendMessage", "Ptr", hwnd, "UInt", 0x1304, "Ptr", 0, "Ptr", 0, "Ptr")
    cur := DllCall("SendMessage", "Ptr", hwnd, "UInt", 0x130B, "Ptr", 0, "Ptr", 0, "Ptr")
    Loop count {
        idx := A_Index - 1
        sel := (idx = cur) ? 1 : 0
        dis := Buffer(64, 0)
        NumPut("UInt", 101, dis, 0)
        NumPut("UInt", idx, dis, 8)
        NumPut("UInt", sel, dis, 16)
        NumPut("Ptr", hwnd, dis, o)
        NumPut("Ptr", hdc, dis, o + A_PtrSize)
        item := Buffer(16, 0)
        DllCall("SendMessage", "Ptr", hwnd, "UInt", 0x130A, "Ptr", idx, "Ptr", item)
        if (NumGet(item, 8, "Int") + 4 <= NumGet(clip, 0, "Int") || NumGet(item, 0, "Int") - 4 >= NumGet(clip, 8, "Int")
            || NumGet(item, 12, "Int") + 4 <= NumGet(clip, 4, "Int") || NumGet(item, 4, "Int") - 4 >= NumGet(clip, 12, "Int")) {
            continue    ; [hover-smooth] outside the repaint area: not worth drawing
        }
        Loop 4 {
            off := (A_Index - 1) * 4
            NumPut("Int", NumGet(item, off, "Int") + st.d[sel][A_Index], dis, o + 2 * A_PtrSize + off)
        }
        OnTabDrawItem(0, dis.Ptr, 0x002B, hwnd)
    }
}

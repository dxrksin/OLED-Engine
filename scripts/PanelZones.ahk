#Requires AutoHotkey v2.0
; ==============================================================================
; PanelZones.ahk  -  custom per-app dimming zones for OLED Engine
;
;  - Pick any app window, then draw as many RECTANGLES / FREEFORM shapes as you like over the parts you want
;    protected (static panel, HUD, sidebar, chat list etc.). Keep drawing, or jump to another app, without leaving the tool.
;  - Every APP has its own Dim Level (with a Blackout checkbox at 100%), Fade Speed and "show on monitor" setting.
;    The Zones table lists one row per app; expand it to see that app's zones.
;  - Every ZONE has its own Expand (px) per edge, Invert, edge Pinning, and "clear while the mouse is over it" + return delay.
;  - Monitor scope: an app's zones can be limited to one monitor. Drag the window to another monitor and the zones fade out;
;    drag it back and they return.
;  - Shapes are saved relative to the window, so they follow it when it is moved, resized or dragged between monitors.
;  - Settings are stored in config\panel_zones.ini  ([General], [AppN], [ZoneN]).
;
;  Hooked into OLED Engine with: #Include, PanelZones.Init, the "Zones" Settings tab, ApplyAndSave, DiscardDraft.
; ==============================================================================

class PanelZones {
    ; ---- saved settings ----
    static Enabled     := false
    static DimPct      := 100     ; default dim level for a newly added app (also read from older config files)
    static FadeMs      := 300     ; default fade for a newly added app
    ; Apps: exe -> { exe, on, dim (0-100, 100 = blackout), fade (ms), mon (0 = all monitors, else monitor number) }
    static Apps        := PanelZones._NewMap()
    ; each zone: { name, exe, title, shape: "rect"|"free", on, pts: [[fx, fy], more points],
    ;              gl, gt, gr, gb (expand px per edge), hover (bool), delay (seconds),
    ;              inv (bool: dim everything except the zone),
    ;              pin (bool: rectangle uses the window-edge offsets below instead of the drawn points),
    ;              offL, offT, offR, offB (px from the window's left / top / right / bottom edge, used when pin) }
    static Zones       := []

    ; ---- draft (what the Settings tab edits until Apply) ----
    static _DEnabled   := false
    static _DDim       := 100
    static _DFade      := 300
    static _DApps      := PanelZones._NewMap()
    static _DZones     := []

    ; ---- UI ----
    static _Gui        := ""
    static _Ctl        := Map()
    static _Filling    := false
    static _OnDirty    := ""
    static _Nodes      := Map()                    ; tree item id -> { kind: "app"|"zone", exe, idx }
    static _Expanded   := PanelZones._NewMap()     ; exe -> true while its tree node is open
    static _PrevDim    := PanelZones._NewMap()     ; exe -> last dim value below 100 (the Blackout checkbox restores it)
    static _SelExe     := ""
    static _SelIdx     := 0
    static _UiKey      := ""       ; "exe|idx" the editors below the table are currently filled for
    static _LvLocked   := false    ; table is not clickable (master switch or app switched off)
    static _LvShownLocked := false ; what the table is currently painted as
    static _MsgHooked  := false
    static _Rows       := []
    static _AppList    := []

    ; ---- runtime ----
    static _Run          := ""
    static _Ov           := Map()
    static _MonRects     := []
    static _Blocked      := false
    static _ScanTick     := 0
    static _LastTick     := 0
    static _Period       := 16     ; timer period: 16 ms while something moves / fades, 33 ms when everything is still
    static _PreviewUntil := 0
    static _HoldMs       := 86400000    ; "live" preview: stays until Apply / Discard / master switch off
    static _Picking      := false
    static _SwapSt       := 0      ; open zone editor that may switch to another app's zones (see _SwapCheck)
    static _SwapIfFn     := ""
    static _SwapFn       := ""
    static _Layers       := Map()  ; editor / ghost layer hwnd -> its drawing (see _OnLayerErase)
    static _EraseHooked  := false
    static _TickFn       := ""
    static _LastErr      := ""
    static _PathCache    := PanelZones._NewMap()
    static _PathMiss     := PanelZones._NewMap()
    static _IconShown    := "?"
    static _LogTick      := Map()
    static _FgHook       := 0      ; WinEvent hook handle (foreground changes) and its callback
    static _FgCb         := 0
    static _SDlg         := ""     ; window states picker (dialog, its draft and its controls)
    static _SUi          := 0
    static _SDraft       := ""

    ; =========================================================================
    ; 1. Init, load / save
    ; =========================================================================
    static _NewMap() {
        m := Map()
        m.CaseSense := "Off"
        return m
    }

    static _NewApp(exe) {
        return { exe: exe, on: true, dim: PanelZones.DimPct, fade: PanelZones.FadeMs, mon: 0, st: 7 }
    }

    static Init(onDirty := "") {
        PanelZones._OnDirty := onDirty
        PanelZones._TickFn  := ObjBindMethod(PanelZones, "_Tick")
        PanelZones.Load()
        PanelZones.DiscardDraft()
        PanelZones._SyncRuntime()
    }

    static _Ini() {
        cfgDir := A_ScriptDir "\config"
        if !DirExist(cfgDir) {
            try DirCreate(cfgDir)
        }
        return cfgDir "\panel_zones.ini"
    }

    static _Int(txt, def, lo, hi) {
        return IsInteger(txt) ? Max(lo, Min(hi, Integer(txt))) : def
    }

    static Load() {
        d := PanelZones._ReadIni(PanelZones._Ini())
        PanelZones.Enabled := d.enabled
        PanelZones.DimPct  := d.dim
        PanelZones.FadeMs  := d.fade
        PanelZones.Apps    := d.apps
        PanelZones.Zones   := d.zones
    }

    ; Reads zones and apps from any file in the panel_zones.ini format (the config itself, or an exported file)
    static _ReadIni(ini) {
        enabled := PanelZones._Int(IniRead(ini, "General", "Enabled", 0), 0, 0, 1) != 0
        dimPct := PanelZones._Int(IniRead(ini, "General", "DimPct", 100), 100, 0, 100)
        fadeMs := PanelZones._Int(IniRead(ini, "General", "FadeMs", 300), 300, 0, 2000)
        ; older versions kept hover / delay as one global value: use it as the default for zones that have none
        legacyHover := PanelZones._Int(IniRead(ini, "General", "HoverClear", 1), 1, 0, 1)
        legacyDelay := PanelZones._Int(IniRead(ini, "General", "ReturnSec", 2), 2, 0, 600)
        zones := []
        cnt := PanelZones._Int(IniRead(ini, "General", "Count", 0), 0, 0, 200)
        Loop cnt {
            sec := "Zone" A_Index
            exe := Trim(IniRead(ini, sec, "Exe", ""))
            pts := PanelZones._ParsePts(IniRead(ini, sec, "Pts", ""))
            if (exe = "" || pts.Length < 3) {
                continue
            }
            ; zones saved with the old automatic name ("brave zone 1") get the capitalised one; names you typed stay as they are
            zName := IniRead(ini, sec, "Name", "Zone " A_Index)
            autoBase := RegExReplace(exe, "i)\.exe$") " zone "
            if (InStr(zName, autoBase) = 1 && IsInteger(SubStr(zName, StrLen(autoBase) + 1))) {
                zName := PanelZones._ZoneBaseName(exe) SubStr(zName, StrLen(autoBase) + 1)
            }
            zones.Push({ name: zName, exe: exe
                , title: IniRead(ini, sec, "Title", "")
                , shape: (IniRead(ini, sec, "Shape", "rect") = "free") ? "free" : "rect"
                , on: PanelZones._Int(IniRead(ini, sec, "On", 1), 1, 0, 1) != 0, pts: pts
                , gl: PanelZones._Int(IniRead(ini, sec, "GrowL", 0), 0, -1000, 1000)
                , gt: PanelZones._Int(IniRead(ini, sec, "GrowT", 0), 0, -1000, 1000)
                , gr: PanelZones._Int(IniRead(ini, sec, "GrowR", 0), 0, -1000, 1000)
                , gb: PanelZones._Int(IniRead(ini, sec, "GrowB", 0), 0, -1000, 1000)
                , dim: PanelZones._Int(IniRead(ini, sec, "Dim", -1), -1, -1, 100)
                , hover: PanelZones._Int(IniRead(ini, sec, "Hover", legacyHover), 1, 0, 1) != 0
                , delay: PanelZones._Int(IniRead(ini, sec, "Delay", legacyDelay), 2, 0, 600)
                , inv: PanelZones._Int(IniRead(ini, sec, "Invert", 0), 0, 0, 1) != 0
                , pin: PanelZones._Int(IniRead(ini, sec, "Pin", 0), 0, 0, 1) != 0
                , prop: PanelZones._Int(IniRead(ini, sec, "Scale", 0), 0, 0, 1) != 0
                , cb: PanelZones._Int(IniRead(ini, sec, "Client", 0), 0, 0, 1) != 0
                , rw: PanelZones._Int(IniRead(ini, sec, "RefW", 0), 0, 0, 20000)
                , rh: PanelZones._Int(IniRead(ini, sec, "RefH", 0), 0, 0, 20000)
                , rdpi: PanelZones._Int(IniRead(ini, sec, "RefDpi", 0), 0, 0, 1000)
                , offL: PanelZones._Int(IniRead(ini, sec, "OffL", 0), 0, 0, 5000)
                , offT: PanelZones._Int(IniRead(ini, sec, "OffT", 0), 0, 0, 5000)
                , offR: PanelZones._Int(IniRead(ini, sec, "OffR", 0), 0, 0, 5000)
                , offB: PanelZones._Int(IniRead(ini, sec, "OffB", 0), 0, 0, 5000)
                , feL: PanelZones._Int(IniRead(ini, sec, "FeatherL", 0), 0, -500, 500)
                , feT: PanelZones._Int(IniRead(ini, sec, "FeatherT", 0), 0, -500, 500)
                , feR: PanelZones._Int(IniRead(ini, sec, "FeatherR", 0), 0, -500, 500)
                , feB: PanelZones._Int(IniRead(ini, sec, "FeatherB", 0), 0, -500, 500) })
        }
        apps := PanelZones._NewMap()
        appCnt := PanelZones._Int(IniRead(ini, "General", "AppCount", 0), 0, 0, 200)
        Loop appCnt {
            sec := "App" A_Index
            exe := Trim(IniRead(ini, sec, "Exe", ""))
            if (exe = "") {
                continue
            }
            apps[exe] := { exe: exe
                , on: PanelZones._Int(IniRead(ini, sec, "On", 1), 1, 0, 1) != 0
                , dim: PanelZones._Int(IniRead(ini, sec, "Dim", dimPct), dimPct, 0, 100)
                , fade: PanelZones._Int(IniRead(ini, sec, "Fade", fadeMs), fadeMs, 0, 2000)
                , mon: PanelZones._Int(IniRead(ini, sec, "Mon", 0), 0, 0, 32)
                , st: PanelZones._Int(IniRead(ini, sec, "States", 7), 7, 0, 7) }
        }
        ; older config files (and safety): every zone's app must exist, starting from the old global dim / fade
                for z in zones {
            if !apps.Has(z.exe) {
                apps[z.exe] := PanelZones._NewApp(z.exe)
            }
            if (z.dim < 0) {
                z.dim := apps[z.exe].dim
            }
        }
        return { enabled: enabled, dim: dimPct, fade: fadeMs, apps: apps, zones: zones }
    }

    static Save() {
        ini := PanelZones._Ini()
        oldCnt := 0
        oldApps := 0
        try oldCnt := PanelZones._Int(IniRead(ini, "General", "Count", 0), 0, 0, 200)
        try oldApps := PanelZones._Int(IniRead(ini, "General", "AppCount", 0), 0, 0, 200)
        Loop oldCnt {
            try IniDelete(ini, "Zone" A_Index)
        }
        Loop oldApps {
            try IniDelete(ini, "App" A_Index)
        }
        PanelZones._WriteIni(ini, PanelZones.Enabled, PanelZones.DimPct, PanelZones.FadeMs, PanelZones.Apps, PanelZones.Zones)
    }

    ; Writes the general values, all apps and all zones (every setting and position) in the panel_zones.ini format
    static _WriteIni(ini, enabled, dimPct, fadeMs, apps, zones) {
        IniWrite(enabled ? 1 : 0, ini, "General", "Enabled")
        IniWrite(dimPct, ini, "General", "DimPct")
        IniWrite(fadeMs, ini, "General", "FadeMs")
        IniWrite(zones.Length, ini, "General", "Count")
        IniWrite(apps.Count, ini, "General", "AppCount")
        i := 0
        for exe, a in apps {
            i += 1
            sec := "App" i
            IniWrite(a.exe, ini, sec, "Exe")
            IniWrite(a.on ? 1 : 0, ini, sec, "On")
            IniWrite(a.dim, ini, sec, "Dim")
            IniWrite(a.fade, ini, sec, "Fade")
            IniWrite(a.mon, ini, sec, "Mon")
            IniWrite(a.st, ini, sec, "States")
        }
        for i, z in zones {
            sec := "Zone" i
            IniWrite(z.name, ini, sec, "Name")
            IniWrite(z.exe, ini, sec, "Exe")
            IniWrite(z.title, ini, sec, "Title")
            IniWrite(z.shape, ini, sec, "Shape")
            IniWrite(z.on ? 1 : 0, ini, sec, "On")
            IniWrite(z.gl, ini, sec, "GrowL")
            IniWrite(z.gt, ini, sec, "GrowT")
            IniWrite(z.gr, ini, sec, "GrowR")
            IniWrite(z.gb, ini, sec, "GrowB")
            IniWrite(z.hover ? 1 : 0, ini, sec, "Hover")
            IniWrite(z.dim, ini, sec, "Dim")
            IniWrite(z.delay, ini, sec, "Delay")
            IniWrite(z.inv ? 1 : 0, ini, sec, "Invert")
            IniWrite(z.pin ? 1 : 0, ini, sec, "Pin")
            IniWrite(z.prop ? 1 : 0, ini, sec, "Scale")
            IniWrite(z.cb ? 1 : 0, ini, sec, "Client")
            IniWrite(z.rw, ini, sec, "RefW")
            IniWrite(z.rh, ini, sec, "RefH")
            IniWrite(z.rdpi, ini, sec, "RefDpi")
            IniWrite(z.offL, ini, sec, "OffL")
            IniWrite(z.offT, ini, sec, "OffT")
            IniWrite(z.offR, ini, sec, "OffR")
            IniWrite(z.offB, ini, sec, "OffB")
            IniWrite(z.feL, ini, sec, "FeatherL")
            IniWrite(z.feT, ini, sec, "FeatherT")
            IniWrite(z.feR, ini, sec, "FeatherR")
            IniWrite(z.feB, ini, sec, "FeatherB")
            IniWrite(PanelZones._FormatPts(z.pts), ini, sec, "Pts")
        }
    }

    static _ParsePts(str) {
        pts := []
        for pair in StrSplit(str, ";") {
            xy := StrSplit(pair, ",")
            if (xy.Length = 2 && IsNumber(xy[1]) && IsNumber(xy[2])) {
                pts.Push([Max(0, Min(1, Number(xy[1]))), Max(0, Min(1, Number(xy[2])))])
            }
        }
        return pts
    }

    static _FormatPts(pts) {
        s := ""
        for p in pts {
            s .= (s = "" ? "" : ";") Format("{:.5f}", p[1]) "," Format("{:.5f}", p[2])
        }
        return s
    }

    static _CloneZones(src) {
        out := []
        for z in src {
            pts := []
            for p in z.pts {
                pts.Push([p[1], p[2]])
            }
            out.Push({ name: z.name, exe: z.exe, title: z.title, shape: z.shape, on: z.on, pts: pts
                , gl: z.gl, gt: z.gt, gr: z.gr, gb: z.gb, hover: z.hover, delay: z.delay, dim: z.dim
                , inv: z.inv, pin: z.pin, prop: z.prop, cb: z.cb, rw: z.rw, rh: z.rh, rdpi: z.rdpi, offL: z.offL, offT: z.offT, offR: z.offR, offB: z.offB
                , feL: z.feL, feT: z.feT, feR: z.feR, feB: z.feB })
        }
        return out
    }

    static _CloneApps(src) {
        out := PanelZones._NewMap()
        for exe, a in src {
            out[exe] := { exe: a.exe, on: a.on, dim: a.dim, fade: a.fade, mon: a.mon, st: a.st }
        }
        return out
    }

    static DiscardDraft() {
        PanelZones._StopPreview()
        PanelZones._DEnabled := PanelZones.Enabled
        PanelZones._DDim     := PanelZones.DimPct
        PanelZones._DFade    := PanelZones.FadeMs
        PanelZones._DApps    := PanelZones._CloneApps(PanelZones.Apps)
        PanelZones._DZones   := PanelZones._CloneZones(PanelZones.Zones)
        PanelZones._Gui := ""
        PanelZones._Ctl := Map()
        PanelZones._Nodes := Map()
        ToolTip(, , , 4)
    }

    static ApplyAndSave() {
        ; an app with no zones left has nothing to store
        for exe in PanelZones._AppNames(PanelZones._DApps) {
            if !PanelZones._HasZones(exe) {
                PanelZones._DApps.Delete(exe)
            }
        }
        PanelZones.Enabled := PanelZones._DEnabled
        PanelZones.Apps    := PanelZones._CloneApps(PanelZones._DApps)
        PanelZones.Zones   := PanelZones._CloneZones(PanelZones._DZones)
        PanelZones.Save()
        PanelZones._PreviewUntil := 0
        PanelZones._ClearOverlays()
        PanelZones._SyncRuntime()
        ; the Settings window stays open after Apply: re-sync every control with the saved state
        if IsObject(PanelZones._TV()) {
            SetTimer(ObjBindMethod(PanelZones, "RefreshUi"), -40)
        }
    }

    static _AppNames(m) {
        names := []
        for exe, a in m {
            names.Push(exe)
        }
        return names
    }

    static _HasZones(exe) {
        for z in PanelZones._DZones {
            if (z.exe = exe) {
                return true
            }
        }
        return false
    }

    static _CountZones(exe) {
        n := 0
        for z in PanelZones._DZones {
            if (z.exe = exe) {
                n += 1
            }
        }
        return n
    }

    ; mode: "saved" (what is stored), "draft" (what the tab shows, respecting the check boxes), "all" (draft, everything forced on)
    static _BuildRun(mode := "saved") {
        if (mode = "saved") {
            return { on: PanelZones.Enabled, apps: PanelZones._CloneApps(PanelZones.Apps), zones: PanelZones._CloneZones(PanelZones.Zones) }
        }
        zs := PanelZones._CloneZones(PanelZones._DZones)
        apps := PanelZones._CloneApps(PanelZones._DApps)
        if (mode = "all") {
            for z in zs {
                z.on := true
            }
            for exe, a in apps {
                a.on := true
            }
        }
        return { on: true, apps: apps, zones: zs }
    }

    static _SyncRuntime() {
        PanelZones._Run := PanelZones._BuildRun("saved")
        PanelZones._ScanTick := 0
        PanelZones._EnsureTimer()
    }

    static _EnsureTimer() {
        run := PanelZones._Run
        if (IsObject(run) && (run.on || PanelZones._PreviewUntil)) {
            PanelZones._Period := 16
            SetTimer(PanelZones._TickFn, PanelZones._Period)
            PanelZones._EnsureHook()
        } else {
            SetTimer(PanelZones._TickFn, 0)
            PanelZones._ClearOverlays()
            PanelZones._DropHook()
        }
    }

    ; [zone-flash] Activating a zoned app (clicking it, touching its title bar) makes Windows raise it above its overlay; this hook
    ; fires the moment the foreground window changes and puts every overlay straight back above its app, without waiting for the timer.
    static _EnsureHook() {
        if PanelZones._FgHook {
            return
        }
        try {
            cb := CallbackCreate(ObjBindMethod(PanelZones, "_OnForeground"), "F", 7)
            hook := DllCall("SetWinEventHook", "UInt", 0x3, "UInt", 0x3, "Ptr", 0, "Ptr", cb, "UInt", 0, "UInt", 0, "UInt", 0, "Ptr")    ; EVENT_SYSTEM_FOREGROUND, out of context
            if hook {
                PanelZones._FgCb := cb
                PanelZones._FgHook := hook
            } else {
                CallbackFree(cb)
            }
        }
    }

    static _DropHook() {
        if PanelZones._FgHook {
            DllCall("UnhookWinEvent", "Ptr", PanelZones._FgHook)
            PanelZones._FgHook := 0
        }
        if PanelZones._FgCb {
            CallbackFree(PanelZones._FgCb)
            PanelZones._FgCb := 0
        }
    }

    static _OnForeground(*) {
        for key, e in PanelZones._Ov {
            try {
                if (e.shown && e.alpha > 0) {
                    PanelZones._KeepAbove(e)
                }
            }
        }
    }

    ; Window state as the Never Dim list judges it: 1 fullscreen (covers its whole monitor), 2 maximized, 4 windowed.
    ; Only asked for apps with a limited state list, and cached for 100 ms per overlay.
    static _WinState(e) {
        now := A_TickCount
        if (e.stT && now - e.stT < 100) {
            return e.stV
        }
        hwnd := e.hwnd
        st := 4
        rc := Buffer(16, 0)
        mi := Buffer(40, 0)
        if DllCall("GetWindowRect", "Ptr", hwnd, "Ptr", rc.Ptr, "Int") {
            hMon := DllCall("MonitorFromWindow", "Ptr", hwnd, "UInt", 2, "Ptr")
            NumPut("UInt", 40, mi, 0)
            if DllCall("GetMonitorInfoW", "Ptr", hMon, "Ptr", mi.Ptr, "Int") {
                wl := NumGet(rc, 0, "Int"), wt := NumGet(rc, 4, "Int"), wr := NumGet(rc, 8, "Int"), wb := NumGet(rc, 12, "Int")
                ml := NumGet(mi, 4, "Int"), mt := NumGet(mi, 8, "Int"), mr := NumGet(mi, 12, "Int"), mb := NumGet(mi, 16, "Int")
                spans := (wl <= ml + 1 && wt <= mt + 1 && wr >= mr - 1 && wb >= mb - 1)
                zoomed := DllCall("IsZoomed", "Ptr", hwnd, "Int")
                caption := ((DllCall("GetWindowLongW", "Ptr", hwnd, "Int", -16, "UInt") & 0xC00000) = 0xC00000)
                workFull := (NumGet(mi, 20, "Int") <= ml + 1 && NumGet(mi, 24, "Int") <= mt + 1 && NumGet(mi, 28, "Int") >= mr - 1 && NumGet(mi, 32, "Int") >= mb - 1)
                if (zoomed && (caption || workFull)) {
                    st := 2
                } else if spans {
                    st := 1
                } else if zoomed {
                    st := 2
                }
            }
        }
        e.stT := now
        e.stV := st
        return st
    }

    ; =========================================================================
    ; Window states picker ("Window states" button on top of the tab)
    ; =========================================================================
    static OpenStates() {
        global UI_Dark_Mode, SettingsGui
        if IsObject(PanelZones._SDlg) {
            try {
                PanelZones._SDlg.Show()
                return
            }
        }
        if !PanelZones._DEnabled {
            MsgBox("Turn on 'Dim custom zones on chosen app windows' first.", "Panel Zones", 0x40)
            return
        }
        if (PanelZones._DApps.Count = 0) {
            MsgBox("Add zones to an app first (Add Zones).", "Panel Zones", 0x40)
            return
        }
        dark := UI_Dark_Mode
        owner := IsObject(SettingsGui) ? (" +Owner" SettingsGui.Hwnd) : ""
        g := Gui("+DPIScale -MaximizeBox -MinimizeBox" owner, "Zones - show by window state")
        ApplyGuiTheme(g, dark)
        g.MarginX := 16
        g.MarginY := 14
        ui := {}
        t0 := g.AddText("x16 y14 w468 h34 +0x100", "Pick an app, then choose in which window states its zones are shown. Untick a state to hide the zones while the app is in it.")
        StyleControlTheme(t0, dark, true)
        ui.lv := g.AddListView("x16 y54 w468 h150 -Multi NoSortHdr Grid", ["App", "Zones shown in states"])
        PanelZones._StyleLv(ui.lv, dark)
        AddSectionBox(g, 16, 214, 468, 150, "Show the zones in these window states", dark)
        rows := [["Fullscreen", "Covers its whole monitor (games, borderless games, fullscreen video)."]
            , ["Maximized", "Fills the screen apart from the taskbar."]
            , ["Windowed", "Open at a normal size."]]
        ui.chks := []
        ui.descs := []
        y := 240
        for r in rows {
            c := g.AddCheckbox("x32 y" y " w130", r[1])
            d := g.AddText("x166 y" (y + 2) " w306 h34 +0x100", r[2])
            StyleControlTheme(c, dark)
            StyleControlTheme(d, dark, true)
            c.OnEvent("Click", (*) => PanelZones._SToggle())
            ui.chks.Push(c)
            ui.descs.Push(d)
            y += 40
        }
        ui.btnAll := g.AddButton("x16 y378 w100 h30", "Select all")
        ui.btnNone := g.AddButton("x122 y378 w100 h30", "Clear")
        ui.btnOk := g.AddButton("x284 y378 w96 h30 Default", "OK")
        ui.btnCancel := g.AddButton("x388 y378 w96 h30", "Cancel")
        for c in [ui.btnAll, ui.btnNone, ui.btnOk, ui.btnCancel] {
            StyleControlTheme(c, dark)
        }
        ui.btnAll.OnEvent("Click", (*) => PanelZones._SAll(7))
        ui.btnNone.OnEvent("Click", (*) => PanelZones._SAll(0))
        ui.btnOk.OnEvent("Click", (*) => PanelZones._SAccept())
        ui.btnCancel.OnEvent("Click", (*) => PanelZones._SClose())
        ui.lv.OnEvent("ItemSelect", (*) => PanelZones._SOnSelect())
        g.OnEvent("Close", (*) => PanelZones._SClose())
        g.OnEvent("Escape", (*) => PanelZones._SClose())
        draft := PanelZones._NewMap()
        for exe, a in PanelZones._DApps {
            draft[exe] := a.st
        }
        PanelZones._SDraft := draft
        PanelZones._SDlg := g
        PanelZones._SUi := ui
        PanelZones._SFill(PanelZones._SelExe)
        if IsObject(SettingsGui) {
            try SettingsGui.Opt("+Disabled")          ; behaves like a modal dialog; re-enabled in _SClose
        }
        g.Show("w500 h424 Center")
    }

    static _SSummary(m) {
        if (m = 7) {
            return "Always (any state)"
        }
        if (m = 0) {
            return "Never (zones hidden)"
        }
        out := ""
        for i, nm in ["Fullscreen", "Maximized", "Windowed"] {
            if ((m >> (i - 1)) & 1) {
                out .= (out = "" ? "" : ", ") nm
            }
        }
        return out
    }

    static _SFill(selExe := "") {
        ui := PanelZones._SUi
        ui.lv.Delete()
        pick := 1
        for exe, m in PanelZones._SDraft {
            ui.lv.Add("", exe, PanelZones._SSummary(m))
            if (exe = selExe) {
                pick := ui.lv.GetCount()
            }
        }
        ui.lv.ModifyCol(1, 190)
        ui.lv.ModifyCol(2, 260)
        ui.lv.Modify(pick, "Select Focus")
        PanelZones._SOnSelect()
    }

    static _SExe() {
        row := PanelZones._SUi.lv.GetNext(0)
        return (row >= 1) ? PanelZones._SUi.lv.GetText(row, 1) : ""
    }

    static _SOnSelect() {
        ui := PanelZones._SUi
        if !IsObject(ui) {
            return
        }
        exe := PanelZones._SExe()
        has := (exe != "" && PanelZones._SDraft.Has(exe))
        m := has ? PanelZones._SDraft[exe] : 0
        Loop 3 {
            ui.chks[A_Index].Value := (m >> (A_Index - 1)) & 1
        }
        SetControlsEnabled(ui.chks, has)
        SetControlsEnabled(ui.descs, has)
        for c in ui.chks {
            RedrawNoErase(c)
        }
    }

    static _SToggle() {
        ui := PanelZones._SUi
        exe := PanelZones._SExe()
        if (!IsObject(ui) || exe = "") {
            return
        }
        m := 0
        Loop 3 {
            if ui.chks[A_Index].Value {
                m |= (1 << (A_Index - 1))
            }
        }
        PanelZones._SDraft[exe] := m
        ui.lv.Modify(ui.lv.GetNext(0), "Col2", PanelZones._SSummary(m))
    }

    static _SAll(m) {
        exe := PanelZones._SExe()
        if (exe = "") {
            return
        }
        PanelZones._SDraft[exe] := m
        PanelZones._SUi.lv.Modify(PanelZones._SUi.lv.GetNext(0), "Col2", PanelZones._SSummary(m))
        PanelZones._SOnSelect()
    }

    static _SAccept() {
        changed := false
        for exe, m in PanelZones._SDraft {
            if (PanelZones._DApps.Has(exe) && PanelZones._DApps[exe].st != m) {
                PanelZones._DApps[exe].st := m
                changed := true
            }
        }
        PanelZones._SClose()
        if changed {
            PanelZones._Dirty()
            PanelZones._LiveRefresh()
        }
    }

    static _SClose() {
        global SettingsGui
        if IsObject(SettingsGui) {
            try SettingsGui.Opt("-Disabled")
        }
        dlg := PanelZones._SDlg
        PanelZones._SDlg := ""
        PanelZones._SUi := 0
        if IsObject(dlg) {
            try dlg.Destroy()
        }
        if IsObject(SettingsGui) {
            try WinActivate("ahk_id " SettingsGui.Hwnd)
        }
    }

    static _SetPeriod(ms) {
        if (ms != PanelZones._Period) {
            PanelZones._Period := ms
            SetTimer(PanelZones._TickFn, ms)
        }
    }

    static _Dirty() {
        if IsObject(PanelZones._OnDirty) {
            try PanelZones._OnDirty.Call()
        }
    }

    ; =========================================================================
    ; 2. Live tracking + overlay rendering (one timer, only runs when needed)
    ; =========================================================================
    static Preview(ms := 3000, all := false) {
        if !PanelZones._DEnabled {
            return
        }
        PanelZones._Run := PanelZones._BuildRun(all ? "all" : "draft")
        PanelZones._ClearOverlays()
        PanelZones._ScanTick := 0
        PanelZones._PreviewUntil := A_TickCount + ms
        PanelZones._EnsureTimer()
    }

    static _Tick() {
        global isSessionLocked, isAutomationPaused
        static lastFg := 0, boostUntil := 0
        run := PanelZones._Run
        if !IsObject(run) {
            SetTimer(PanelZones._TickFn, 0)
            return
        }
        now := A_TickCount
        if (PanelZones._PreviewUntil && now >= PanelZones._PreviewUntil) {
            PanelZones._PreviewUntil := 0
            PanelZones._ClearOverlays()
            PanelZones._SyncRuntime()
            return
        }
        preview := (PanelZones._PreviewUntil != 0)
        if (!run.on && !preview) {
            SetTimer(PanelZones._TickFn, 0)
            PanelZones._ClearOverlays()
            return
        }
        if (PanelZones._Picking || (IsSet(isSessionLocked) && isSessionLocked)) {
            PanelZones._ClearOverlays()
            return
        }
        dragging := GetKeyState("LButton") || GetKeyState("RButton")
        ; [zone-stable] Activating an app raises it above its (separate) overlay; stay on the fast 16 ms poll for a moment so the
        ; overlay is put back on top within a frame or two instead of up to 33 ms later.
        fg := DllCall("GetForegroundWindow", "Ptr")
        fgRoot := fg
        if (fg != lastFg) {
            lastFg := fg
            boostUntil := now + 400
        }
        winDrag := IsWindowDragActive()    ; a window is being moved / resized by its title bar or edge
        dt := PanelZones._LastTick ? Max(1, Min(250, now - PanelZones._LastTick)) : 16
        PanelZones._LastTick := now
        busy := false

        oldCtx := DllCall("SetThreadDpiAwarenessContext", "Ptr", -4, "Ptr")
        try {
            ; the expensive checks (window list, monitor layout, "is an excluded process running") run twice a second, not 60 times
            if (now - PanelZones._ScanTick >= 600 && !winDrag) {    ; [drag-lag] no window-list scan in the middle of a drag
                PanelZones._ScanTick := now
                PanelZones._Scan(run)
                blk := false
                if !preview {
                    blk := IsSet(isAutomationPaused) && isAutomationPaused
                    if !blk {
                        try blk := !!IsExcludedProcessRunning()
                    }
                }
                PanelZones._Blocked := blk
            }
            if (PanelZones._Ov.Count = 0) {
                PanelZones._SetPeriod(100)
                return
            }
            blocked := PanelZones._Blocked
            pt := Buffer(8, 0)
            DllCall("GetCursorPos", "Ptr", pt)
            cx := NumGet(pt, 0, "Int")
            cy := NumGet(pt, 4, "Int")
            ; WindowFromPoint makes Windows send a hit-test message to the app under the mouse, so it is only asked
            ; (once per tick) when the mouse is actually over a zone: dragging / selecting elsewhere in the app is never touched
            underDone := false
            underRoot := 0
            underOwner := 0

            for key, e in PanelZones._Ov {
                try {
                    z := e.z
                    if !run.apps.Has(z.exe) {
                        e.gone := true
                        e.alpha := 0
                        PanelZones._Place(e)
                        continue
                    }
                    app := run.apps[z.exe]
                    ; every app has its own dim level and fade speed
                    full := Round(Max(0, Min(100, z.dim)) * 2.55)
                    stepF := (app.fade <= 0) ? 255 : (255 * dt / app.fade)
                    target := 0
                    ; app switched off, zone switched off, or window gone from the scan: the overlay fades out (and is removed once clear)
                    zi := Integer(StrSplit(key, "|")[1])
                    off := !app.on || e.gone || !run.zones.Has(zi) || !run.zones[zi].on
                    ; [zone-drag] while the zoned window is being dragged or resized its zone fades out and returns ~100 ms after the drop
                    if (winDrag && fgRoot = e.hwnd) {
                        e.mv := now
                    }
                    moving := e.mv && (winDrag && fgRoot = e.hwnd || now - e.mv < 100)
                    if moving {
                        stepF := 255 * dt / 140    ; fixed fade-out (140 ms), whatever the app's fade slider says
                    }
                    ; [zone-state] "Window states": the app's zones are only shown while its window is in a ticked state
                    stHide := false
                    if (app.st != 7 && !off) {
                        stHide := !(PanelZones._WinState(e) & app.st)
                    }
                    why := blocked ? "blocked (excluded app, screen share, never-dim or automation paused)" : ""
                    rc := (blocked || off) ? 0 : PanelZones._WinRect(e.hwnd)
                    if (!rc && why = "" && !off) {
                        why := "window not visible (minimized, hidden or cloaked)"
                    }
                    ; [zone-fullscreen] a browser in fullscreen (F11, a fullscreen YouTube video) has no tab strip or sidebar: its zones fade out
                    if (rc && app.st = 7 && PanelZones._IsBrowserFullscreen(z.exe, rc, e.hwnd)) {
                        rc := 0
                        why := "browser fullscreen"
                    }
                    if rc {
                        PanelZones._Layout(e, rc)
                        ; monitor scope: on any other monitor the zones fade out; back on the chosen monitor they return
                        allowed := true
                        if (app.mon > 0 && app.mon <= PanelZones._MonRects.Length) {
                            allowed := (PanelZones._MonOf(rc) = app.mon)
                            if !allowed {
                                why := "window is on another monitor than the chosen one"
                            }
                        }
                        if (allowed && !moving && !stHide) {
                            ; "clear while the mouse is over it": normal zone = mouse inside the shape;
                            ; inverted zone = mouse inside the window but outside the shape
                            inZone := false
                            gate := false
                            if (z.hover && !dragging) {
                                if z.inv {
                                    gate := cx >= rc.l && cx < rc.r && cy >= rc.t && cy < rc.b
                                } else {
                                    slack := (e.HasProp("awk") && e.awk) ? 8 : 2    ; [zone-stable] once cleared, the mouse may drift a few px past the edge
                                    gate := cx >= e.x - slack && cx < e.x + e.w + slack && cy >= e.y - slack && cy < e.y + e.h + slack
                                }
                            }
                            if (gate && !underDone) {
                                underDone := true
                                under := DllCall("WindowFromPoint", "Int64", NumGet(pt, 0, "Int64"), "Ptr")
                                underRoot  := under ? DllCall("GetAncestor", "Ptr", under, "UInt", 2, "Ptr") : 0
                                underOwner := under ? DllCall("GetAncestor", "Ptr", under, "UInt", 3, "Ptr") : 0
                            }
                            if (gate && (underRoot = e.hwnd || underOwner = e.hwnd || PanelZones._OvApp(underRoot) = e.hwnd)) {
                                inZone := PanelZones._ZoneHit(z, e, rc, cx, cy)
                                if (!inZone && e.HasProp("awk") && e.awk) {
                                    ; [zone-stable] hysteresis: a zone that is already cleared stays cleared while the pointer is within 5 px
                                    ; of it, so skimming along the edge no longer makes it flicker dim <-> clear
                                    for d in [[-5, 0], [5, 0], [0, -5], [0, 5]] {
                                        if PanelZones._ZoneHit(z, e, rc, cx + d[1], cy + d[2]) {
                                            inZone := true
                                            break
                                        }
                                    }
                                }
                            }
                            if inZone {
                                e.last := now
                            }
                            ; a short minimum hold stops the dim flickering back when the mouse skims the zone edge
                            hold := Max(z.delay * 1000, 120)
                            awake := inZone || (z.hover && e.last && (now - e.last) < hold)
                            ; while a button is held the hover state is frozen (no hit tests against the app during a drag)
                            if (dragging && e.HasProp("awk")) {
                                awake := e.awk
                            }
                            e.awk := awake
                            target := awake ? 0 : full
                        }
                    }
                    if (target = 0 && why != "" && !moving && e.af > 0) {
                        PanelZones._Log("Zone '" z.name "' (" z.exe ") is fading out: " why)    ; a zone that vanishes by itself shows its reason here
                    }
                    if (e.af < target) {
                        e.af := Min(target, e.af + stepF)
                    } else if (e.af > target) {
                        e.af := Max(target, e.af - stepF)
                    }
                    e.alpha := Round(e.af)
                    if (e.alpha != target || e.dirty) {
                        busy := true
                    }
                    PanelZones._Place(e)
                } catch as err {
                    PanelZones._Log("Overlay update failed: " err.Message " (line " err.Line ", " err.What ")")
                }
            }
            PanelZones._SetPeriod((busy || now < boostUntil) ? 16 : 33)
        } finally {
            if oldCtx {
                DllCall("SetThreadDpiAwarenessContext", "Ptr", oldCtx, "Ptr")
            }
        }
    }

    ; Writes a line to config\panel_zones.log (same message at most once every 10 s) and remembers it for Diagnose()
    static _Log(msg) {
        PanelZones._LastErr := msg
        now := A_TickCount
        if (PanelZones._LogTick.Has(msg) && now - PanelZones._LogTick[msg] < 10000) {
            return
        }
        PanelZones._LogTick[msg] := now
        try FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss") "  " msg "`n", A_ScriptDir "\config\panel_zones.log")
    }

    ; "Diagnose" button: tells you exactly why a zone is not showing
    static Diagnose() {
        global isSessionLocked, isAutomationPaused
        out := "Master switch on this page: " (PanelZones._DEnabled ? "ON" : "OFF") "`n"
        out .= "Master switch saved (what runs after Apply): " (PanelZones.Enabled ? "ON" : "OFF") "`n"
        out .= "Live preview running: " (PanelZones._PreviewUntil ? "yes" : "no") "`n"
        out .= "Overlays alive right now: " PanelZones._Ov.Count "`n"
        paused := IsSet(isAutomationPaused) && isAutomationPaused
        locked := IsSet(isSessionLocked) && isSessionLocked
        excl := false
        try excl := !!IsExcludedProcessRunning()
        out .= "Automation paused: " (paused ? "YES (zones hidden)" : "no") "   Session locked: " (locked ? "YES" : "no")
            . "   Excluded app running: " (excl ? "YES (zones hidden unless previewing)" : "no") "`n"
        out .= "Last error: " (PanelZones._LastErr = "" ? "none" : PanelZones._LastErr) "`n`n"
        if (PanelZones._DZones.Length = 0) {
            out .= "There are no zones yet. Use Add Zones`n"
        }
        oldCtx := DllCall("SetThreadDpiAwarenessContext", "Ptr", -4, "Ptr")
        try {
            for i, z in PanelZones._DZones {
                app := PanelZones._DApps.Has(z.exe) ? PanelZones._DApps[z.exe] : ""
                wins := 0
                hidden := 0
                for hwnd in WinGetList("ahk_exe " z.exe) {
                    if PanelZones._IsMainWindow(hwnd, z) {
                        wins += 1
                        if !PanelZones._WinRect(hwnd) {
                            hidden += 1
                        }
                    }
                }
                out .= i ". " z.name "  [" z.exe "]`n    zone " (z.on ? "on" : "OFF") ", app " (IsObject(app) ? (app.on ? "on" : "OFF") : "MISSING")
                    . ", dim " z.dim "%" ((z.dim <= 0) ? " (0% = invisible!)" : "") ", fade " (IsObject(app) ? app.fade : "?") " ms"
                    . ", monitor " (IsObject(app) ? (app.mon = 0 ? "all" : app.mon) : "?") "`n"
                out .= "    matching windows: " wins (hidden ? " (" hidden " minimized / hidden)" : "") (wins = 0 ? "  <- app not running or title filter does not match" : "") "`n"
            }
        } finally {
            if oldCtx {
                DllCall("SetThreadDpiAwarenessContext", "Ptr", oldCtx, "Ptr")
            }
        }
        out .= "`nLive overlays:`n"
        if (PanelZones._Ov.Count = 0) {
            out .= "    none`n"
        }
        for key, e in PanelZones._Ov {
            try {
                ex := DllCall(WinLongFn("Get"), "Ptr", e.ov.Hwnd, "Int", -20, "Ptr")
                out .= "    zone " StrSplit(key, "|")[1] ": click-through " ((ex & 0x20) ? "yes" : "NO") ", opacity " e.alpha "/255, visible " (e.shown ? "yes" : "no") ", hover-clear " (e.z.hover ? "on" : "OFF") "`n"
            }
        }
        MsgBox(out, "Panel Zones - diagnosis", 0x40)
    }

    static _RefreshMonitors() {
        rects := []
        Loop MonitorGetCount() {
            try {
                MonitorGet(A_Index, &l, &t, &r, &b)
                rects.Push([l, t, r, b])
            }
        }
        PanelZones._MonRects := rects
    }

    static _MonOf(rc) {
        cx := (rc.l + rc.r) // 2
        cy := (rc.t + rc.b) // 2
        for i, m in PanelZones._MonRects {
            if (cx >= m[1] && cx < m[3] && cy >= m[2] && cy < m[4]) {
                return i
            }
        }
        return 0
    }

    ; True when the app is a browser (see the browser list on the General tab) and its window covers its whole monitor
    static _IsBrowserFullscreen(exe, rc, hwnd) {
        ; [zone-maximized] with no taskbar a maximized browser covers the whole monitor too; real fullscreen drops the title bar style
        style := 0
        try style := WinGetStyle("ahk_id " hwnd)
        if ((style & 0xC00000) = 0xC00000) {
            return false
        }
        if !BrowserChromeIsBrowserExe(exe) {
            return false
        }
        cx := (rc.l + rc.r) // 2
        cy := (rc.t + rc.b) // 2
        for m in PanelZones._MonRects {
            if (cx >= m[1] && cx < m[3] && cy >= m[2] && cy < m[4]) {
                return (Abs(rc.l - m[1]) <= 2 && Abs(rc.t - m[2]) <= 2 && Abs(rc.r - m[3]) <= 2 && Abs(rc.b - m[4]) <= 2)
            }
        }
        return false
    }

    ; Finds the windows each zone belongs to; creates / removes overlays
    static _Scan(run) {
        PanelZones._RefreshMonitors()
        seen := Map()
        lists := PanelZones._NewMap()
        for idx, z in run.zones {
            if !z.on {
                continue
            }
            if (!run.apps.Has(z.exe) || !run.apps[z.exe].on) {
                continue
            }
            if !lists.Has(z.exe) {
                lists[z.exe] := WinGetList("ahk_exe " z.exe)
            }
            for hwnd in lists[z.exe] {
                if !PanelZones._IsMainWindow(hwnd, z) {
                    continue
                }
                key := idx "|" hwnd
                seen[key] := true
                if PanelZones._Ov.Has(key) {
                    PanelZones._Ov[key].miss := 0
                    PanelZones._Ov[key].gone := false
                } else {
                    try {
                        PanelZones._Ov[key] := PanelZones._Create(hwnd, z)
                    } catch as err {
                        PanelZones._Log("Overlay creation failed for " z.exe ": " err.Message " (line " err.Line ", " err.What ")")
                    }
                }
            }
        }
        ; [zone-stable] A window that drops out of the scan for a moment (tab title change, window animation, a brief style change)
        ; keeps its overlay: it is only removed once it was missing from 2 scans in a row. Rebuilding an overlay restarted its fade
        ; from 0 (the zone "flashed in and out"). A window that is really gone or hidden is already faded out by _Tick (_WinRect = 0).
        dead := []
        for key, e in PanelZones._Ov {
            ovAlive := false
            try ovAlive := (e.ov.Hwnd && DllCall("IsWindow", "Ptr", e.ov.Hwnd, "Int"))
            if (!DllCall("IsWindow", "Ptr", e.hwnd, "Int") || !ovAlive) {
                dead.Push(key)
                continue
            }
            if !seen.Has(key) {
                e.miss += 1
                if (e.miss >= 2) {
                    e.gone := true            ; _Tick fades it out; it is removed here once it is fully clear
                    if (e.alpha <= 0) {
                        dead.Push(key)
                    }
                }
            }
        }
        for key in dead {
            try PanelZones._Log("Zone overlay for " PanelZones._Ov[key].z.exe " removed (window missing from two scans in a row)")
            try PanelZones._FreeMask(PanelZones._Ov[key])
            try PanelZones._Ov[key].ov.Destroy()
            PanelZones._Ov.Delete(key)
        }
    }

    static _IsPickableWindow(w, ownPid) {
        try {
            return WinGetPID("ahk_id " w) != ownPid
                && !(WinGetClass("ahk_id " w) ~= "^(Progman|WorkerW|Shell_TrayWnd|Shell_SecondaryTrayWnd)$")
        }
        return false
    }

    static _IsMainWindow(hwnd, z) {
        if !DllCall("IsWindowVisible", "Ptr", hwnd, "Int") {
            return false
        }
        if DllCall("GetWindow", "Ptr", hwnd, "UInt", 4, "Ptr") {        ; owned popup / dialog
            return false
        }
        ex := DllCall(WinLongFn("Get"), "Ptr", hwnd, "Int", -20, "Ptr")
        if ((ex & 0x80) && !(ex & 0x40000)) {                            ; tool window without app-window flag
            return false
        }
        rc := Buffer(16, 0)
        if !DllCall("GetWindowRect", "Ptr", hwnd, "Ptr", rc, "Int") {
            return false
        }
        if (NumGet(rc, 8, "Int") - NumGet(rc, 0, "Int") < 120 || NumGet(rc, 12, "Int") - NumGet(rc, 4, "Int") < 80) {
            return false
        }
        if (z.title != "") {
            winTitle := ""
            try {
                winTitle := WinGetTitle(hwnd)
            } catch {
                return false
            }
            if !InStr(winTitle, z.title) {
                return false
            }
        }
        return true
    }

    ; Feather per edge: positive = soft edge growing OUTSIDE the zone, negative = soft edge fading INSIDE the zone.
    ; A zone with feathered edges needs per-pixel alpha (UpdateLayeredWindow); every other zone keeps the plain uniform alpha
    static _HasFeather(z) {
        return (z.shape = "rect" && !z.inv && (z.feL != 0 || z.feT != 0 || z.feR != 0 || z.feB != 0))
    }

    static _Create(hwnd, z) {
        per := PanelZones._HasFeather(z)
        oldCtx := DllCall("SetThreadDpiAwarenessContext", "Ptr", -4, "Ptr")
        try {
            ; Independent (NOT owned by the app): an owned window is part of the app's window group and some apps (Word, for example)
            ; mishandle mouse input for it. Its place in the z-order (directly above the app) is checked cheaply in _KeepAbove.
            ov := Gui("-Caption +ToolWindow -DPIScale +E0x20 +E0x80000 +E0x08000000", "")
            ov.BackColor := "000000"
            ; make sure the overlay is really click-through: LAYERED | TRANSPARENT | NOACTIVATE | TOOLWINDOW
            ex := DllCall(WinLongFn("Get"), "Ptr", ov.Hwnd, "Int", -20, "Ptr")
            DllCall(WinLongFn("Set"), "Ptr", ov.Hwnd, "Int", -20, "Ptr", ex | 0x80000 | 0x20 | 0x08000000 | 0x80)
            if !per {
                DllCall("SetLayeredWindowAttributes", "Ptr", ov.Hwnd, "UInt", 0, "UChar", 0, "UInt", 2)
            }
            DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", ov.Hwnd, "UInt", 3, "Int*", 1, "UInt", 4)    ; no show / hide animation
        } finally {
            if oldCtx {
                DllCall("SetThreadDpiAwarenessContext", "Ptr", oldCtx, "Ptr")
            }
        }
        ; [zone-flash] Owned by the app window: Windows then keeps the overlay directly above its app in the same step in which it raises
        ; the app, so activating the app (click, title bar) can no longer un-dim the zone for a frame. Office apps (they mishandled mouse
        ; input with an owned overlay) and elevated apps (refuse the owner change) keep the separate overlay kept in place by _KeepAbove.
        if !RegExMatch(z.exe, "i)^(winword|excel|powerpnt|outlook|onenote|msaccess|visio|mspub|devenv|unity)\.exe$") {
            DllCall(WinLongFn("Set"), "Ptr", ov.Hwnd, "Int", -8, "Ptr", hwnd, "Ptr")    ; GWLP_HWNDPARENT = owner
        }
        ; safety check: the overlay must be click-through (WS_EX_TRANSPARENT) or selecting text under a zone would not work
        if !(DllCall(WinLongFn("Get"), "Ptr", ov.Hwnd, "Int", -20, "Ptr") & 0x20) {
            PanelZones._Log("Overlay for " z.exe " is NOT click-through (WS_EX_TRANSPARENT missing)")
        }
        return { hwnd: hwnd, ov: ov, z: z, alpha: 0, af: 0.0, miss: 0, gone: false, mv: 0, stT: 0, stV: 4, shownAlpha: -1, shown: false, last: 0, dirty: false
            , x: 0, y: 0, w: 1, h: 1, gx: 0, gy: 0, gw: 0, gh: 0
            , key: "", sz: "", winW: 0, winH: 0, rgnPending: true, hasRgn: false, abs: []
            , per: per, hbm: 0, mdc: 0, obm: 0, mkey: "", built: false }
    }

    ; Visible frame of the window in physical pixels; 0 = nothing to cover (minimized, hidden, cloaked)
    static _WinRect(hwnd) {
        if (!DllCall("IsWindowVisible", "Ptr", hwnd, "Int") || DllCall("IsIconic", "Ptr", hwnd, "Int")) {
            return 0
        }
        cloaked := 0
        DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hwnd, "UInt", 14, "UInt*", &cloaked, "UInt", 4)
        if cloaked {
            return 0
        }
        rc := Buffer(16, 0)
        if (DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hwnd, "UInt", 9, "Ptr", rc, "UInt", 16, "Int") != 0) {
            if !DllCall("GetWindowRect", "Ptr", hwnd, "Ptr", rc, "Int") {
                return 0
            }
        }
        l := NumGet(rc, 0, "Int"), t := NumGet(rc, 4, "Int"), r := NumGet(rc, 8, "Int"), b := NumGet(rc, 12, "Int")
        if (r - l < 20 || b - t < 20) {
            return 0
        }
        return { l: l, t: t, r: r, b: b }
    }

    ; Content area of the window (no title bar / borders) in screen pixels; falls back to the frame rect.
    ; New zones are saved relative to this, so they keep their place when the window goes windowed <-> fullscreen.
    static _Basis(hwnd, rc) {
        pt := Buffer(8, 0)
        cr := Buffer(16, 0)
        if (DllCall("GetClientRect", "Ptr", hwnd, "Ptr", cr, "Int") && DllCall("ClientToScreen", "Ptr", hwnd, "Ptr", pt, "Int")) {
            cw := NumGet(cr, 8, "Int")
            ch := NumGet(cr, 12, "Int")
            if (cw >= 20 && ch >= 20) {
                return { l: NumGet(pt, 0, "Int"), t: NumGet(pt, 4, "Int"), w: cw, h: ch }
            }
        }
        return { l: rc.l, t: rc.t, w: rc.r - rc.l, h: rc.b - rc.t }
    }

    ; Content area in physical pixels, regardless of this thread's DPI awareness
    static _PhysBasis(hwnd) {
        oldCtx := DllCall("SetThreadDpiAwarenessContext", "Ptr", -4, "Ptr")
        try {
            rc := PanelZones._WinRect(hwnd)
            return rc ? PanelZones._Basis(hwnd, rc) : 0
        } finally {
            if oldCtx {
                DllCall("SetThreadDpiAwarenessContext", "Ptr", oldCtx, "Ptr")
            }
        }
    }

    static _WinDpi(hwnd) {
        d := 0
        try d := DllCall("user32\GetDpiForWindow", "Ptr", hwnd, "UInt")
        return (d >= 48 && d <= 1000) ? d : 96
    }

    ; One axis of the saved shape. f = fractions along the axis (0..1) at draw time, ref = content size when drawn (px),
    ; cur = content size now, org = where the content starts, k = DPI ratio (now / drawn).
    ; Each outer edge of the shape keeps its pixel distance to the NEAREST window edge (left half -> left edge,
    ; right half -> right edge), so sidebars / bars / panels keep their real size at any window size.
    ; Points between the two edges are spread linearly, so freeform shapes stay in one piece.
    static _AxisMap(f, ref, cur, org, k) {
        lo := 1.0, hi := 0.0
        for v in f {
            lo := Min(lo, v), hi := Max(hi, v)
        }
        a := (lo <= 0.5) ? lo * ref * k : cur - (1 - lo) * ref * k
        b := (hi <= 0.5) ? hi * ref * k : cur - (1 - hi) * ref * k
        a := Max(0, Min(cur, a))
        b := Max(a, Min(cur, b))
        out := []
        for v in f {
            t := (hi - lo > 0.000001) ? (v - lo) / (hi - lo) : 0
            out.Push(org + Round(a + t * (b - a)))
        }
        return out
    }

    ; Converts the saved window-relative shape into screen pixels for the window's current rect,
    ; then applies the zone's own Expand values (left / top / right / bottom, in pixels).
    ; Rectangles expand exactly. For freeform shapes, the points sitting on an outer edge (within 3 px) move outward.
    ; Edge-pinned rectangles take their position from the zone's window-edge offsets instead of the drawn points.
    static _Layout(e, rc) {
        w := rc.r - rc.l
        h := rc.b - rc.t
        z := e.z
        bs := z.cb ? PanelZones._Basis(e.hwnd, rc) : { l: rc.l, t: rc.t, w: w, h: h }
        dpi := (z.rw > 0) ? PanelZones._WinDpi(e.hwnd) : 0
        key := rc.l "," rc.t "," w "," h "|" bs.l "," bs.t "," bs.w "," bs.h "|" dpi "|" (z.prop ? 1 : 0)
        if (key = e.key) {
            return
        }
        e.key := key
        e.dirty := true
        sz := w "x" h "|" bs.w "x" bs.h "|" dpi
        if (sz != e.sz) {
            e.sz := sz
            e.winW := w
            e.winH := h
            e.rgnPending := true
        }
        base := []
        if (z.pin && z.shape = "rect") {
            pl := rc.l + z.offL
            pt := rc.t + z.offT
            pr := Max(pl + 1, rc.r - z.offR)
            pb := Max(pt + 1, rc.b - z.offB)
            base := [[pl, pt], [pr, pt], [pr, pb], [pl, pb]]
        } else if (z.rw > 0 && z.rh > 0 && !z.prop) {
            ; pixel-anchored (zones drawn with this version): keeps real sizes when the window changes
            k := (z.rdpi > 0 && dpi > 0) ? dpi / z.rdpi : 1
            fx := [], fy := []
            for p in z.pts {
                fx.Push(p[1]), fy.Push(p[2])
            }
            xs := PanelZones._AxisMap(fx, z.rw, bs.w, bs.l, k)
            ys := PanelZones._AxisMap(fy, z.rh, bs.h, bs.t, k)
            for i, p in z.pts {
                base.Push([xs[i], ys[i]])
            }
        } else {
            ; "Scale with window" (or older zones without a reference size): purely proportional to the window content, so the zone
            ; covers the same part of the content in windowed, maximized and fullscreen
            for p in z.pts {
                base.Push([bs.l + Round(p[1] * bs.w), bs.t + Round(p[2] * bs.h)])
            }
        }
        minX := 0x7FFFFFFF, minY := 0x7FFFFFFF, maxX := -0x7FFFFFFF, maxY := -0x7FFFFFFF
        for p in base {
            minX := Min(minX, p[1]), maxX := Max(maxX, p[1])
            minY := Min(minY, p[2]), maxY := Max(maxY, p[2])
        }
        tol := (z.shape = "free") ? 3 : 0
        abs := []
        minX2 := 0x7FFFFFFF, minY2 := 0x7FFFFFFF, maxX2 := -0x7FFFFFFF, maxY2 := -0x7FFFFFFF
        for p in base {
            ax := p[1]
            ay := p[2]
            if (ax <= minX + tol) {
                ax -= z.gl
            }
            if (ax >= maxX - tol) {
                ax += z.gr
            }
            if (ay <= minY + tol) {
                ay -= z.gt
            }
            if (ay >= maxY - tol) {
                ay += z.gb
            }
            abs.Push([ax, ay])
            minX2 := Min(minX2, ax), maxX2 := Max(maxX2, ax)
            minY2 := Min(minY2, ay), maxY2 := Max(maxY2, ay)
        }
        e.abs := abs
        if z.inv {
            e.x := rc.l
            e.y := rc.t
            e.w := Max(1, w)
            e.h := Max(1, h)
        } else {
            e.x := minX2
            e.y := minY2
            e.w := Max(1, maxX2 - minX2)
            e.h := Max(1, maxY2 - minY2)
            if e.per {
                e.x -= Max(0, z.feL)
                e.y -= Max(0, z.feT)
                e.w += Max(0, z.feL) + Max(0, z.feR)
                e.h += Max(0, z.feT) + Max(0, z.feB)
            }
        }
    }

    static _Place(e) {
        ovHwnd := 0
        try ovHwnd := e.ov.Hwnd
        if (!ovHwnd || !DllCall("IsWindow", "Ptr", ovHwnd, "Int")) {
            e.shown := false
            e.dirty := false
            e.alpha := 0
            return
        }
        if (e.alpha <= 0) {
            if e.shown {
                DllCall("ShowWindow", "Ptr", ovHwnd, "Int", 0)
                e.shown := false
            }
            e.dirty := false
            return
        }
        if (e.alpha != e.shownAlpha) {
            if !e.per {
                DllCall("SetLayeredWindowAttributes", "Ptr", ovHwnd, "UInt", 0, "UChar", e.alpha, "UInt", 2)
            } else if e.built {
                PanelZones._ULW(e, false)
            }
            e.shownAlpha := e.alpha
        }
        if e.shown {
            PanelZones._KeepAbove(e)
        }
        changed := (!e.shown || e.gx != e.x || e.gy != e.y || e.gw != e.w || e.gh != e.h)
        if (!changed && !e.rgnPending) {
            e.dirty := false
            return
        }
        flags := 0x0050        ; SWP_NOACTIVATE | SWP_SHOWWINDOW
        after := 0
        if !e.shown {
            ; the z-order is only decided when the overlay (re)appears. After that the owner relationship keeps it above the app.
            prev := DllCall("GetWindow", "Ptr", e.hwnd, "UInt", 3, "Ptr")
            if (prev = ovHwnd) {
                flags |= 0x0004    ; SWP_NOZORDER
            } else if prev {
                after := prev
            } else if (DllCall(WinLongFn("Get"), "Ptr", e.hwnd, "Int", -20, "Ptr") & 0x8) {
                after := -1        ; app is AlwaysOnTop
            }
        } else {
            flags |= 0x0004
        }
        DllCall("SetWindowPos", "Ptr", ovHwnd, "Ptr", after, "Int", e.x, "Int", e.y, "Int", e.w, "Int", e.h, "UInt", flags)
        if e.per {
            rebuilt := PanelZones._EnsureMask(e)
            if (rebuilt || !e.shown) {
                PanelZones._ULW(e, true)
            }
        }
        ; the region only depends on the window SIZE and the zone settings, not on where the window is: moving never rebuilds it
        if (e.z.shape = "free" || e.z.inv) {
            if e.rgnPending {
                PanelZones._ApplyRegion(e)
            }
        } else if e.hasRgn {
            DllCall("user32\SetWindowRgn", "Ptr", ovHwnd, "Ptr", 0, "Int", 1)    ; back to a plain rectangle: drop the old clip
            e.hasRgn := false
        }
        e.rgnPending := false
        e.dirty := false
        e.shown := true
        e.gx := e.x
        e.gy := e.y
        e.gw := e.w
        e.gh := e.h
    }

    ; ---- feathered zones: a per-pixel alpha mask (black, alpha 255 inside the zone, smooth ramp outward on every feathered edge) ----
    static _Ramp(n) {
        a := []
        Loop n {
            t := (A_Index - 0.5) / n
            a.Push(t * t * (3 - 2 * t))    ; smoothstep: 0 at the outer end, 1 at the zone edge
        }
        return a
    }

    ; fills `count` 32-bit pixels with one value (write one, then double the filled span with memmove)
    static _FillSpan(ptr, count, val) {
        if (count < 1) {
            return
        }
        NumPut("UInt", val, ptr, 0)
        done := 1
        while (done < count) {
            n := Min(done, count - done)
            DllCall("kernel32\RtlMoveMemory", "Ptr", ptr + done * 4, "Ptr", ptr, "UPtr", n * 4)
            done += n
        }
    }

    static _MaskRow(bits, stride, y, my, w, fL, fR, rl, rr) {
        base := bits + y * stride
        iw := w - fL - fR
        Loop fL {
            NumPut("UInt", Round(255 * rl[A_Index] * my) << 24, base, (A_Index - 1) * 4)
        }
        if (iw > 0) {
            PanelZones._FillSpan(base + fL * 4, iw, Round(255 * my) << 24)
        }
        Loop fR {
            k := A_Index - 1
            NumPut("UInt", Round(255 * rr[fR - k] * my) << 24, base, (fL + Max(0, iw) + k) * 4)
        }
    }

    ; Returns true when the mask was (re)built
    static _EnsureMask(e) {
        z := e.z
        key := e.w "x" e.h "|" z.feL "," z.feT "," z.feR "," z.feB
        if (e.built && key = e.mkey) {
            return false
        }
        PanelZones._FreeMask(e)
        w := e.w
        h := e.h
        fL := Min(Abs(z.feL), w - 1), fR := Min(Abs(z.feR), w - 1 - fL)
        fT := Min(Abs(z.feT), h - 1), fB := Min(Abs(z.feB), h - 1 - fT)
        stride := w * 4
        hdc := DllCall("GetDC", "Ptr", 0, "Ptr")
        bi := Buffer(40, 0)
        NumPut("UInt", 40, bi, 0)
        NumPut("Int", w, bi, 4)
        NumPut("Int", -h, bi, 8)
        NumPut("UShort", 1, bi, 12)
        NumPut("UShort", 32, bi, 14)
        bits := 0
        hbm := DllCall("gdi32\CreateDIBSection", "Ptr", hdc, "Ptr", bi, "UInt", 0, "Ptr*", &bits, "Ptr", 0, "UInt", 0, "Ptr")
        mdc := DllCall("gdi32\CreateCompatibleDC", "Ptr", hdc, "Ptr")
        DllCall("ReleaseDC", "Ptr", 0, "Ptr", hdc)
        if (!hbm || !bits || !mdc) {
            if hbm {
                DllCall("gdi32\DeleteObject", "Ptr", hbm)
            }
            if mdc {
                DllCall("gdi32\DeleteDC", "Ptr", mdc)
            }
            return false
        }
        e.obm := DllCall("gdi32\SelectObject", "Ptr", mdc, "Ptr", hbm, "Ptr")
        e.hbm := hbm
        e.mdc := mdc
        rl := PanelZones._Ramp(fL), rr := PanelZones._Ramp(fR)
        rt := PanelZones._Ramp(fT), rb := PanelZones._Ramp(fB)
        ih := h - fT - fB
        Loop fT {
            PanelZones._MaskRow(bits, stride, A_Index - 1, rt[A_Index], w, fL, fR, rl, rr)
        }
        PanelZones._MaskRow(bits, stride, fT, 1.0, w, fL, fR, rl, rr)    ; one solid row,
        Loop ih - 1 {                                                    ; copied to every other row of the zone body
            DllCall("kernel32\RtlMoveMemory", "Ptr", bits + (fT + A_Index) * stride, "Ptr", bits + fT * stride, "UPtr", stride)
        }
        Loop fB {
            j := A_Index - 1
            PanelZones._MaskRow(bits, stride, fT + ih + j, rb[fB - j], w, fL, fR, rl, rr)
        }
        e.mkey := key
        e.built := true
        return true
    }

    static _FreeMask(e) {
        if !e.HasProp("mdc") {
            return
        }
        if e.mdc {
            if e.obm {
                DllCall("gdi32\SelectObject", "Ptr", e.mdc, "Ptr", e.obm)
            }
            DllCall("gdi32\DeleteDC", "Ptr", e.mdc)
        }
        if e.hbm {
            DllCall("gdi32\DeleteObject", "Ptr", e.hbm)
        }
        e.mdc := 0
        e.hbm := 0
        e.obm := 0
        e.built := false
        e.mkey := ""
    }

    ; withBitmap: hand the mask to the window; otherwise only change the overall opacity (the fade)
    static _ULW(e, withBitmap) {
        blend := Buffer(4, 0)
        NumPut("UChar", e.alpha, blend, 2)    ; SourceConstantAlpha: the dim level x fade
        NumPut("UChar", 1, blend, 3)          ; AC_SRC_ALPHA: use the per-pixel alpha of the mask
        if withBitmap {
            sz := Buffer(8, 0)
            NumPut("Int", e.w, sz, 0)
            NumPut("Int", e.h, sz, 4)
            src := Buffer(8, 0)
            DllCall("UpdateLayeredWindow", "Ptr", e.ov.Hwnd, "Ptr", 0, "Ptr", 0, "Ptr", sz, "Ptr", e.mdc, "Ptr", src, "UInt", 0, "Ptr", blend, "UInt", 2)
        } else {
            DllCall("UpdateLayeredWindow", "Ptr", e.ov.Hwnd, "Ptr", 0, "Ptr", 0, "Ptr", 0, "Ptr", 0, "Ptr", 0, "UInt", 0, "Ptr", blend, "UInt", 2)
        }
    }

    ; Keeps an overlay directly above its app window (it is not owned any more). Only reorders when the app was raised above it.
    static _KeepAbove(e) {
        ov := 0
        try ov := e.ov.Hwnd
        if (!ov || !DllCall("IsWindow", "Ptr", ov, "Int") || !DllCall("IsWindow", "Ptr", e.hwnd, "Int")) {
            return
        }
        h := e.hwnd
        above := false
        Loop 300 {
            h := DllCall("GetWindow", "Ptr", h, "UInt", 3, "Ptr")    ; GW_HWNDPREV: the window one step higher in the z-order
            if !h {
                break
            }
            if (h = ov) {
                above := true
                break
            }
        }
        if above {
            return
        }
        prev := DllCall("GetWindow", "Ptr", e.hwnd, "UInt", 3, "Ptr")
        after := prev
        if !prev {
            after := (DllCall(WinLongFn("Get"), "Ptr", e.hwnd, "Int", -20, "Ptr") & 0x8) ? -1 : 0    ; app is topmost : top
        }
        DllCall("SetWindowPos", "Ptr", ov, "Ptr", after, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x0013)    ; NOMOVE | NOSIZE | NOACTIVATE
    }

    ; The app window an overlay belongs to (0 when the handle is not one of our overlays)
    static _OvApp(h) {
        for key, e in PanelZones._Ov {
            ovHwnd := 0
            try ovHwnd := e.ov.Hwnd
            if (ovHwnd && ovHwnd = h) {
                return e.hwnd
            }
        }
        return 0
    }

    ; Clips the overlay to the freeform polygon. Inverted zones: clips it to the whole window minus the polygon.
    static _ApplyRegion(e) {
        n := e.abs.Length
        if (n < 3) {
            return
        }
        inv := !!e.z.inv
        buf := Buffer(8 * n, 0)
        for i, p in e.abs {
            ; GDI polygon regions leave out the right / bottom edge: push those points 1 px out so the edge is covered.
            ; (Not for inverted zones: the hole must be exactly the zone.)
            NumPut("Int", p[1] - e.x + (!inv && p[1] = e.x + e.w ? 1 : 0), buf, (i - 1) * 8)
            NumPut("Int", p[2] - e.y + (!inv && p[2] = e.y + e.h ? 1 : 0), buf, (i - 1) * 8 + 4)
        }
        rgn := DllCall("gdi32\CreatePolygonRgn", "Ptr", buf, "Int", n, "Int", 2, "Ptr")    ; 2 = WINDING
        if !rgn {
            return
        }
        if inv {
            full := DllCall("gdi32\CreateRectRgn", "Int", 0, "Int", 0, "Int", e.w, "Int", e.h, "Ptr")
            if !full {
                DllCall("gdi32\DeleteObject", "Ptr", rgn)
                return
            }
            DllCall("gdi32\CombineRgn", "Ptr", full, "Ptr", full, "Ptr", rgn, "Int", 4)    ; RGN_DIFF: window minus zone
            DllCall("gdi32\DeleteObject", "Ptr", rgn)
            rgn := full
        }
        DllCall("user32\SetWindowRgn", "Ptr", e.ov.Hwnd, "Ptr", rgn, "Int", 1)        ; Windows owns the region now
        e.hasRgn := true
    }

    ; True when the point (x, y) counts as "on the zone": inside the shape, or for an inverted zone inside the window but outside the shape
    static _ZoneHit(z, e, rc, x, y) {
        inPoly := PanelZones._PtInPoly(x, y, e.abs)
        if z.inv {
            return !inPoly && x >= rc.l && x < rc.r && y >= rc.t && y < rc.b
        }
        return inPoly
    }

    static _PtInPoly(x, y, pts) {
        n := pts.Length
        if (n < 3) {
            return false
        }
        inside := false
        j := n
        Loop n {
            i := A_Index
            xi := pts[i][1], yi := pts[i][2], xj := pts[j][1], yj := pts[j][2]
            if ((yi > y) != (yj > y)) && (x < (xj - xi) * (y - yi) / (yj - yi) + xi) {
                inside := !inside
            }
            j := i
        }
        return inside
    }

    static _ClearOverlays() {
        for key, e in PanelZones._Ov {
            try PanelZones._FreeMask(e)
            try e.ov.Destroy()
        }
        PanelZones._Ov := Map()
    }

    ; =========================================================================
    ; 3. Picker: choose a window, isolate it, draw as many rectangles / freeform shapes as you want
    ; =========================================================================
    ; =========================================================================
    ; Export / import of all zones (positions, shapes and every per-zone and per-app setting)
    ; =========================================================================
    static ExportZones() {
        if (PanelZones._Picking || !PanelZones._DEnabled) {
            return
        }
        if (PanelZones._DZones.Length = 0) {
            MsgBox("There are no zones to export yet.", "Panel Zones", 0x40)
            return
        }
        f := FileSelect("S16", A_Desktop "\OLED Engine zones.ini", "Export zones", "Zones (*.ini)")
        if (f = "") {
            return
        }
        if !RegExMatch(f, "i)\.ini$") {
            f .= ".ini"
        }
        try {
            if FileExist(f) {
                FileDelete(f)
            }
            apps := PanelZones._CloneApps(PanelZones._DApps)
            for exe in PanelZones._AppNames(apps) {
                if !PanelZones._HasZones(exe) {
                    apps.Delete(exe)
                }
            }
            PanelZones._WriteIni(f, PanelZones._DEnabled, PanelZones._DDim, PanelZones._DFade, apps, PanelZones._DZones)
            IniWrite("PanelZones", f, "Export", "Format")
            IniWrite(1, f, "Export", "Version")
        } catch as err {
            MsgBox("The zones could not be exported: " err.Message, "Panel Zones", 0x10)
            return
        }
        MsgBox(PanelZones._DZones.Length " zone(s) exported to:`n" f, "Panel Zones", 0x40)
    }

    static ImportZones() {
        if (PanelZones._Picking || !PanelZones._DEnabled) {
            return
        }
        f := FileSelect(3, A_Desktop, "Import zones", "Zones (*.ini)")
        if (f = "") {
            return
        }
        data := ""
        try {
            data := PanelZones._ReadIni(f)
        } catch as err {
            MsgBox("That file could not be read: " err.Message, "Panel Zones", 0x10)
            return
        }
        if (!IsObject(data) || data.zones.Length = 0) {
            MsgBox("That file contains no zones.", "Panel Zones", 0x30)
            return
        }
        n := data.zones.Length
        ans := MsgBox("This file has " n " zone(s) for " data.apps.Count " app(s).`n`nYes = add them to your current zones`nNo = replace all current zones with them`nCancel = do nothing", "Import zones", 3 + 32)
        if (ans = "Cancel") {
            return
        }
        firstIdx := 1
        if (ans = "Yes") {
            firstIdx := PanelZones._DZones.Length + 1
            for z in data.zones {
                PanelZones._DZones.Push(z)
            }
            for exe, a in data.apps {
                if !PanelZones._DApps.Has(exe) {
                    PanelZones._DApps[exe] := a
                }
            }
        } else {
            PanelZones._DZones := data.zones
            PanelZones._DApps := data.apps
            PanelZones._Expanded := PanelZones._NewMap()
        }
        z1 := PanelZones._DZones[firstIdx]
        PanelZones._Expanded[z1.exe] := true
        PanelZones._FillTree({ kind: "zone", exe: z1.exe, idx: firstIdx })
        PanelZones._Dirty()
        PanelZones.Preview(PanelZones._HoldMs)
    }

    ; Height (in 96-dpi units) that the wrapped text of a Text control needs, measured with the control's own font and width
    static _TextH(ctrl) {
        hdc := DllCall("GetDC", "Ptr", ctrl.Hwnd, "Ptr")
        if !hdc {
            return 80
        }
        hFont := SendMessage(0x31, 0, 0, ctrl)    ; WM_GETFONT
        oldFont := hFont ? DllCall("SelectObject", "Ptr", hdc, "Ptr", hFont, "Ptr") : 0
        cr := Buffer(16, 0)
        DllCall("GetClientRect", "Ptr", ctrl.Hwnd, "Ptr", cr)
        rc := Buffer(16, 0)
        NumPut("Int", NumGet(cr, 8, "Int"), rc, 8)
        DllCall("DrawTextW", "Ptr", hdc, "Str", ctrl.Text, "Int", -1, "Ptr", rc, "UInt", 0x400 | 0x10 | 0x800)    ; CALCRECT | WORDBREAK | NOPREFIX
        if oldFont {
            DllCall("SelectObject", "Ptr", hdc, "Ptr", oldFont, "Ptr")
        }
        DllCall("ReleaseDC", "Ptr", ctrl.Hwnd, "Ptr", hdc)
        hPx := NumGet(rc, 12, "Int") - NumGet(rc, 4, "Int") + 6    ; a little slack so the last line is never clipped
        ctrl.Move(, , , hPx)
        return Ceil(hPx * 96 / A_ScreenDPI)
    }

    ;; Applies the current light / dark theme to every control of a popup window (the help text block gets the plain text style)
    static _ThemePopup(g, dark, helpCtrl := "") {
        global ThemeBgRgb, ThemeBorderRgb
        ApplyGuiTheme(g, dark)
        DllCall("SetPropW", "Ptr", g.Hwnd, "Str", "OENoBackdrop", "Ptr", 1)    ; custom-drawn switches paint the theme colour, not glass black
        ; completely strip backdrop & extended glass frame so text never vanishes on a second monitor
        noMargins := Buffer(16, 0)
        try DllCall("dwmapi\DwmExtendFrameIntoClientArea", "Ptr", g.Hwnd, "Ptr", noMargins)
        try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", g.Hwnd, "UInt", 38, "Int*", 1, "UInt", 4)      ; DWMSBT_NONE
        try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", g.Hwnd, "UInt", 1029, "Int*", 0, "UInt", 4)    ; older Mica switch
        try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", g.Hwnd, "UInt", 35, "UInt*", RgbToBgr(ThemeBgRgb), "UInt", 4)
        try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", g.Hwnd, "UInt", 34, "UInt*", RgbToBgr(ThemeBorderRgb), "UInt", 4)
       try BackdropSetCachedMode(g.Hwnd, "")
        bgHex := Format("{:06X}", ThemeBgRgb)
        g.BackColor := bgHex
        for hwnd, c in g {
            if (c.Type = "UpDown" || c.Type = "Radio") {
                continue
            }
            isHelp := IsObject(helpCtrl) && c.Hwnd = helpCtrl.Hwnd
            StyleControlTheme(c, dark, isHelp)
            if (c.Type = "CheckBox") {
                try c.Opt("Background" bgHex)
                try c.Redraw()
            }
        }
    }

    static AddZoneFlow() {
        if (PanelZones._Picking || !PanelZones._DEnabled) {
            return
        }
        g := PanelZones._Gui
        PanelZones._Picking := true
        SetTimer(PanelZonesHoldAwake, 250)    ; [draw-awake] no auto dim on the monitor you are drawing on
        PanelZones._ClearOverlays()
        ToolTip(, , , 4)
        if IsObject(g) {
            try g.Hide()
        }
        lastKey := ""
        changed := false
        ghosts := Map()    ; [keep-visible] exe -> the finished zones still drawn on that app's window after "Another App"
        swapHwnd := 0    ; [zone-swap] set when another app's zones were clicked: open that window without the picker
        swapX := 0
        swapY := 0
        ; [zone-cancel] the draft as it was before this session, so Cancel can put it back
        before := { zones: PanelZones._CloneZones(PanelZones._DZones), apps: PanelZones._CloneApps(PanelZones._DApps)
            , idx: PanelZones._SelIdx }
        discard := false
        try {
            Sleep(250)
            Loop {
                clicked := swapHwnd
                hwnd := clicked ? clicked : PanelZones._PickWindow()
                swapHwnd := 0
                if !hwnd {    ; picker cancelled after "Another App": Done was never pressed
                    if changed {
                        discard := MsgBox("Keep the zones you drew?`n`nNo = discard everything from this session", "Panel Zones", 4 + 32 + 262144) = "No"
                    }
                    break
                }
                picked := ""
                try picked := WinGetProcessName("ahk_id " hwnd)
                if (picked = "") {
                    break
                }
                ; picked again: its picture stays up until the editor has painted over it (no blink)
                oldGh := ghosts.Has(picked) ? ghosts.Delete(picked) : 0
                ; [add-edit] one editor for both: the app's existing zones are shown on the clicked window, together with new ones
                res := PanelZones._EditOnWindow(hwnd, picked, 0, true, ghosts, clicked ? [swapX, swapY] : 0, oldGh, changed)
                if !IsObject(res) {
                    break
                }
                if res.lost {
                    MsgBox("The window moved, changed size or was closed, so the editor was closed and nothing was changed there.", "Panel Zones", 0x30)
                }
                if (!res.ok && !res.lost) {    ; Cancel / Esc / close: throw away the whole session
                    discard := true
                    break
                }
                if (res.ok && res.touched) {    ; nothing changed = no "unsaved changes"
                    sel := PanelZones._EditApply(picked, res)
                    changed := true
                    lastKey := IsObject(sel) ? sel : ""
                    if IsObject(sel) {
                        PanelZones._Expanded[picked] := true
                    }
                }
                if !res.next {
                    break
                }
                if res.ghost {    ; the editor's own drawing stays on screen as this app's picture
                    ghosts[picked] := res.ghost
                }
                if res.swapHwnd {
                    swapHwnd := res.swapHwnd
                    swapX := res.swapX
                    swapY := res.swapY
                }
            }
        } catch as err {
            MsgBox("The zone picker stopped: " err.Message, "Panel Zones", 0x10)
        }
        for , gh in ghosts {
            PanelZones._GhostFree(gh)
        }
        PanelZones._Picking := false
        if discard {
            PanelZones._DZones := before.zones
            PanelZones._DApps := before.apps
            PanelZones._SelIdx := before.idx
            changed := false
        }
        if changed {    ; [smooth-return] update the table while the window is still hidden, so nothing changes after it appears
            PanelZones._FillTree(lastKey)
            PanelZones._Dirty()
        }
        PanelZones._ShowSmooth(g)
        if changed {
            PanelZones.Preview(PanelZones._HoldMs)
        }
    }

    ; =========================================================================
    ; 3b. Zone editor: every zone of one app, shown together on its real window
    ;     Click = select, drag = move, handles = resize, freeform points = reshape, empty spot = draw a new rectangle.
    ;     Names are written inside the zones, zones are see-through, Del / the button deletes. OK keeps, Cancel rolls everything back.
    ;     Works on copies of the zones, so nothing changes until OK.
    ; =========================================================================
    static EditZonesFlow(focusIdx := 0) {
        if (PanelZones._Picking || !PanelZones._DEnabled) {
            return
        }
        exe := PanelZones._SelExe
        if (exe = "" || !PanelZones._HasZones(exe)) {
            MsgBox("This app has no zones yet. Use 'Add Zones' to draw the first one.", "Panel Zones", 0x40)
            return
        }
        if (focusIdx < 1 || focusIdx > PanelZones._DZones.Length || PanelZones._DZones[focusIdx].exe != exe) {
            focusIdx := PanelZones._SelIdx
        }
        ref := ""
        for i, z in PanelZones._DZones {
            if (z.exe = exe && (!IsObject(ref) || i = focusIdx)) {
                ref := z
            }
        }
        hwnd := PanelZones._FindAppWindow(exe, ref)
        if !hwnd {
            MsgBox("Open a window of " exe " (not minimized) so its zones can be shown on it, then press Edit Zones again.", "Panel Zones", 0x30)
            return
        }
        g := PanelZones._Gui
        PanelZones._Picking := true
        SetTimer(PanelZonesHoldAwake, 250)    ; [draw-awake] no auto dim on the monitor you are drawing on
        PanelZones._ClearOverlays()
        ToolTip(, , , 4)
        if IsObject(g) {
            try g.Hide()
        }
        res := ""
        try {
            Sleep(250)
            res := PanelZones._EditOnWindow(hwnd, exe, focusIdx)
        } catch as err {
            MsgBox("The zone editor stopped: " err.Message, "Panel Zones", 0x10)
        }
        PanelZones._Picking := false
        ok := IsObject(res) && res.ok
        if ok {    ; [smooth-return] update the table before the window appears
            sel := PanelZones._EditApply(exe, res)
            PanelZones._FillTree(sel)
            PanelZones._Dirty()
        }
        PanelZones._ShowSmooth(g)
        if (IsObject(res) && res.lost) {
            MsgBox("The window moved, changed size or was closed, so the editor was closed and nothing was changed.", "Panel Zones", 0x30)
        }
        if ok {
            PanelZones.Preview(PanelZones._HoldMs)
        }
    }

    ; [smooth-return] Brings Settings back already painted (no fade): kept invisible (cloaked) until every control has drawn
    static _ShowSmooth(g) {
        if !IsObject(g) {
            return
        }
        try {
            hwnd := g.Hwnd
            DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd, "UInt", 13, "Int*", 1, "UInt", 4)    ; DWMWA_CLOAK
            try {
                g.Show()
                DllCall("RedrawWindow", "Ptr", hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x0181)    ; INVALIDATE | ALLCHILDREN | UPDATENOW
                Sleep(30)
            } finally {
                DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd, "UInt", 13, "Int*", 0, "UInt", 4)
            }
            WinActivate("ahk_id " hwnd)
        }
    }

    ; Double-click on a row of the zones table opens the editor with that zone selected
    static _EditRow(row) {
        if (row < 1 || PanelZones._LvLocked) {
            return
        }
        PanelZones._PickRow(row)
        PanelZones.EditZonesFlow(PanelZones._SelIdx)
    }

    ; The app's biggest normal window (one the reference zone applies to is preferred by its title filter); 0 = none open
    static _FindAppWindow(exe, ref) {
        ownPid := DllCall("GetCurrentProcessId", "UInt")
        best := 0
        bestArea := 0
        oldCtx := DllCall("SetThreadDpiAwarenessContext", "Ptr", -4, "Ptr")
        try {
            for hwnd in WinGetList("ahk_exe " exe) {
                if (!PanelZones._IsPickableWindow(hwnd, ownPid) || !PanelZones._IsMainWindow(hwnd, ref)) {
                    continue
                }
                rc := PanelZones._WinRect(hwnd)
                if rc {
                    area := (rc.r - rc.l) * (rc.b - rc.t)
                    if (area > bestArea) {
                        best := hwnd
                        bestArea := area
                    }
                }
            }
        } finally {
            if oldCtx {
                DllCall("SetThreadDpiAwarenessContext", "Ptr", oldCtx, "Ptr")
            }
        }
        return best
    }

    ; Puts the result of an OK back into the draft: edited zones replace their originals, deleted ones go, new ones are added
    static _EditApply(exe, res) {
        zs := PanelZones._DZones
        for it in res.items {
            if (it.idx > 0) {
                zs[it.idx] := it.z
            }
        }
        goneSet := Map()
        for idx in res.gone {
            goneSet[idx] := true
        }
        i := zs.Length
        while (i >= 1) {
            if goneSet.Has(i) {
                zs.RemoveAt(i)
            }
            i -= 1
        }
        for it in res.items {
            if (it.idx = 0) {
                zs.Push(it.z)
            }
        }
        if !PanelZones._HasZones(exe) {
            if PanelZones._DApps.Has(exe) {
                PanelZones._DApps.Delete(exe)
            }
            PanelZones._SelIdx := 0
            return ""
        }
        if !PanelZones._DApps.Has(exe) {
            PanelZones._DApps[exe] := PanelZones._NewApp(exe)
        }
        if IsObject(res.sel) {
            for j, z in zs {
                if (ObjPtr(z) = ObjPtr(res.sel)) {
                    return { kind: "zone", exe: exe, idx: j }
                }
            }
        }
        return { kind: "app", exe: exe, idx: 0 }
    }

    ; [keep-visible] Turns the editor's tint + outline layers into a click-through picture just above their window
    static _GhostStack(gh) {
        for lyr in [gh.fill, gh.line] {
            DllCall("SetWindowPos", "Ptr", lyr.gu.Hwnd, "Ptr", -2, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x13)    ; not topmost
            above := DllCall("GetWindow", "Ptr", gh.hwnd, "UInt", 3, "Ptr")
            if (above && above != lyr.gu.Hwnd) {
                DllCall("SetWindowPos", "Ptr", lyr.gu.Hwnd, "Ptr", above, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x13)
            }
            PanelZones._EditBlit(gh, lyr)
        }
    }

    ; [zone-swap] An app that is activated rises above its (not owned) ghost layers: put them back on top of it
    static _GhostKeepAbove(gh) {
        if !DllCall("IsWindow", "Ptr", gh.hwnd, "Int") {
            return
        }
        h := gh.hwnd
        Loop 300 {
            h := DllCall("GetWindow", "Ptr", h, "UInt", 3, "Ptr")    ; the window one step higher
            if !h {
                break
            }
            if (h = gh.line.gu.Hwnd) {
                return
            }
        }
        PanelZones._GhostStack(gh)
    }

    ; [zone-swap] HotIf test for the left button: true only while the pointer is over an app that shows ghost zones
    static _SwapCheck(*) {
        return PanelZones._SwapTarget() != 0
    }

    static _SwapTarget() {
        st := PanelZones._SwapSt
        if (!IsObject(st) || st.done || st.asking || st.mode) {
            return 0
        }
        target := 0
        oldCtx := DllCall("SetThreadDpiAwarenessContext", "Ptr", -4, "Ptr")
        try {
            pt := Buffer(8, 0)
            DllCall("GetCursorPos", "Ptr", pt)
            under := DllCall("WindowFromPoint", "Int64", NumGet(pt, 0, "Int64"), "Ptr")    ; ghosts are click-through
            root := under ? DllCall("GetAncestor", "Ptr", under, "UInt", 2, "Ptr") : 0
            for , gh in st.ghosts {
                if (root && gh.hwnd = root) {
                    target := { hwnd: root, x: NumGet(pt, 0, "Int"), y: NumGet(pt, 4, "Int") }
                    break
                }
            }
        } finally {
            if oldCtx {
                DllCall("SetThreadDpiAwarenessContext", "Ptr", oldCtx, "Ptr")
            }
        }
        return target
    }

    ; [zone-swap] The click is swallowed (the app never gets it): keep this app's changes and open the clicked one
    static _SwapClick(*) {
        t := PanelZones._SwapTarget()
        if !t {
            return
        }
        st := PanelZones._SwapSt
        st.swapHwnd := t.hwnd
        st.swapX := t.x
        st.swapY := t.y
        st.next := true
        PanelZones._EditFinish(st, true)
    }

    static _SwapHotkey(on) {
        if !PanelZones._SwapIfFn {
            PanelZones._SwapIfFn := ObjBindMethod(PanelZones, "_SwapCheck")
            PanelZones._SwapFn := ObjBindMethod(PanelZones, "_SwapClick")
        }
        HotIf(PanelZones._SwapIfFn)
        try {
            if on {
                Hotkey("*LButton", PanelZones._SwapFn, "On")
            } else {
                Hotkey("*LButton", "Off")
            }
        }
        HotIf()
    }

    static _GhostFree(gh) {
        for lyr in [gh.fill, gh.line] {
            PanelZones._EditFreeLayer(lyr)
        }
    }

    static _EditOnWindow(hwnd, exe, focusIdx, create := false, ghosts := 0, clickAt := 0, oldGh := 0, prior := false) {
        oldCtx := DllCall("SetThreadDpiAwarenessContext", "Ptr", -4, "Ptr")    ; same physical-pixel space the live overlays use
        try {
            return PanelZones._EditSession(hwnd, exe, focusIdx, create, ghosts, clickAt, oldGh, prior)
        } finally {
            if oldCtx {
                DllCall("SetThreadDpiAwarenessContext", "Ptr", oldCtx, "Ptr")
            }
        }
    }

    ; Shapes in the editor are kept in window-local pixels (0,0 = top-left of the window frame) and converted back on OK
    static _EditSession(hwnd, exe, focusIdx, create := false, ghosts := 0, clickAt := 0, oldGh := 0, prior := false) {
        seamless := IsObject(oldGh)    ; switching back to an app whose zones are already on screen
        if !seamless {
            try WinActivate("ahk_id " hwnd)
            Sleep(250)
        }
        handoff := 0
        rc := PanelZones._WinRect(hwnd)
        if !rc {
            if oldGh {
                PanelZones._GhostFree(oldGh)
            }
            MsgBox("That window can't be used right now (minimized or hidden).", "Panel Zones", 0x30)
            return ""
        }
        st := { hwnd: hwnd, exe: exe, rc: rc, w: rc.r - rc.l, h: rc.b - rc.t, bsC: PanelZones._Basis(hwnd, rc), dpi: PanelZones._WinDpi(hwnd)
            , items: [], gone: [], sel: 0, uid: 0, mode: "", lmx: -99999, lmy: -99999, prevBox: "", area: "", hnd: 0, vtx: 0, pts0: [], box0: 0, mx0: 0, my0: 0, x0: 0, y0: 0, nx: 0, ny: 0
            , cur: 32515, dirty: true, done: false, ok: false, lost: false, busy: false, touched: false, asking: false
            , cap: 0, fill: 0, line: 0, font: 0, keyBr: 0, rcBuf: Buffer(16, 0)
            , tb: 0, ddl: 0, edName: 0, btnDel: 0, cnt: 0, free: false, inv: false, trace: [], next: false, chkInv: 0, off: [], ren: 0, renEd: 0, renIt: 0, clickT: 0, clickUid: 0, clickX: 0, clickY: 0
            , ghosts: IsObject(ghosts) ? ghosts : Map(), swapHwnd: 0, swapX: 0, swapY: 0, prior: prior }
        NumPut("Int", st.w, st.rcBuf, 8)
        NumPut("Int", st.h, st.rcBuf, 12)
        for i, z0 in PanelZones._DZones {
            if (z0.exe != exe || !PanelZones._IsMainWindow(hwnd, z0)) {
                continue
            }
            st.uid += 1
            it := { uid: st.uid, idx: i, z: PanelZones._CloneZones([z0])[1], pts: [], moved: false, isNew: false }
            PanelZones._EditLayoutItem(st, it)
            st.items.Push(it)
            if (i = focusIdx) {
                st.sel := it
            }
        }
        if (st.items.Length = 0 && !create) {
            MsgBox("None of this app's zones apply to the window that is open (see the window title filter of its zones).", "Panel Zones", 0x30)
            return ""
        }
        if IsObject(clickAt) {    ; [zone-swap] select the zone that was clicked to get here
            for it in st.items {
                if PanelZones._EditInside(it, clickAt[1] - rc.l, clickAt[2] - rc.t) {
                    st.sel := it    ; the last match is the topmost one
                }
            }
        }
        if (!IsObject(st.sel) && st.items.Length) {
            st.sel := st.items[1]
        }
        cursorFn := ""
        delFn := ""
        escFn := ""
        enterFn := ""
        try {
            st.cap  := PanelZones._EditLayer(rc, "cap")
            st.fill := PanelZones._EditLayer(rc, "fill")
            st.line := PanelZones._EditLayer(rc, "line")
            st.keyBr := DllCall("gdi32\CreateSolidBrush", "UInt", 0xFF00FF, "Ptr")
            st.font := DllCall("gdi32\CreateFontW", "Int", -15, "Int", 0, "Int", 0, "Int", 0, "Int", 600, "UInt", 0, "UInt", 0, "UInt", 0
                , "UInt", 1, "UInt", 0, "UInt", 0, "UInt", 4, "UInt", 0, "WStr", "Segoe UI", "Ptr")

            if seamless {
                for lyr in [st.fill, st.line] {
                    DllCall("RedrawWindow", "Ptr", lyr.gu.Hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x0105)
                }
                WinSetTransColor("FF00FF 85", "ahk_id " st.fill.gu.Hwnd)
                WinSetTransColor("FF00FF 255", "ahk_id " st.line.gu.Hwnd)
                PanelZones._EditPaint(st)
                DllCall("dwmapi\DwmFlush")
                PanelZones._GhostFree(oldGh)
                oldGh := 0
                try WinActivate("ahk_id " hwnd)
            }

            dark := UI_Dark_Mode
            tb := Gui("+AlwaysOnTop +ToolWindow", (create ? "Draw zones - " : "Edit zones - ") exe)
            st.tb := tb
            tb.MarginX := 16
            tb.MarginY := 14
            tb.SetFont("s9", "Segoe UI")
            tbHelp := tb.AddText("x16 y14 w528", "Drag on an empty spot to draw a zone. Click a zone to select it, drag it to move it, drag a handle to resize it (freeform zone: drag a point to reshape it). Right-click cancels a drag. Del deletes the selected zone. Done keeps the changes, Cancel throws them away." (st.ghosts.Count ? " Click another app's zones to switch to it (Done keeps every app, Cancel discards every app)." : ""))
            StyleControlTheme(tbHelp, dark, true)
            ey := 14 + PanelZones._TextH(tbHelp) + 16
            tb.AddText("x16 y" ey " w36 h24 +0x200", "Zone:")
            st.ddl := tb.AddDropDownList("x56 y" ey " w236 r12")
            tb.AddText("x308 y" ey " w40 h24 +0x200", "Name:")
            st.edName := PanelZones._FlatEdit(tb, 352, ey, 192)
            ry := ey + 38
            fg := dark ? "FFFFFF" : "000000"
            rbRect := tb.AddRadio("x16 y" ry " w100 h24 -Theme Checked c" fg, "Rectangle")
            rbFree := tb.AddRadio("x122 y" ry " w90 h24 -Theme c" fg, "Freeform")
            st.chkInv := tb.AddCheckbox("x224 y" ry " w320 h24", "Invert: dim everything except this zone")
            oy := ry + 36
            tb.AddText("x16 y" oy " w84 h24 +0x200", "Edge offsets")
            for i, nm in ["Left", "Top", "Right", "Bottom"] {
                gx := 100 + (i - 1) * 111
                tb.AddText("x" gx " y" oy " w46 h24 Right +0x200", nm ":")
                st.off.Push(PanelZones._FlatEdit(tb, gx + 50, oy, 54, "Number Limit5"))
            }
            ey2 := oy + 40
            st.btnDel := tb.AddButton("x16 y" ey2 " w110 h28", "Delete Zone")
            st.cnt := tb.AddText("x138 y" ey2 " w86 h28 +0x200", "")
            btnNext := create ? tb.AddButton("x228 y" ey2 " w100 h28", "Another App") : 0
            btnOk := tb.AddButton("x336 y" ey2 " w100 h28", "Done")
            btnCancel := tb.AddButton("x444 y" ey2 " w100 h28", "Cancel")
            PanelZones._ThemePopup(tb, dark, tbHelp)
            if dark {    ; [ddl-dark] with a custom theme colour the general styling leaves this box light: give it the dark combo style
                DllCall("uxtheme\SetWindowTheme", "Ptr", st.ddl.Hwnd, "Str", "DarkMode_CFD", "Ptr", 0)
            }
            st.ddl.OnEvent("Change", (c, *) => PanelZones._EditPickList(st, c))
            st.edName.OnEvent("Change", (c, *) => PanelZones._EditRename(st, c))
            st.edName.OnEvent("LoseFocus", (*) => PanelZones._EditSyncUi(st))
            st.btnDel.OnEvent("Click", (*) => PanelZones._EditDelete(st))
            btnOk.OnEvent("Click", (*) => PanelZones._EditFinish(st, true))
            btnCancel.OnEvent("Click", (*) => PanelZones._EditFinish(st, false))
            tb.OnEvent("Close", (*) => PanelZones._EditFinish(st, false))
            rbRect.OnEvent("Click", (*) => st.free := false)
            rbFree.OnEvent("Click", (*) => st.free := true)
            st.chkInv.OnEvent("Click", (c, *) => PanelZones._EditInvert(st, c))
            for ed in st.off {
                ed.OnEvent("Change", (*) => PanelZones._EditOffsets(st))
            }
            if btnNext {
                btnNext.OnEvent("Click", (*) => (st.next := true, PanelZones._EditFinish(st, true)))
            }
            PanelZones._EditSyncUi(st)

            ; toolbar above the window if there is room, otherwise inside its top edge
            tb.Show("NA w560")
            tbRc := Buffer(16, 0)
            DllCall("GetWindowRect", "Ptr", tb.Hwnd, "Ptr", tbRc)
            tbW := NumGet(tbRc, 8, "Int") - NumGet(tbRc, 0, "Int")
            tbH := NumGet(tbRc, 12, "Int") - NumGet(tbRc, 4, "Int")
            monTop := 0
            mi := Buffer(40, 0)
            NumPut("UInt", 40, mi, 0)
            hMon := DllCall("MonitorFromWindow", "Ptr", hwnd, "UInt", 2, "Ptr")
            if (hMon && DllCall("GetMonitorInfoW", "Ptr", hMon, "Ptr", mi)) {
                monTop := NumGet(mi, 24, "Int")
            }
            tx := rc.l + Max(0, (st.w - tbW) // 2)
            ty := (rc.t - tbH - 8 >= monTop) ? rc.t - tbH - 8 : rc.t + 8
            WinMove(tx, ty, , , "ahk_id " tb.Hwnd)
            try WinActivate("ahk_id " tb.Hwnd)

            cursorFn := (wParam, lParam, msg, hWnd) => PanelZones._EditCursor(st, hWnd)
            OnMessage(0x20, cursorFn)
            ; Delete / Esc / Enter act on the editor, except while a name is being typed (then Delete keeps its normal meaning)
            delFn   := (*) => ((WinGetClass("ahk_id " DllCall("GetFocus", "Ptr")) = "Edit") ? Send("{Delete}") : PanelZones._EditDelete(st))
            escFn   := (*) => st.ren ? PanelZones._EditRenameEnd(st, false) : (st.mode ? PanelZones._EditAbortDrag(st) : PanelZones._EditFinish(st, false))
            enterFn := (*) => (st.ren ? PanelZones._EditRenameEnd(st, true) : PanelZones._EditFinish(st, true))
            Hotkey("$Delete", delFn, "On")
            Hotkey("$Escape", escFn, "On")
            Hotkey("$Enter", enterFn, "On")
            if st.ghosts.Count {
                PanelZones._SwapSt := st
                PanelZones._SwapHotkey(true)
            }

            prevL := seamless && GetKeyState("LButton", "P")    ; the switching click may still be held: not a new drag
            lastRaise := 0
            lastChk := A_TickCount
            lastPaint := 0
            fadeFrom := 0, fadeMs := 220, faded := seamless    ; [edit-fade] the fade starts after the first paint
            DllCall("winmm\timeBeginPeriod", "UInt", 1)    ; [drag-smooth] without this Sleep lasts about 16 ms
            while !st.done {
                now := A_TickCount
                ; [dropdown-fix] while the zone list is open: no re-stacking (it covered the list) and no zone clicks through it
                if SendMessage(0x157, 0, 0, st.ddl.Hwnd) {    ; CB_GETDROPPEDSTATE
                    prevL := true
                    Sleep(20)
                    continue
                }
                if (!st.mode && now - lastRaise >= 200) {
                    lastRaise := now
                    ; [no-flicker] rename box, toolbar, then the layers slotted UNDER them, so nothing is ever painted over the toolbar
                    above := -1    ; TOPMOST
                    for win in [st.ren, tb, st.line.gu, st.fill.gu, st.cap.gu] {
                        if win {
                            DllCall("SetWindowPos", "Ptr", win.Hwnd, "Ptr", above, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x13)
                            above := win.Hwnd
                        }
                    }
                    for , gh in st.ghosts {
                        PanelZones._GhostKeepAbove(gh)
                    }
                }
                if (now - lastChk >= 250) {
                    lastChk := now
                    rcNow := DllCall("IsWindow", "Ptr", hwnd, "Int") ? PanelZones._WinRect(hwnd) : 0
                    if (!rcNow || rcNow.l != rc.l || rcNow.t != rc.t || rcNow.r != rc.r || rcNow.b != rc.b) {
                        st.lost := true
                        st.done := true
                        break
                    }
                }
                pt := Buffer(8, 0)
                DllCall("GetCursorPos", "Ptr", pt)
                cx := NumGet(pt, 0, "Int")
                cy := NumGet(pt, 4, "Int")
                mx := cx - rc.l
                my := cy - rc.t
                lDown := GetKeyState("LButton", "P")
                if (st.ren && lDown && !prevL && !PanelZones._OverWindow(st.ren.Hwnd, cx, cy)) {
                    PanelZones._EditRenameEnd(st, true)
                }
                if st.mode {
                    PanelZones._EditDrag(st, mx, my, lDown)
                } else if (mx >= 0 && my >= 0 && mx < st.w && my < st.h && !PanelZones._OverWindow(tb.Hwnd, cx, cy) && !(st.ren && PanelZones._OverWindow(st.ren.Hwnd, cx, cy))) {
                    hit := PanelZones._EditHit(st, mx, my)
                    newCur := PanelZones._EditCursorFor(hit)
                    if (newCur != st.cur) {
                        st.cur := newCur
                        DllCall("SetCursor", "Ptr", DllCall("LoadCursorW", "Ptr", 0, "Ptr", newCur, "Ptr"), "Ptr")
                    }
                    if (lDown && !prevL) {
                        dbl := (hit.k = "body" && hit.it.uid = st.clickUid && A_TickCount - st.clickT <= DllCall("GetDoubleClickTime", "UInt")
                            && Abs(mx - st.clickX) <= 6 && Abs(my - st.clickY) <= 6)
                        st.clickUid := (hit.k = "body") ? hit.it.uid : (IsObject(st.sel) ? st.sel.uid : 0)
                        st.clickT := dbl ? 0 : A_TickCount, st.clickX := mx, st.clickY := my
                        if dbl {
                            PanelZones._EditRenameStart(st, hit.it)
                        } else {
                            PanelZones._EditBegin(st, hit, mx, my)
                        }
                    }
                }
                if (st.dirty || now - lastPaint >= 400) {
                    st.dirty := false
                    lastPaint := now
                    PanelZones._EditPaint(st)
                }
                if !faded {
                    fadeFrom := fadeFrom ? fadeFrom : A_TickCount
                    p := Min(1.0, (A_TickCount - fadeFrom) / fadeMs)
                    eased := p * p * (3 - 2 * p)
                    WinSetTransColor("FF00FF " Round(85 * eased), "ahk_id " st.fill.gu.Hwnd)
                    WinSetTransColor("FF00FF " Round(255 * eased), "ahk_id " st.line.gu.Hwnd)
                    faded := (p >= 1.0)
                }
                prevL := lDown
                Sleep(st.mode ? 1 : 10)
            }
            if st.ok {
                for it in st.items {
                    if (it.moved || it.isNew) {
                        PanelZones._EditBake(st, it)
                    }
                }
            }
            selZ := IsObject(st.sel) ? st.sel.z : ""
            if (st.ok && st.next) {    ; [keep-visible] repaint without the selection and keep these layers on screen
                st.sel := 0
                PanelZones._EditPaint(st)
                WinSetTransColor("FF00FF 85", "ahk_id " st.fill.gu.Hwnd)
                WinSetTransColor("FF00FF 255", "ahk_id " st.line.gu.Hwnd)
                handoff := { fill: st.fill, line: st.line, hwnd: hwnd, area: { x: 0, y: 0, w: st.w, h: st.h } }
            }
            return { ghost: handoff, ok: st.ok, touched: st.touched, next: st.ok && st.next, swapHwnd: st.ok ? st.swapHwnd : 0, swapX: st.swapX, swapY: st.swapY, lost: st.lost, items: st.items, gone: st.gone, sel: selZ }
        } finally {
            if PanelZones._SwapSt {
                PanelZones._SwapHotkey(false)
                PanelZones._SwapSt := 0
            }
            DllCall("winmm\timeEndPeriod", "UInt", 1)
            try Hotkey("$Delete", "Off")
            try Hotkey("$Escape", "Off")
            try Hotkey("$Enter", "Off")
            if IsObject(cursorFn) {
                OnMessage(0x20, cursorFn, 0)
            }
            try st.ren.Destroy()
            try st.tb.Destroy()
            if oldGh {
                PanelZones._GhostFree(oldGh)
            }
            if handoff {
                DllCall("gdi32\SelectObject", "Ptr", st.line.mdc, "Ptr", DllCall("gdi32\GetStockObject", "Int", 17, "Ptr"))
            }
            for lyr in (handoff ? [st.cap] : [st.cap, st.fill, st.line]) {
                if IsObject(lyr) {
                    PanelZones._EditFreeLayer(lyr)
                }
            }
            if st.font {
                DllCall("gdi32\DeleteObject", "Ptr", st.font)
            }
            if st.keyBr {
                DllCall("gdi32\DeleteObject", "Ptr", st.keyBr)
            }
            if handoff {
                PanelZones._GhostStack(handoff)
            }
        }
    }

    ; "cap" = invisible layer that takes the mouse (so nothing underneath is clicked); "fill" = see-through tint of the zones;
    ; "line" = outlines, handles and names. fill / line are click-through and colour-keyed (magenta = transparent).
    static _EditLayer(rc, kind) {
        w := rc.r - rc.l
        h := rc.b - rc.t
        if (kind = "cap") {
            gu := Gui("-Caption +AlwaysOnTop +ToolWindow -DPIScale +E0x08000000")
            gu.BackColor := "000000"
            gu.Show("x" rc.l " y" rc.t " w" w " h" h " NA")
            WinSetTransparent(1, "ahk_id " gu.Hwnd)
            return { gu: gu, mdc: 0, bmp: 0, old: 0 }
        }
        gu := Gui("-Caption +AlwaysOnTop +ToolWindow -DPIScale +E0x20 +E0x80000 +E0x08000000")
        gu.BackColor := "FF00FF"
        gu.Show("x" rc.l " y" rc.t " w" w " h" h " NA")
        WinSetTransColor("FF00FF 0", "ahk_id " gu.Hwnd)    ; [edit-fade] starts invisible; the editor loop fades it in
        hdc := DllCall("GetDC", "Ptr", gu.Hwnd, "Ptr")
        mdc := DllCall("gdi32\CreateCompatibleDC", "Ptr", hdc, "Ptr")
        bmp := DllCall("gdi32\CreateCompatibleBitmap", "Ptr", hdc, "Int", w, "Int", h, "Ptr")
        old := DllCall("gdi32\SelectObject", "Ptr", mdc, "Ptr", bmp, "Ptr")
        DllCall("ReleaseDC", "Ptr", gu.Hwnd, "Ptr", hdc)
        ; [no-blink] start the buffer as "all transparent", and use it whenever Windows asks the layer to repaint
        brush := DllCall("gdi32\CreateSolidBrush", "UInt", 0xFF00FF, "Ptr")
        full := Buffer(16, 0)
        NumPut("Int", w, full, 8)
        NumPut("Int", h, full, 12)
        DllCall("user32\FillRect", "Ptr", mdc, "Ptr", full, "Ptr", brush)
        DllCall("gdi32\DeleteObject", "Ptr", brush)
        DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", gu.Hwnd, "UInt", 3, "Int*", 1, "UInt", 4)    ; no show / hide animation
        if !PanelZones._EraseHooked {
            PanelZones._EraseHooked := true
            OnMessage(0x14, ObjBindMethod(PanelZones, "_OnLayerErase"))    ; WM_ERASEBKGND
        }
        PanelZones._Layers[gu.Hwnd] := { mdc: mdc, w: w, h: h }
        return { gu: gu, mdc: mdc, bmp: bmp, old: old }
    }

    static _OnLayerErase(wParam, lParam, msg, hwnd) {
        if PanelZones._Layers.Has(hwnd) {
            L := PanelZones._Layers[hwnd]
            DllCall("gdi32\BitBlt", "Ptr", wParam, "Int", 0, "Int", 0, "Int", L.w, "Int", L.h, "Ptr", L.mdc, "Int", 0, "Int", 0, "UInt", 0x00CC0020)
            return 1
        }
    }

    static _EditFreeLayer(L) {
        try {
            if PanelZones._Layers.Has(L.gu.Hwnd) {
                PanelZones._Layers.Delete(L.gu.Hwnd)
            }
        }
        if L.mdc {
            DllCall("gdi32\SelectObject", "Ptr", L.mdc, "Ptr", L.old)
            DllCall("gdi32\DeleteDC", "Ptr", L.mdc)
        }
        if L.bmp {
            DllCall("gdi32\DeleteObject", "Ptr", L.bmp)
        }
        try L.gu.Destroy()
    }

    static _OverWindow(hwnd, x, y) {
        rc := Buffer(16, 0)
        if !DllCall("GetWindowRect", "Ptr", hwnd, "Ptr", rc, "Int") {
            return false
        }
        return (x >= NumGet(rc, 0, "Int") && x < NumGet(rc, 8, "Int") && y >= NumGet(rc, 4, "Int") && y < NumGet(rc, 12, "Int"))
    }

    ; ---- geometry helpers ----
    static _ClonePts(pts) {
        out := []
        for p in pts {
            out.Push([p[1], p[2]])
        }
        return out
    }

    static _SamePts(a, b) {
        if (a.Length != b.Length) {
            return false
        }
        for i, p in a {
            if (p[1] != b[i][1] || p[2] != b[i][2]) {
                return false
            }
        }
        return true
    }

    static _PtsBox(pts) {
        l := 0x7FFFFFFF, t := 0x7FFFFFFF, r := -0x7FFFFFFF, b := -0x7FFFFFFF
        for p in pts {
            l := Min(l, p[1]), r := Max(r, p[1])
            t := Min(t, p[2]), b := Max(b, p[2])
        }
        return { l: l, t: t, r: r, b: b }
    }

    ; 8 handles of a box, clockwise from the top-left corner: 1 TL, 2 T, 3 TR, 4 R, 5 BR, 6 B, 7 BL, 8 L
    static _HandlePts(bx) {
        cxm := Round((bx.l + bx.r) / 2)
        cym := Round((bx.t + bx.b) / 2)
        return [[bx.l, bx.t], [cxm, bx.t], [bx.r, bx.t], [bx.r, cym], [bx.r, bx.b], [cxm, bx.b], [bx.l, bx.b], [bx.l, cym]]
    }

    ; Area a zone may live in (window-local px): the content area for zones saved relative to it, else the whole frame
    static _EditBounds(st, it) {
        if it.z.cb {
            return PanelZones._EditContent(st)
        }
        return { l: 0, t: 0, r: st.w, b: st.h }
    }

    static _EditContent(st) {
        bs := st.bsC
        l := bs.l - st.rc.l
        t := bs.t - st.rc.t
        return { l: l, t: t, r: l + bs.w, b: t + bs.h }
    }

    ; Where the zone is on screen right now (the same layout code the live overlays use, Expand included)
    static _EditLayoutItem(st, it) {
        e := { hwnd: st.hwnd, z: it.z, key: "", sz: "", winW: 0, winH: 0, rgnPending: false, dirty: false, per: false, abs: [], x: 0, y: 0, w: 1, h: 1 }
        PanelZones._Layout(e, st.rc)
        pts := []
        for p in e.abs {
            pts.Push([p[1] - st.rc.l, p[2] - st.rc.t])
        }
        it.pts := pts
    }

    ; Writes the edited shape back into the zone: fractions of its reference area, re-anchored to the current window, Expand folded in
    static _EditBake(st, it) {
        z := it.z
        bs := z.cb ? st.bsC : { l: st.rc.l, t: st.rc.t, w: st.w, h: st.h }
        if (bs.w < 1 || bs.h < 1) {
            return
        }
        ox := st.rc.l - bs.l
        oy := st.rc.t - bs.t
        box := PanelZones._PtsBox(it.pts)
        src := (z.shape = "rect") ? [[box.l, box.t], [box.r, box.t], [box.r, box.b], [box.l, box.b]] : it.pts
        pts := []
        for p in src {
            pts.Push([Max(0, Min(1, (p[1] + ox) / bs.w)), Max(0, Min(1, (p[2] + oy) / bs.h))])
        }
        z.pts := pts
        z.gl := 0, z.gt := 0, z.gr := 0, z.gb := 0
        if (z.rw > 0) {
            z.rw := bs.w
            z.rh := bs.h
            z.rdpi := st.dpi
        }
        if (z.shape = "rect") {
            z.offL := Max(0, Min(5000, Round(box.l)))
            z.offT := Max(0, Min(5000, Round(box.t)))
            z.offR := Max(0, Min(5000, Round(st.w - box.r)))
            z.offB := Max(0, Min(5000, Round(st.h - box.b)))
        }
    }

    ; "brave.exe" -> "Brave Zone "
    static _ZoneBaseName(exe) {
        app := RegExReplace(exe, "i)\.exe$")
        return StrUpper(SubStr(app, 1, 1)) SubStr(app, 2) " Zone "
    }

    static _EditNewItem(st, l, t, r, b) {
        base := PanelZones._ZoneBaseName(st.exe)
        n := 1
        Loop {
            nm := base n
            used := false
            for it in st.items {
                if (it.z.name = nm) {
                    used := true
                    break
                }
            }
            if !used {
                break
            }
            n += 1
        }
        dimV := st.items.Length ? st.items[st.items.Length].z.dim : PanelZones.DimPct
        z := { name: nm, exe: st.exe, title: "", shape: "rect", on: true, pts: [[0, 0], [1, 0], [1, 1], [0, 1]]
            , gl: 0, gt: 0, gr: 0, gb: 0, hover: true, delay: 2, dim: dimV
            , inv: st.inv, pin: false, prop: false, cb: true, rw: st.bsC.w, rh: st.bsC.h, rdpi: st.dpi, offL: 0, offT: 0, offR: 0, offB: 0
            , feL: 0, feT: 0, feR: 0, feB: 0 }
        st.uid += 1
        return { uid: st.uid, idx: 0, z: z, pts: [[l, t], [r, t], [r, b], [l, b]], moved: true, isNew: true }
    }

    ; ---- hit testing ----
    static _EditInside(it, x, y) {
        if (it.z.shape = "free") {
            return PanelZones._PtInPoly(x, y, it.pts)
        }
        bx := PanelZones._PtsBox(it.pts)
        return (x >= bx.l && x <= bx.r && y >= bx.t && y <= bx.b)
    }

    ; -> { k: "handle", h } | { k: "vertex", v } | { k: "body", it } | { k: "" }
    static _EditHit(st, x, y) {
        rad := 7
        if IsObject(st.sel) {
            for i, p in PanelZones._HandlePts(PanelZones._PtsBox(st.sel.pts)) {
                if (Abs(x - p[1]) <= rad && Abs(y - p[2]) <= rad) {
                    return { k: "handle", h: i }
                }
            }
            if (st.sel.z.shape = "free") {
                for i, p in st.sel.pts {
                    if (Abs(x - p[1]) <= rad && Abs(y - p[2]) <= rad) {
                        return { k: "vertex", v: i }
                    }
                }
            }
            ; the four edges of the selected zone resize it too, like the border of a normal window
            bx := PanelZones._PtsBox(st.sel.pts)
            eg := 5
            inX := (x >= bx.l - eg && x <= bx.r + eg)
            inY := (y >= bx.t - eg && y <= bx.b + eg)
            if (inX && Abs(y - bx.t) <= eg) {
                return { k: "handle", h: 2 }
            }
            if (inX && Abs(y - bx.b) <= eg) {
                return { k: "handle", h: 6 }
            }
            if (inY && Abs(x - bx.l) <= eg) {
                return { k: "handle", h: 8 }
            }
            if (inY && Abs(x - bx.r) <= eg) {
                return { k: "handle", h: 4 }
            }
        }
        i := st.items.Length
        while (i >= 1) {
            if PanelZones._EditInside(st.items[i], x, y) {
                return { k: "body", it: st.items[i] }
            }
            i -= 1
        }
        return { k: "" }
    }

    static _EditCursorFor(hit) {
        if (hit.k = "handle") {
            return [32642, 32645, 32643, 32644, 32642, 32645, 32643, 32644][hit.h]    ; NWSE, NS, NESW, WE
        }
        if (hit.k = "vertex" || hit.k = "body") {
            return 32646    ; SIZEALL
        }
        return 32515    ; CROSS = draw a new zone here
    }

    static _EditCursor(st, msgHwnd) {
        if (IsObject(st.cap) && msgHwnd = st.cap.gu.Hwnd) {
            DllCall("SetCursor", "Ptr", DllCall("LoadCursorW", "Ptr", 0, "Ptr", st.cur, "Ptr"), "Ptr")
            return 1
        }
    }

    ; ---- mouse actions ----
    static _EditBegin(st, hit, mx, my) {
        st.mx0 := mx
        st.my0 := my
        if (hit.k = "") {
            if IsObject(st.sel) {
                PanelZones._EditSelect(st, 0)
            }
            b := PanelZones._EditContent(st)
            st.x0 := Max(b.l, Min(b.r, mx))
            st.y0 := Max(b.t, Min(b.b, my))
            st.nx := st.x0
            st.ny := st.y0
            st.mode := st.free ? "free" : "new"
            st.trace := [[st.x0, st.y0]]
        } else {
            if (hit.k = "body") {
                PanelZones._EditSelect(st, hit.it)
            }
            st.pts0 := PanelZones._ClonePts(st.sel.pts)
            st.box0 := PanelZones._PtsBox(st.sel.pts)
            st.hnd := (hit.k = "handle") ? hit.h : 0
            st.vtx := (hit.k = "vertex") ? hit.v : 0
            st.mode := (hit.k = "handle") ? "resize" : ((hit.k = "vertex") ? "vertex" : "move")
        }
        st.dirty := true
    }

    static _EditDrag(st, mx, my, lDown) {
        if GetKeyState("RButton", "P") {
            PanelZones._EditAbortDrag(st)    ; right-click cancels the drag
            return
        }
        if (lDown && mx = st.lmx && my = st.lmy) {    ; [drag-smooth] pointer not moved: nothing to repaint
            return
        }
        st.lmx := mx, st.lmy := my
        sel := st.sel
        if (st.mode = "free") {
            b := PanelZones._EditContent(st)
            px := Max(b.l, Min(b.r, mx)), py := Max(b.t, Min(b.b, my))
            last := st.trace[st.trace.Length]
            if (Abs(px - last[1]) + Abs(py - last[2]) >= 6) {
                st.trace.Push([px, py])
            }
        } else if (st.mode = "new") {
            b := PanelZones._EditContent(st)
            st.nx := Max(b.l, Min(b.r, mx))
            st.ny := Max(b.t, Min(b.b, my))
        } else if IsObject(sel) {
            b := PanelZones._EditBounds(st, sel)
            o := st.box0
            pts := []
            if (st.mode = "move") {
                dx := Max(Min(0, b.l - o.l), Min(Max(0, b.r - o.r), mx - st.mx0))
                dy := Max(Min(0, b.t - o.t), Min(Max(0, b.b - o.b), my - st.my0))
                for p in st.pts0 {
                    pts.Push([p[1] + dx, p[2] + dy])
                }
            } else if (st.mode = "resize") {
                hh := st.hnd
                l := o.l, t := o.t, r := o.r, bt := o.b
                if (hh = 1 || hh = 7 || hh = 8) {
                    l := Max(Min(b.l, o.l), Min(o.r - 8, o.l + mx - st.mx0))
                }
                if (hh = 3 || hh = 4 || hh = 5) {
                    r := Min(Max(b.r, o.r), Max(o.l + 8, o.r + mx - st.mx0))
                }
                if (hh = 1 || hh = 2 || hh = 3) {
                    t := Max(Min(b.t, o.t), Min(o.b - 8, o.t + my - st.my0))
                }
                if (hh = 5 || hh = 6 || hh = 7) {
                    bt := Min(Max(b.b, o.b), Max(o.t + 8, o.b + my - st.my0))
                }
                sx := (o.r > o.l) ? (r - l) / (o.r - o.l) : 1
                sy := (o.b > o.t) ? (bt - t) / (o.b - o.t) : 1
                for p in st.pts0 {
                    pts.Push([Round(l + (p[1] - o.l) * sx), Round(t + (p[2] - o.t) * sy)])
                }
            } else {
                pts := PanelZones._ClonePts(st.pts0)
                pts[st.vtx] := [Max(b.l, Min(b.r, mx)), Max(b.t, Min(b.b, my))]
            }
            sel.pts := pts
        }
        st.dirty := true
        if !lDown {
            PanelZones._EditEndDrag(st)
        }
    }

    static _EditEndDrag(st) {
        mode := st.mode
        st.mode := ""
        if (mode = "free") {
            box := PanelZones._PtsBox(st.trace)
            if (st.trace.Length >= 3 && box.r - box.l >= 8 && box.b - box.t >= 8) {
                it := PanelZones._EditNewItem(st, box.l, box.t, box.r, box.b)
                it.z.shape := "free"
                it.pts := st.trace
                st.items.Push(it)
                st.touched := true
                PanelZones._EditSelect(st, it)
            }
        } else if (mode = "new") {
            if (Abs(st.nx - st.x0) >= 8 && Abs(st.ny - st.y0) >= 8) {
                it := PanelZones._EditNewItem(st, Min(st.x0, st.nx), Min(st.y0, st.ny), Max(st.x0, st.nx), Max(st.y0, st.ny))
                st.items.Push(it)
                st.touched := true
                PanelZones._EditSelect(st, it)
            }
        } else if (IsObject(st.sel) && !PanelZones._SamePts(st.sel.pts, st.pts0)) {
            st.sel.moved := true
            st.touched := true
            PanelZones._EditSyncUi(st)
        }
        st.dirty := true
    }

    static _EditAbortDrag(st) {
        if (st.mode != "new" && st.mode != "free" && st.mode != "" && IsObject(st.sel)) {
            st.sel.pts := st.pts0
        }
        st.mode := ""
        st.dirty := true
    }

    ; ---- selection / toolbar ----
    static _EditSelect(st, it) {
        st.sel := it
        PanelZones._EditSyncUi(st)
        st.dirty := true
    }

    static _EditSyncUi(st) {
        if (st.busy || !IsObject(st.ddl)) {
            return
        }
        st.busy := true
        try {
            names := []
            pos := 0
            for i, it in st.items {
                names.Push(i ". " it.z.name)
                if (IsObject(st.sel) && it.uid = st.sel.uid) {
                    pos := i
                }
            }
            key := ""
            for nm in names {
                key .= nm "`n"
            }
            if (!st.HasProp("ddlKey") || st.ddlKey != key) {    ; rebuild the list only when it changed (no flashing)
                st.ddlKey := key
                st.ddl.Delete()
                if names.Length {
                    st.ddl.Add(names)
                }
            }
            st.ddl.Enabled := names.Length > 0    ; no zones yet: nothing to drop down (it opened as a big empty box)
            if pos {
                st.ddl.Choose(pos)
            }
            st.edName.Value := IsObject(st.sel) ? st.sel.z.name : ""
            st.edName.Enabled := IsObject(st.sel)
            st.btnDel.Enabled := IsObject(st.sel)
            st.chkInv.Value := IsObject(st.sel) ? st.sel.z.inv : st.inv
            vals := ["", "", "", ""]
            rectSel := IsObject(st.sel) && st.sel.z.shape = "rect"
            if rectSel {
                bx := PanelZones._PtsBox(st.sel.pts)
                vals := [Round(bx.l), Round(bx.t), Round(st.w - bx.r), Round(st.h - bx.b)]
            }
            for i, ed in st.off {
                if (ed.Value != String(vals[i])) {
                    ed.Value := vals[i]
                }
                ed.Enabled := rectSel
            }
            st.cnt.Text := st.items.Length (st.items.Length = 1 ? " zone" : " zones")
        }
        st.busy := false
    }

    ; Double-click on a zone: type its new name right on the zone (Enter / click elsewhere keeps, Esc cancels)
    static _EditRenameStart(st, it) {
        global ThemeSurfaceRgb, ThemeTextRgb, UI_Dark_Mode
        PanelZones._EditSelect(st, it)
        bx := PanelZones._PtsBox(it.pts)
        w := 220, h := 28
        ren := Gui("-Caption +AlwaysOnTop +ToolWindow -DPIScale +Border")
        ren.MarginX := 0, ren.MarginY := 0
        ren.BackColor := Format("{:06X}", ThemeSurfaceRgb)
        ren.SetFont("s10 c" Format("{:06X}", ThemeTextRgb), "Segoe UI")
        ed := ren.AddEdit("x0 y0 w" w " h" h " -E0x200 Center Background" Format("{:06X}", ThemeSurfaceRgb), it.z.name)
        if UI_Dark_Mode {
            DllCall("uxtheme\SetWindowTheme", "Ptr", ed.Hwnd, "Str", "DarkMode_CFD", "Ptr", 0)
        }
        st.ren := ren, st.renEd := ed, st.renIt := it
        ren.Show("x" Round(st.rc.l + (bx.l + bx.r - w) / 2) " y" Round(st.rc.t + (bx.t + bx.b - h) / 2) " w" w " h" h)
        ed.Focus()
        SendMessage(0x00B1, 0, -1, ed.Hwnd)    ; EM_SETSEL: select all
    }

    static _EditRenameEnd(st, keep) {
        if !st.ren {
            return
        }
        ren := st.ren
        v := Trim(st.renEd.Value)
        st.ren := 0
        if (keep && v != "" && v != st.renIt.z.name) {
            st.renIt.z.name := v
            st.touched := true
        }
        ren.Destroy()
        PanelZones._EditSyncUi(st)
        st.dirty := true
    }

    ; [flat-field] borderless text box inside a 1 px theme-coloured frame (Windows' own edit border showed up white)
    static _FlatEdit(g, x, y, w, opts := "") {
        global ThemeSurfaceRgb
        frame := g.AddProgress("x" x " y" y " w" w " h24 -E0x20000 +0x4000000 Background" Format("{:06X}", BoxColor(0.28)))
        fill := g.AddProgress("x" (x + 1) " y" (y + 1) " w" (w - 2) " h22 -E0x20000 +0x4000000 Background" Format("{:06X}", ThemeSurfaceRgb))
        ed := g.AddEdit("x" (x + 5) " y" (y + 4) " w" (w - 10) " h17 -E0x200 +0x4000000 " opts)
        for c in [fill, frame] {    ; the frame pieces go under the text box (frame last = very bottom)
            DllCall("SetWindowPos", "Ptr", c.Hwnd, "Ptr", 1, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x13)
        }
        return ed
    }

    static _EditInvert(st, c) {
        v := !!c.Value
        st.inv := v
        if IsObject(st.sel) {
            st.sel.z.inv := v
            st.touched := true
        }
    }

    ; Typed distances from the window edges move / resize the selected rectangle zone
    static _EditOffsets(st) {
        if (st.busy || st.mode || !IsObject(st.sel) || st.sel.z.shape != "rect") {
            return
        }
        v := []
        for ed in st.off {
            v.Push(IsInteger(ed.Value) ? Integer(ed.Value) : 0)
        }
        l := v[1], t := v[2], r := st.w - v[3], b := st.h - v[4]
        if (r - l < 8 || b - t < 8) {
            return
        }
        cur := PanelZones._PtsBox(st.sel.pts)
        if (Round(cur.l) = l && Round(cur.t) = t && Round(cur.r) = r && Round(cur.b) = b) {
            return
        }
        st.sel.pts := [[l, t], [r, t], [r, b], [l, b]]
        st.sel.z.pin := true
        st.sel.moved := true
        st.touched := true
        st.dirty := true
    }

    static _EditPickList(st, c) {
        if (st.busy || st.mode) {
            return
        }
        i := c.Value
        if (i >= 1 && i <= st.items.Length) {
            PanelZones._EditSelect(st, st.items[i])
        }
    }

    static _EditRename(st, c) {
        v := Trim(c.Value)
        if (st.busy || !IsObject(st.sel) || v = "") {
            return
        }
        st.sel.z.name := v
        st.touched := true
        st.dirty := true
    }

    static _EditDelete(st) {
        if (st.mode || !IsObject(st.sel)) {
            return
        }
        for i, it in st.items {
            if (it.uid = st.sel.uid) {
                if (it.idx > 0) {
                    st.gone.Push(it.idx)
                }
                st.items.RemoveAt(i)
                break
            }
        }
        st.touched := true
        PanelZones._EditSelect(st, 0)
    }

    static _EditFinish(st, ok) {
        if (st.done || st.asking) {
            return
        }
        if (!ok && (st.touched || st.prior)) {
            st.asking := true
            ans := MsgBox("Discard your changes to the zones" (st.prior ? " on every app" : "") "?", "Panel Zones", 4 + 32 + 262144)
            st.asking := false
            if (ans != "Yes") {
                return
            }
        }
        PanelZones._EditRenameEnd(st, ok)
        if st.mode {
            PanelZones._EditAbortDrag(st)
        }
        st.ok := ok
        st.done := true
    }

    ; ---- painting ----
    static _Bgr(rgb) {
        return ((rgb & 0xFF) << 16) | (rgb & 0xFF00) | ((rgb >> 16) & 0xFF)
    }

    static _EditColor(st, it) {
        if (IsObject(st.sel) && it.uid = st.sel.uid) {
            return 0xFFB300
        }
        if !it.z.on {
            return 0x909090
        }
        return it.z.inv ? 0xB266FF : 0x2F9BFF
    }

    ; Polygon with optional fill (fillRgb < 0 = none) and outline (penW 0 = none)
    static _EditPoly(mdc, pts, fillRgb, penRgb, penW, dash := false) {
        n := pts.Length
        if (n < 2) {
            return
        }
        buf := Buffer(8 * n, 0)
        for i, p in pts {
            NumPut("Int", Round(p[1]), buf, (i - 1) * 8)
            NumPut("Int", Round(p[2]), buf, (i - 1) * 8 + 4)
        }
        brush := (fillRgb < 0) ? DllCall("gdi32\GetStockObject", "Int", 5, "Ptr") : DllCall("gdi32\CreateSolidBrush", "UInt", PanelZones._Bgr(fillRgb), "Ptr")
        pen := (penW <= 0) ? DllCall("gdi32\GetStockObject", "Int", 8, "Ptr") : DllCall("gdi32\CreatePen", "Int", (dash ? 1 : 0), "Int", penW, "UInt", PanelZones._Bgr(penRgb), "Ptr")
        oldBr := DllCall("gdi32\SelectObject", "Ptr", mdc, "Ptr", brush, "Ptr")
        oldPn := DllCall("gdi32\SelectObject", "Ptr", mdc, "Ptr", pen, "Ptr")
        DllCall("gdi32\SetPolyFillMode", "Ptr", mdc, "Int", 2)
        DllCall("gdi32\Polygon", "Ptr", mdc, "Ptr", buf, "Int", n)
        DllCall("gdi32\SelectObject", "Ptr", mdc, "Ptr", oldBr)
        DllCall("gdi32\SelectObject", "Ptr", mdc, "Ptr", oldPn)
        if (fillRgb >= 0) {
            DllCall("gdi32\DeleteObject", "Ptr", brush)
        }
        if (penW > 0) {
            DllCall("gdi32\DeleteObject", "Ptr", pen)
        }
    }

    ; Square (round = false) or round grip centred on x, y
    static _EditGrip(mdc, x, y, isRound, penRgb) {
        brush := DllCall("gdi32\CreateSolidBrush", "UInt", 0xFFFFFF, "Ptr")
        pen := DllCall("gdi32\CreatePen", "Int", 0, "Int", 2, "UInt", PanelZones._Bgr(penRgb), "Ptr")
        oldBr := DllCall("gdi32\SelectObject", "Ptr", mdc, "Ptr", brush, "Ptr")
        oldPn := DllCall("gdi32\SelectObject", "Ptr", mdc, "Ptr", pen, "Ptr")
        if isRound {
            DllCall("gdi32\Ellipse", "Ptr", mdc, "Int", Round(x) - 5, "Int", Round(y) - 5, "Int", Round(x) + 6, "Int", Round(y) + 6)
        } else {
            DllCall("gdi32\Rectangle", "Ptr", mdc, "Int", Round(x) - 5, "Int", Round(y) - 5, "Int", Round(x) + 6, "Int", Round(y) + 6)
        }
        DllCall("gdi32\SelectObject", "Ptr", mdc, "Ptr", oldBr)
        DllCall("gdi32\SelectObject", "Ptr", mdc, "Ptr", oldPn)
        DllCall("gdi32\DeleteObject", "Ptr", brush)
        DllCall("gdi32\DeleteObject", "Ptr", pen)
    }

    ; The zone's name on a dark label inside the zone (clipped to it)
    static _EditLabel(st, mdc, it, selected) {
        bx := PanelZones._PtsBox(it.pts)
        bw := bx.r - bx.l
        bh := bx.b - bx.t
        if (bw < 26 || bh < 20) {
            return
        }
        txt := it.z.name (it.z.inv ? "  (inverted)" : "") (it.z.on ? "" : "  (off)")
        if selected {
            txt .= "  " Round(bw) "x" Round(bh)
        }
        ccx := Round((bx.l + bx.r) / 2)
        ccy := Round((bx.t + bx.b) / 2)
        if (it.z.shape = "free" && it.pts.Length) {
            sx := 0, sy := 0
            for p in it.pts {
                sx += p[1], sy += p[2]
            }
            ccx := Round(sx / it.pts.Length)
            ccy := Round(sy / it.pts.Length)
        }
        sz := Buffer(8, 0)
        DllCall("gdi32\GetTextExtentPoint32W", "Ptr", mdc, "WStr", txt, "Int", StrLen(txt), "Ptr", sz)
        tw := NumGet(sz, 0, "Int")
        th := NumGet(sz, 4, "Int")
        pw := Min(tw + 14, bw - 6)
        ph := th + 6
        x := Max(bx.l + 3, Min(bx.r - 3 - pw, ccx - pw // 2))
        y := Max(bx.t + 3, Min(bx.b - 3 - ph, ccy - ph // 2))
        pill := DllCall("gdi32\CreateSolidBrush", "UInt", PanelZones._Bgr(selected ? 0x6B4A00 : 0x202020), "Ptr")
        rcb := Buffer(16, 0)
        NumPut("Int", x, rcb, 0), NumPut("Int", y, rcb, 4), NumPut("Int", x + pw, rcb, 8), NumPut("Int", y + ph, rcb, 12)
        DllCall("user32\FillRect", "Ptr", mdc, "Ptr", rcb, "Ptr", pill)
        DllCall("gdi32\DeleteObject", "Ptr", pill)
        NumPut("Int", x + 6, rcb, 0), NumPut("Int", y + 3, rcb, 4), NumPut("Int", x + pw - 6, rcb, 8), NumPut("Int", y + 3 + th, rcb, 12)
        DllCall("user32\DrawTextW", "Ptr", mdc, "WStr", txt, "Int", -1, "Ptr", rcb, "UInt", 0x8825)    ; centred, one line, ellipsis, no & handling
    }

    static _EditWipe(st, mdc) {
        DllCall("user32\FillRect", "Ptr", mdc, "Ptr", st.rcBuf, "Ptr", st.keyBr)
    }

    static _EditBlit(st, L) {
        hdc := DllCall("GetDC", "Ptr", L.gu.Hwnd, "Ptr")
        if !hdc {
            return
        }
        DllCall("gdi32\BitBlt", "Ptr", hdc, "Int", st.area.x, "Int", st.area.y, "Int", st.area.w, "Int", st.area.h, "Ptr", L.mdc, "Int", st.area.x, "Int", st.area.y, "UInt", 0x00CC0020)
        DllCall("ReleaseDC", "Ptr", L.gu.Hwnd, "Ptr", hdc)
    }

    static _EditPaint(st) {
        hasSel := IsObject(st.sel)
        ; [drag-rect] during a drag only one zone changes: redraw just where it was and where it is now
        box := (st.mode = "new") ? { l: Min(st.x0, st.nx), t: Min(st.y0, st.ny), r: Max(st.x0, st.nx), b: Max(st.y0, st.ny) }
            : (st.mode = "free") ? PanelZones._PtsBox(st.trace)
            : (hasSel ? PanelZones._PtsBox(st.sel.pts) : "")
        old := st.prevBox
        if (st.mode != "" && IsObject(box) && IsObject(old)) {
            pad := 10    ; handles and outlines reach a few px outside the box; labels stay inside it
            l := Max(0, Floor(Min(box.l, old.l)) - pad), t := Max(0, Floor(Min(box.t, old.t)) - pad)
            st.area := { x: l, y: t, w: Min(st.w, Ceil(Max(box.r, old.r)) + pad) - l, h: Min(st.h, Ceil(Max(box.b, old.b)) + pad) - t }
        } else {
            st.area := { x: 0, y: 0, w: st.w, h: st.h }
        }
        st.prevBox := (st.mode != "") ? box : ""
        for lyr in [st.fill, st.line] {
            DllCall("gdi32\SelectClipRgn", "Ptr", lyr.mdc, "Ptr", 0)
            DllCall("gdi32\IntersectClipRect", "Ptr", lyr.mdc, "Int", st.area.x, "Int", st.area.y
                , "Int", st.area.x + st.area.w, "Int", st.area.y + st.area.h)
        }
        ; ---- fill layer: see-through tint, so whatever lies under a zone stays visible ----
        mdc := st.fill.mdc
        PanelZones._EditWipe(st, mdc)
        for it in st.items {
            if !(hasSel && it.uid = st.sel.uid) {
                PanelZones._EditPoly(mdc, it.pts, PanelZones._EditColor(st, it), 0, 0)
            }
        }
        if hasSel {
            PanelZones._EditPoly(mdc, st.sel.pts, PanelZones._EditColor(st, st.sel), 0, 0)
        }
        newPts := []
        if (st.mode = "new") {
            newPts := [[st.x0, st.y0], [st.nx, st.y0], [st.nx, st.ny], [st.x0, st.ny]]
            PanelZones._EditPoly(mdc, newPts, 0x35D07F, 0, 0)
        }

        if (st.mode = "free" && st.trace.Length >= 3) {
            PanelZones._EditPoly(mdc, st.trace, 0x35D07F, 0, 0)
        }

        ; ---- line layer: outlines, handles, names ----
        mdc := st.line.mdc
        PanelZones._EditWipe(st, mdc)
        DllCall("gdi32\SelectObject", "Ptr", mdc, "Ptr", st.font)
        DllCall("gdi32\SetBkMode", "Ptr", mdc, "Int", 1)
        DllCall("gdi32\SetTextColor", "Ptr", mdc, "UInt", 0xFFFFFF)
        for it in st.items {
            if !(hasSel && it.uid = st.sel.uid) {
                PanelZones._EditPoly(mdc, it.pts, -1, PanelZones._EditColor(st, it), 2)
            }
        }
        if hasSel {
            PanelZones._EditPoly(mdc, st.sel.pts, -1, PanelZones._EditColor(st, st.sel), 3)
        }
        if (st.mode = "new") {
            PanelZones._EditPoly(mdc, newPts, -1, 0x35D07F, 3)
        }
        if (st.mode = "free" && st.trace.Length >= 2) {
            PanelZones._EditPoly(mdc, st.trace, -1, 0x35D07F, 3)
        }
        for it in st.items {
            if !(hasSel && it.uid = st.sel.uid) {
                PanelZones._EditLabel(st, mdc, it, false)
            }
        }
        if (hasSel && st.mode != "new") {
            sel := st.sel
            bx := PanelZones._PtsBox(sel.pts)
            PanelZones._EditPoly(mdc, [[bx.l, bx.t], [bx.r, bx.t], [bx.r, bx.b], [bx.l, bx.b]], -1, 0xFFFFFF, 1, true)
            PanelZones._EditLabel(st, mdc, sel, true)
            if (sel.z.shape = "free") {
                for p in sel.pts {
                    PanelZones._EditGrip(mdc, p[1], p[2], true, 0xFFB300)
                }
            }
            for p in PanelZones._HandlePts(bx) {
                PanelZones._EditGrip(mdc, p[1], p[2], false, 0x202020)
            }
        }
        PanelZones._EditBlit(st, st.fill)    ; [drag-smooth] both layers go to the screen together, so tint and outline stay in step
        PanelZones._EditBlit(st, st.line)
    }

    ; Step 1: hover highlights a window, click selects it. The click is swallowed, so the app never receives it.
    static _PickWindow() {
        ownPid := DllCall("GetCurrentProcessId", "UInt")
        hl := Gui("-Caption +ToolWindow +AlwaysOnTop -DPIScale +E0x20 +E0x80000 +E0x08000000")
        hl.BackColor := "2F6BFF"
        DllCall("SetLayeredWindowAttributes", "Ptr", hl.Hwnd, "UInt", 0, "UChar", 90, "UInt", 2)
        res := { hwnd: 0, done: false }
        isValid := (w) => (w && DllCall("IsWindow", "Ptr", w, "Int") && PanelZones._IsPickableWindow(w, ownPid))
        clickFn := (*) => (MouseGetPos(, , &w), isValid(w) ? (res.hwnd := w, res.done := true) : 0)
        stopFn  := (*) => (res.done := true)
        Hotkey("*LButton", clickFn, "On")
        Hotkey("*RButton", stopFn, "On")
        Hotkey("Escape", stopFn, "On")
        lastKey := ""
        try {
            while !res.done {
                MouseGetPos(, , &w)
                rc := isValid(w) ? PanelZones._WinRect(w) : 0
                if rc {
                    k := rc.l "," rc.t "," rc.r "," rc.b
                    if (k != lastKey) {
                        lastKey := k
                        hl.Show("x" rc.l " y" rc.t " w" (rc.r - rc.l) " h" (rc.b - rc.t) " NA")
                    }
                } else if (lastKey != "") {
                    lastKey := ""
                    hl.Hide()
                }
                ToolTip("Click the window to add zones to.`nEsc or right-click = cancel")
                Sleep(15)
            }
        } finally {
            try Hotkey("*LButton", "Off")
            try Hotkey("*RButton", "Off")
            try Hotkey("Escape", "Off")
            ToolTip()
            try hl.Destroy()
        }
        if res.hwnd {
            KeyWait("LButton")
        }
        return res.hwnd
    }

    static _PhysRect(hwnd) {
        oldCtx := DllCall("SetThreadDpiAwarenessContext", "Ptr", -4, "Ptr")
        try {
            return PanelZones._WinRect(hwnd)
        } finally {
            if oldCtx {
                DllCall("SetThreadDpiAwarenessContext", "Ptr", oldCtx, "Ptr")
            }
        }
    }

    ; True while the user is typing in one of the offset boxes (the mouse must not overwrite what is being typed)
    static _FieldFocused(edL, edT, edR, edB) {
        f := DllCall("GetFocus", "Ptr")
        return f && (f = edL.Hwnd || f = edT.Hwnd || f = edR.Hwnd || f = edB.Hwnd)
    }

    ; Draw toolbar: typed offsets -> rectangle on the drawing layer
    static _DrawFromFields(st, edL, edT, edR, edB, rbRect, w, h) {
        vals := []
        for ed in [edL, edT, edR, edB] {
            v := Trim(ed.Value)
            if !IsInteger(v) {
                return
            }
            vals.Push(Integer(v))
        }
        if (st.drag || (vals[1] "," vals[2] "," vals[3] "," vals[4]) = st.sig) {
            return    ; the fields were just filled from the mouse (change events arrive late): not a typed value
        }
        x0 := vals[1], y0 := vals[2], x1 := w - vals[3], y1 := h - vals[4]
        if (x1 - x0 < 4 || y1 - y0 < 4) {
            return
        }
        if (!st.free && st.have && Min(st.x0, st.x1) = x0 && Min(st.y0, st.y1) = y0
            && Max(st.x0, st.x1) = x1 && Max(st.y0, st.y1) = y1) {
            return    ; same as the current shape (the fields were just filled from the mouse)
        }
        rbRect.Value := 1
        st.free := false
        st.drag := false
        st.x0 := x0, st.y0 := y0, st.x1 := x1, st.y1 := y1
        st.pts := []
        st.have := true
        st.typed := true
    }

    ; The cursor can never sit on the very last pixel (max = size - 1), so anything within 2 px of an edge snaps to the edge
    static _Snap(v, size) {
        if (v <= 2) {
            return 0
        }
        if (v >= size - 3) {
            return size
        }
        return v
    }

    static _CrossCursor(msgHwnd, ovHwnd) {
        if (msgHwnd = ovHwnd) {
            DllCall("SetCursor", "Ptr", DllCall("LoadCursorW", "Ptr", 0, "Ptr", 32515, "Ptr"), "Ptr")    ; IDC_CROSS
            return 1
        }
    }

    ; Fills one polygon on a memory DC
    static _DrawPoly(mdc, pts, fillColor) {
        n := pts.Length
        if (n < 2) {
            return
        }
        buf := Buffer(8 * n, 0)
        for i, p in pts {
            NumPut("Int", p[1], buf, (i - 1) * 8)
            NumPut("Int", p[2], buf, (i - 1) * 8 + 4)
        }
        fill := DllCall("gdi32\CreateSolidBrush", "UInt", fillColor, "Ptr")
        pen  := DllCall("gdi32\CreatePen", "Int", 0, "Int", 2, "UInt", 0xFFFFFF, "Ptr")
        oldBr := DllCall("gdi32\SelectObject", "Ptr", mdc, "Ptr", fill, "Ptr")
        oldPn := DllCall("gdi32\SelectObject", "Ptr", mdc, "Ptr", pen, "Ptr")
        DllCall("gdi32\SetPolyFillMode", "Ptr", mdc, "Int", 2)
        DllCall("gdi32\Polygon", "Ptr", mdc, "Ptr", buf, "Int", n)
        DllCall("gdi32\SelectObject", "Ptr", mdc, "Ptr", oldBr)
        DllCall("gdi32\SelectObject", "Ptr", mdc, "Ptr", oldPn)
        DllCall("gdi32\DeleteObject", "Ptr", fill)
        DllCall("gdi32\DeleteObject", "Ptr", pen)
    }

    ; Double-buffered GDI paint of the live shape (and the zones already added, in green) on the drawing layer
    static _Paint(hwnd, w, h, st) {
        hdc := DllCall("GetDC", "Ptr", hwnd, "Ptr")
        if !hdc {
            return
        }
        ; the shape to show (if any). Highlight = the area that will be dimmed:
        ; normal zone -> inside the shape; inverted zone -> everything outside the shape.
        pts := []
        if (st.drag || st.have) {
            if st.free {
                pts := st.pts
            } else {
                l := Min(st.x0, st.x1), r := Max(st.x0, st.x1), t := Min(st.y0, st.y1), b := Max(st.y0, st.y1)
                pts := [[l, t], [r, t], [r, b], [l, b]]
            }
        }
        n := pts.Length
        inverted := !!st.inv && n >= 3
        baseColor  := inverted ? 0x2F6BFF : 0x202020
        shapeColor := inverted ? 0x202020 : 0x2F6BFF

        mdc := DllCall("gdi32\CreateCompatibleDC", "Ptr", hdc, "Ptr")
        bmp := DllCall("gdi32\CreateCompatibleBitmap", "Ptr", hdc, "Int", w, "Int", h, "Ptr")
        oldBmp := DllCall("gdi32\SelectObject", "Ptr", mdc, "Ptr", bmp, "Ptr")
        bg := DllCall("gdi32\CreateSolidBrush", "UInt", baseColor, "Ptr")
        rcBuf := Buffer(16, 0)
        NumPut("Int", w, rcBuf, 8)
        NumPut("Int", h, rcBuf, 12)
        DllCall("user32\FillRect", "Ptr", mdc, "Ptr", rcBuf, "Ptr", bg)
        DllCall("gdi32\DeleteObject", "Ptr", bg)

        for pz in st.prev {
            PanelZones._DrawPoly(mdc, pz.pts, 0x3FA34A)
        }
        PanelZones._DrawPoly(mdc, pts, shapeColor)

        DllCall("gdi32\BitBlt", "Ptr", hdc, "Int", 0, "Int", 0, "Int", w, "Int", h, "Ptr", mdc, "Int", 0, "Int", 0, "UInt", 0x00CC0020)
        DllCall("gdi32\SelectObject", "Ptr", mdc, "Ptr", oldBmp)
        DllCall("gdi32\DeleteObject", "Ptr", bmp)
        DllCall("gdi32\DeleteDC", "Ptr", mdc)
        DllCall("user32\ReleaseDC", "Ptr", hwnd, "Ptr", hdc)
    }

    ; =========================================================================
    ; 4. Settings tab ("Zones")  -  call between tabs.UseTab(idx) and the next tab
    ; =========================================================================
    static BuildTab(g, dark) {
        global SettingsLayout
        lay := SettingsLayout
        PanelZones._Gui := g
        PanelZones._Ctl := Map()
        PanelZones._Nodes := Map()
        ctl := PanelZones._Ctl
        ctl["dark"] := dark
        hds := []

        chkOn := g.AddCheckbox("x" lay.bx " y43 h26 w" (lay.bw - 324) " Checked" (PanelZones._DEnabled ? 1 : 0), "Dim custom zones on chosen app windows")
        StyleControlTheme(chkOn, dark)
        chkOn.SetFont("s9.5 bold " (dark ? "cFFFFFF" : "c000000"), "Segoe UI")
        MakeMasterSwitch(chkOn, , , lay.bw)
        btnStates := g.AddButton("x" (lay.bx + lay.bw - 140) " y43 w140 h26", "Window states")
        btnImport := g.AddButton("x" (lay.bx + lay.bw - 226) " y43 w80 h26", "Import")
        btnExport := g.AddButton("x" (lay.bx + lay.bw - 312) " y43 w80 h26", "Export")
        StyleControlTheme(btnStates, dark)
        StyleControlTheme(btnImport, dark)
        StyleControlTheme(btnExport, dark)
        RegisterTip(btnExport, "Saves all zones of every app, with their positions, shapes and every setting, to a file you can keep as a backup or copy to another PC.")
        RegisterTip(btnImport, "Loads zones from an exported file. You choose whether to add them to your current zones or replace them. Click Apply to keep the result.")
        btnExport.OnEvent("Click", (*) => PanelZones.ExportZones())
        btnImport.OnEvent("Click", (*) => PanelZones.ImportZones())
        RegisterTip(btnStates, "Choose per app when its zones are shown: only while the app is Fullscreen, Maximized and / or Windowed (like the Never Dim list). With a limited list the zones also stay on in a fullscreen browser, because you decide.")
        btnStates.OnEvent("Click", (*) => PanelZones.OpenStates())

                ; ---- app picker + zone settings table ----
        secApps := AddSectionBox(g, lay.bx, 72, lay.bw, 176, "Apps && Zones", dark)
        picApp := g.AddPicture("x" lay.ix " y97 w22 h22", "")
        ddlApp := g.AddDropDownList("x" (lay.ix + 28) " y96 w" (lay.iw - 96 - 28) " r8")
        chkAppOn := g.AddCheckbox("x" (lay.ix + lay.iw - 88) " y96 h23 w88", "App on")
        lv := g.AddListView("x" lay.ix " y126 w" lay.iw " h80 Checked -Multi NoSort NoSortHdr", ["Zone", "Shape", "Dim", "Expand L/R/T/B", "Feather L/R/T/B", "Hover"])
        PanelZones._StyleLv(lv, dark)
        PanelZones._FitCols(lv)
        bw5 := (lay.iw - 24) // 5                          ; five equal buttons that fill the row exactly
        btnAdd    := g.AddButton("x" lay.ix " y212 w" bw5 " h26", "Add Zones")
        btnEdit   := g.AddButton("x+6 yp w" bw5 " h26", "Edit Zones")
        btnDel    := g.AddButton("x+6 yp w" bw5 " h26", "Remove Zone")
        btnDelApp := g.AddButton("x+6 yp w" bw5 " h26", "Remove App")
        btnTest   := g.AddButton("x+6 yp w" (lay.iw - 4 * (bw5 + 6)) " h26", "Preview (3 s)")
        for b in [btnAdd, btnDel, btnDelApp, btnTest, btnEdit, ddlApp, chkAppOn] {
            StyleControlTheme(b, dark)
        }
        ctl["ddlApp"] := ddlApp
        ctl["picApp"] := picApp
        PanelZones._IconShown := "?"
        PanelZones._LvLocked := false
        PanelZones._LvShownLocked := false
        PanelZones._UiKey := ""
        PanelZones._HookTableInput()
        ctl["chkAppOn"] := chkAppOn
        ctl["lv"] := lv

        ; ---- per-app settings (for the selected app, or the app of the selected zone) ----
        secApp := AddSectionBox(g, lay.bx, 256, lay.bw, 140, "Dimming && Display", dark)
        txtApp := g.AddText("x" lay.ix " y278 w" lay.iw " +0x100", "")
        StyleControlTheme(txtApp, dark, true)
        tLvl   := g.AddText("x" lay.ix " y308 w" lay.dLblW " +0x100", "Zone Dim")
        sldDim := g.AddSlider("x" lay.dSldX " y306 w" lay.dSldW " NoTicks ToolTip +AltSubmit Range0-100", PanelZones._DDim)
        txtDim := g.AddText("x" lay.dPctX " y308 w44 +0x100", PanelZones._DDim "%")
        chkBlk := g.AddCheckbox("x" lay.dChkX " y307 w" lay.dChkW " Checked" (PanelZones._DDim = 100), "Blackout")
        tFade   := g.AddText("x" lay.ix " y340 w" lay.dLblW " +0x100", "Fade Speed")
        sldFade := g.AddSlider("x" lay.dSldX " y338 w" lay.dSldW " NoTicks ToolTip +AltSubmit Range0-2000", PanelZones._DFade)
        txtFade := g.AddText("x" lay.dPctX " y340 w52 +0x100", PanelZones._DFade " ms")
        tMon   := g.AddText("x" lay.ix " y372 w" lay.dLblW " +0x100", "Show on")
        monItems := ["All monitors"]
        Loop MonitorGetCount() {
            monItems.Push("Monitor " A_Index (A_Index = MonitorGetPrimary() ? " (primary)" : ""))
        }
        ddlMon := g.AddDropDownList("x" lay.dSldX " y368 w230 r8", monItems)
        ddlMon.Value := 1
        for c in [tLvl, txtDim, chkBlk, tFade, txtFade, sldDim, sldFade, tMon, ddlMon] {
            StyleControlTheme(c, dark)
        }
        ctl["txtApp"] := txtApp
        ctl["sldDim"] := sldDim
        ctl["txtDim"] := txtDim
        ctl["chkBlk"] := chkBlk
        ctl["sldFade"] := sldFade
        ctl["txtFade"] := txtFade
        ctl["ddlMon"] := ddlMon

        ; ---- per-zone settings (for the selected zone) ----
        secSel := AddSectionBox(g, lay.bx, 404, lay.bw, 270, "Zone Settings", dark)
        tName := g.AddText("x" lay.ix " y428 w90 h24 +0x300", "Name")
        edtName := g.AddEdit("x" (lay.ix + 96) " y428 w" (lay.iw - 96) " h24")
        StyleControlTheme(tName, dark)
        StyleControlTheme(edtName, dark)
        ; one grid for the three edge settings: a row label on the left, the same four columns (Left / Right / Top / Bottom) for all rows
        labW := 96
        colW := (lay.iw - labW) // 4
        edW := Min(104, colW - 14)
        colX := (i) => lay.ix + labW + (i - 1) * colW
        growCtrls := []
        for i, nm in ["Left", "Right", "Top", "Bottom"] {
            hd := g.AddText("x" colX(i) " y462 w" edW " h20 Center +0x100", nm)
            hds.Push(hd)
            StyleControlTheme(hd, dark)
            growCtrls.Push(hd)
        }
        tExp := g.AddText("x" lay.ix " y486 w" (labW - 6) " h24 +0x300", "Expand (px)")
        StyleControlTheme(tExp, dark)
        grow := Map()
        for i, key in ["gl", "gr", "gt", "gb"] {
            edt := g.AddEdit("x" colX(i) " y486 w" edW " h24")
            ud  := g.AddUpDown("+0x80 Range-1000-1000", 0)
            StyleControlTheme(edt, dark)
            grow[key] := edt
            growCtrls.Push(edt, ud)
            edt.OnEvent("Change", ObjBindMethod(PanelZones, "_OnGrow", key))
        }
        tFea := g.AddText("x" lay.ix " y518 w" (labW - 6) " h24 +0x300", "Feather (px)")
        StyleControlTheme(tFea, dark)
        feaE := Map()
        feaCtrls := [tFea]
        for i, key in ["feL", "feR", "feT", "feB"] {
            fedt := g.AddEdit("x" colX(i) " y518 w" edW " h24")
            fud  := g.AddUpDown("+0x80 Range-500-500", 0)
            StyleControlTheme(fedt, dark)
            feaE[key] := fedt
            feaCtrls.Push(fedt, fud)
            fedt.OnEvent("Change", ObjBindMethod(PanelZones, "_OnFeather", key))
        }
        PanelZones._Tip(tFea, "Feather softens the edges of the selected rectangle zone. Every zone and every side has its own value; negative values soften inward. Not available for freeform or inverted zones.")
        tOff := g.AddText("x" lay.ix " y550 w" (labW - 6) " h24 +0x300", "Pin offset (px)")
        StyleControlTheme(tOff, dark)
        PanelZones._Tip(tOff, "Used when 'Pin rectangle to window edges' is ticked: the distance of the zone from each window edge, in pixels.")
        offE := Map()
        offCtrls := [tOff]
        for i, key in ["offL", "offR", "offT", "offB"] {
            oedt := g.AddEdit("x" colX(i) " y550 w" edW " h24")
            oud  := g.AddUpDown("+0x80 Range0-5000", 0)
            StyleControlTheme(oedt, dark)
            offE[key] := oedt
            offCtrls.Push(oedt, oud)
            oedt.OnEvent("Change", ObjBindMethod(PanelZones, "_OnOff", key))
        }
        chkInv := g.AddCheckbox("x" lay.ix " y588 w" (lay.iw - 200) " h24", "Invert: dim the whole window except this zone")
        chkProp := g.AddCheckbox("x" (lay.ix + lay.iw - 190) " y588 w190 h24", "Scale with window")
        chkPin := g.AddCheckbox("x" lay.ix " y614 w" lay.iw " h24", "Pin rectangle to window edges (uses the pin offsets above)")
        StyleControlTheme(chkInv, dark)
        StyleControlTheme(chkProp, dark)
        StyleControlTheme(chkPin, dark)
        RegisterTip(chkInv, "Invert: everything in the window is dimmed EXCEPT this zone (handy to protect everything around a content area).")
        RegisterTip(chkPin, "Rectangles only. The zone is placed by the four offsets below, measured from the window edges, instead of by the shape you drew. Good for toolbars that stay glued to an edge.")
        RegisterTip(chkProp, "On: the zone keeps the same relative place and size in the window content, so it covers the same part of the picture in windowed, maximized and fullscreen (video players, games, apps whose content scales). Off: the zone keeps its real pixel size and stays glued to the nearest window edge (sidebars, toolbars, panels that do not scale).")
        chkProp.OnEvent("Click", (*) => PanelZones._OnProp())
        chkInv.OnEvent("Click", (*) => PanelZones._OnInvert())
        chkPin.OnEvent("Click", (*) => PanelZones._OnPin())

        chkHover := g.AddCheckbox("x" lay.ix " y646 w" (lay.iw - 220) " h24", "Clear this zone while the mouse is over it")
        tDelay := g.AddText("x" (lay.ix + lay.iw - 210) " y646 w136 h24 Right +0x300", "Dim again after (s)")
        edtDelay := g.AddEdit("x" (lay.ix + lay.iw - 66) " y646 w52 h24 Number Limit3")
        udDelay := g.AddUpDown("+0x80 Range0-600", 2)
        for c in [chkHover, tDelay, edtDelay] {
            StyleControlTheme(c, dark)
        }
        RegisterTip(chkHover, "On: the dim clears while the mouse is over the zone and returns after the delay, so you can read and use that area. Clicking and selecting text under a zone always works, because the dim layer is click-through.")
        RegisterTip(edtDelay, "Seconds the zone stays clear after the mouse leaves, before it fades back to the dim / blackout.")
        PanelZones._Tip(tDelay, "Seconds the zone stays clear after the mouse leaves it, before it dims again.")
        chkHover.OnEvent("Click", (*) => PanelZones._OnHover())
        edtDelay.OnEvent("Change", (*) => PanelZones._OnDelay())
        edtName.OnEvent("Change", (*) => PanelZones._OnName())
        ctl["edtName"] := edtName
        ctl["grow"] := grow
        ctl["feaE"] := feaE
        ctl["fea"] := feaCtrls
        ctl["offE"] := offE
        ctl["chkInv"] := chkInv
        ctl["chkPin"] := chkPin
        ctl["chkProp"] := chkProp
        ctl["chkHover"] := chkHover
        ctl["edtDelay"] := edtDelay

        txtHelp := g.AddText("x" lay.ix " y682 w" lay.iw " +0x100", "Add Zones: click an app window, then draw as many rectangles or freeform shapes as you need. Edit Zones (or double-click a row) moves, resizes and renames them on the window. Dim level, fade and monitor are set per app.")
        StyleControlTheme(txtHelp, dark, true)

        ; ---- tooltips (hover any label, box or button) ----
        tip := (c, t) => PanelZones._Tip(c, t)
        tip(chkOn, "Master switch. When ON, the areas you drew are covered with a dark layer so static parts of an app (sidebars, HUDs, toolbars) cannot burn into an OLED screen. Click Apply or Save & Close to keep your changes.")
        tip(picApp, "Icon of the selected app.")
        tip(ddlApp, "The app you are editing. An app is a program (for example chrome.exe). Every app has its own zones, fade speed and monitor setting.")
        tip(chkAppOn, "App on = this app's zones are active. Untick it to pause ALL zones of this app at once without deleting them. Each zone also has its own tick box in the table.")
        PanelZones._HookHeaderTips(lv)    ; tooltips only on the table headers, not on the app / zone rows
        tip(btnAdd, "Click an app window to isolate it, then draw rectangles or freeform shapes over the static areas. Add several zones, or press Another App to continue with a different window.")
        tip(btnEdit, "Shows all zones of the selected app together on its real window. Click a zone to select it, drag to move, drag a handle to resize, drag on an empty spot to draw a new one. Double-click a row in the table does the same. OK keeps the changes, Cancel throws them away.")
        tip(btnDel, "Removes the selected zone. If it was the app's last zone, the app is removed as well.")
        tip(btnDelApp, "Removes the selected app and all of its zones (asks first when it has several).")
        tip(btnTest, "Shows every zone for 3 seconds using the values on this page, even before you click Apply and even for zones that are ticked off.")
        tip(txtApp, "App-level settings. Fade speed and monitor below apply to every zone of this app.")
        tip(tLvl, "How dark the selected zone gets.")
        tip(txtDim, "How dark the selected zone gets.")
        tip(sldDim, "How dark the selected zone gets. 0% = invisible, 100% = pure black (#000000).")
        tip(chkBlk, "Blackout: ticked sets this zone to 100% pure black (#000000). Unticked returns to the last dim level you used.")
        tip(tFade, "How long the dim takes to fade in and out (when the mouse leaves / enters the zone, or the window moves).")
        tip(txtFade, "How long the dim takes to fade in and out (0 = instant).")
        tip(sldFade, "Fade-in and fade-out time of this app's zones in milliseconds (0 = instant).")
        tip(tMon, "Limits this app's zones to one monitor.")
        tip(ddlMon, "Show this app's zones only while its window is on the chosen monitor. Drag the window elsewhere and the zones fade out; drag it back and they return.")
        tip(tName, "A label to recognise the zone in the table. It does not change how the zone works.")
        tip(edtName, "A label to recognise the zone in the table. It does not change how the zone works.")
        tip(tExp, "Makes the zone bigger (positive) or smaller (negative) on each edge, in pixels, without redrawing it.")
        tip(txtHelp, "Dim level belongs to each zone; fade speed and monitor belong to the whole app.")

        ; ---- events ----
        chkOn.OnEvent("Click", (c, *) => PanelZones._OnMaster(c))
        sldDim.OnEvent("Change", (c, *) => PanelZones._OnDim(c))
        chkBlk.OnEvent("Click", (*) => PanelZones._OnBlackout())
        sldFade.OnEvent("Change", (c, *) => PanelZones._OnFade(c))
        ddlMon.OnEvent("Change", (c, *) => PanelZones._OnMonitor(c))
         ddlApp.OnEvent("Change", (c, *) => PanelZones._OnAppPick(c))
        chkAppOn.OnEvent("Click", (c, *) => PanelZones._OnAppOn(c))
        lv.OnEvent("ItemSelect", (c, row, sel) => PanelZones._OnZonePick(row, sel))
        lv.OnEvent("Click", (c, row) => PanelZones._PickRow(row))
        lv.OnEvent("ItemFocus", (c, row) => PanelZones._PickRow(row))
        lv.OnEvent("ItemCheck", (c, row, chk) => PanelZones._OnZoneCheck(row, chk))
        btnAdd.OnEvent("Click", (*) => PanelZones.AddZoneFlow())
        btnEdit.OnEvent("Click", (*) => PanelZones.EditZonesFlow())
        lv.OnEvent("DoubleClick", (c, row) => PanelZones._EditRow(row))
        btnDel.OnEvent("Click", (*) => PanelZones._RemoveZone())
        btnDelApp.OnEvent("Click", (*) => PanelZones._RemoveApp())
        btnTest.OnEvent("Click", (*) => PanelZones.Preview(3000, true))

        ctl["chkOn"] := chkOn
        ; controls greyed out when the master switch is off (the table itself is faded by _ApplyEnabled)
        ctl["master"] := [btnStates, btnAdd, btnTest, btnEdit, btnExport, btnImport, txtHelp, picApp]
        ctl["master"].Push(hds*)
        ctl["secs"]   := [secApps, secApp, secSel]
        ; app-level controls that stay usable while the app is switched off
        ctl["appKeep"] := [btnDelApp, chkAppOn, txtApp]
        ; app-level controls that follow the "App on" switch
        ctl["appAll"] := [tFade, sldFade, txtFade, tMon, ddlMon]
        ctl["zoneAll"] := [btnDel, tLvl, sldDim, txtDim, chkBlk, tName, edtName, tExp, chkInv, chkProp, chkPin, chkHover]
        ctl["zoneAll"].Push(growCtrls*)
        ctl["pin"]    := [chkPin]
        ctl["off"]    := offCtrls
        ctl["delay"]  := [tDelay, edtDelay, udDelay]

        ; open with the first zone selected, so everything is filled in and editable straight away
        PanelZones._FillTree(PanelZones._FirstKey())
        SetTimer(ObjBindMethod(PanelZones, "_Settle"), -150)
    }

       static _StyleLv(lv, dark) {
        global ThemeTextRgb, ThemeSurfaceRgb
        try {
            DllCall("uxtheme\SetWindowTheme", "Ptr", lv.Hwnd, "Str", dark ? "DarkMode_Explorer" : "Explorer", "Ptr", 0)
            lv.Opt("c" Format("{:06X}", ThemeTextRgb) " Background" Format("{:06X}", ThemeSurfaceRgb))
            lv.SetFont("s9", "Segoe UI")
            SendMessage(0x1036, 0x10020, 0x10020, lv)    ; double buffer + full row select
        }
    }

    ; Path of an app's exe, cached in memory: looked up from a running window once, remembered in the ini for when the app is closed.
    ; A failed lookup is not repeated for 5 seconds.
    static _IconPath(exe) {
        if (PanelZones._PathCache.Has(exe) && PanelZones._PathCache[exe] != "") {
            return PanelZones._PathCache[exe]
        }
        now := A_TickCount
        if (PanelZones._PathMiss.Has(exe) && now - PanelZones._PathMiss[exe] < 5000) {
            return ""
        }
        ini := PanelZones._Ini()
        stored := ""
        try stored := IniRead(ini, "Icons", exe, "")
        if !IsLocalPath(stored) {    ; a network path would sign in to that machine just by being looked at
            stored := ""
        }
        path := ""
        try path := WinGetProcessPath("ahk_exe " exe)
        if IsLocalPath(path) {
            if (path != stored) {
                try IniWrite(path, ini, "Icons", exe)
            }
        } else {
            path := stored
        }
        if (path != "") {
            PanelZones._PathCache[exe] := path
        } else {
            PanelZones._PathMiss[exe] := now
        }
        return path
    }

    static _DdlGap := 0    ; [app-icon] space the icon takes to the left of the app dropdown

    ; Reloads the picture only when the icon actually changed
    static _ShowIcon() {
        ctl := PanelZones._Ctl
        if !ctl.Has("picApp") {
            return
        }
        exe := PanelZones._SelExe
        path := (exe = "") ? "" : PanelZones._IconPath(exe)
        if (path != "" && !FileExist(path)) {
            path := ""
        }
        if (path = PanelZones._IconShown && PanelZones._IconShown != "?") {
            return
        }
        try {
            pic := ctl["picApp"], ddl := ctl["ddlApp"]
            pic.GetPos(&px)
            ddl.GetPos(&dx, , &dw)
            if (PanelZones._IconShown = "?") {
                PanelZones._DdlGap := dx - px    ; first run: the dropdown is still where it was built
            }
            right := dx + dw
            if (path != "") {
                pic.Value := "*icon1 *w22 *h22 " path
                left := px + PanelZones._DdlGap
            } else {
                pic.Value := ""          ; [app-icon] no app: no placeholder, and the dropdown takes the space
                pic.Move(, , 0, 0)
                left := px
            }
            ddl.Move(left, , right - left)
            PanelZones._IconShown := path
        }
    }

    ; ---- table header tooltips (only the column headers show one; rows show nothing) ----
    static _HdrHooked := false
    static _HdrLast   := -1
    static _HdrFn     := ""
    static _HdrTimer  := ""

    static _HookHeaderTips(lv) {
        PanelZones._HdrLast := -1
        if !PanelZones._HdrHooked {
            PanelZones._HdrHooked := true
            PanelZones._HdrFn := ObjBindMethod(PanelZones, "_OnHdrMove")
            PanelZones._HdrTimer := ObjBindMethod(PanelZones, "_HdrCheck")
            OnMessage(0x200, PanelZones._HdrFn)    ; WM_MOUSEMOVE
        }
    }

    static _HdrHwnd() {
        lv := PanelZones._Ctl.Has("lv") ? PanelZones._Ctl["lv"] : ""
        if !IsObject(lv) {
            return 0
        }
        return DllCall("SendMessage", "Ptr", lv.Hwnd, "UInt", 0x101F, "Ptr", 0, "Ptr", 0, "Ptr")    ; LVM_GETHEADER
    }

    static _HdrHide() {
        if (PanelZones._HdrLast != -1) {
            PanelZones._HdrLast := -1
            try FloatTipHide()
        }
        if IsObject(PanelZones._HdrTimer) {
            SetTimer(PanelZones._HdrTimer, 0)
        }
    }

    static _OnHdrMove(wParam, lParam, msg, hwnd) {
        try {
            hdr := PanelZones._HdrHwnd()
            if (!hdr || hwnd != hdr) {
                return
            }
            pt := Buffer(16, 0)
            DllCall("GetCursorPos", "Ptr", pt)
            DllCall("ScreenToClient", "Ptr", hdr, "Ptr", pt)
            idx := DllCall("SendMessage", "Ptr", hdr, "UInt", 0x1206, "Ptr", 0, "Ptr", pt, "Ptr")    ; HDM_HITTEST
            idx := (idx << 32) >> 32    ; sign-extend: -1 = not on a column
            if (idx = PanelZones._HdrLast) {
                return
            }
            tips := [
                "Zone: the app (top level) or the zone (indented). Tick a zone to switch it on or off.",
                "Shape: Rect or Free. Pinned = placed by window-edge offsets, inv = inverted (dims everything except the zone).",
                "Dim: how dark the zone gets (100% = pure black).",
                "Expand: pixels each edge is pushed outward, in the order Left / Right / Top / Bottom (negative = shrink).",
                "Feather: soft edge in pixels, in the order Left / Right / Top / Bottom. Positive = soft outside, negative = soft inside, Off for freeform / inverted zones.",
                "Hover: seconds the dim stays away after the mouse leaves the zone, or Off."
            ]
            if (idx < 0 || idx >= tips.Length) {
                PanelZones._HdrHide()
                return
            }
            PanelZones._HdrLast := idx
            try FloatTipShow(tips[idx + 1])
            SetTimer(PanelZones._HdrTimer, 120)
        }
    }

    static _HdrCheck() {
        hdr := PanelZones._HdrHwnd()
        ctl := 0
        try MouseGetPos(, , , &ctl, 2)
        if (!hdr || ctl != hdr) {
            PanelZones._HdrHide()
        }
    }

    static _Tip(ctrl, text) {
        try RegisterTip(ctrl, text)
    }

    static _AppText(a, cnt) {
        return a.exe "  [" cnt (cnt = 1 ? " zone" : " zones") "]" (a.on ? "" : "  (off)")
    }

    static _ZoneCols(z) {
        shapeTxt := (z.shape = "free") ? "Freeform" : (z.pin ? "Pinned rect" : "Rectangle")
        if z.inv {
            shapeTxt .= " (inv)"
        }
        dimTxt := (z.dim >= 100) ? "Blackout" : (z.dim "%")
        feaTxt := (z.shape = "rect" && !z.inv) ? (z.feL "/" z.feR "/" z.feT "/" z.feB) : "Off"
        return [z.name, shapeTxt, dimTxt, z.gl "/" z.gr "/" z.gt "/" z.gb, feaTxt, z.hover ? (z.delay " s") : "Off"]
    }

    static _TV() {
        ctl := PanelZones._Ctl
        return ctl.Has("ddlApp") ? ctl["ddlApp"] : ""
    }

    static _FirstKey() {
        if (PanelZones._DZones.Length >= 1) {
            return { kind: "zone", exe: PanelZones._DZones[1].exe, idx: 1 }
        }
        return ""
    }

    static _SelKey() {
        if (PanelZones._SelExe = "") {
            return ""
        }
        return { kind: (PanelZones._SelIdx > 0 ? "zone" : "app"), exe: PanelZones._SelExe, idx: PanelZones._SelIdx }
    }

    static _FillTree(sel := "") {
        ddl := PanelZones._TV()
        if !IsObject(ddl) {
            return
        }
        PanelZones._Filling := true
        try {
            list := []
            items := []
            for exe, a in PanelZones._DApps {
                cnt := PanelZones._CountZones(exe)
                if (cnt = 0) {
                    continue
                }
                list.Push(exe)
                items.Push(PanelZones._AppText(a, cnt))
            }
            PanelZones._AppList := list
            if IsObject(sel) {
                PanelZones._SelExe := sel.exe
                PanelZones._SelIdx := (sel.kind = "zone") ? sel.idx : 0
            }
            pos := 0
            for i, exe in list {
                if (exe = PanelZones._SelExe) {
                    pos := i
                }
            }
            if (!pos && list.Length) {
                pos := 1
                PanelZones._SelExe := list[1]
                PanelZones._SelIdx := 0
            } else if !pos {
                PanelZones._SelExe := ""
                PanelZones._SelIdx := 0
            }
            ddl.Delete()
            if items.Length {
                ddl.Add(items)
            }
            if pos {
                ddl.Choose(pos)
            }
            a := PanelZones._SelApp()
            PanelZones._Ctl["chkAppOn"].Value := (IsObject(a) && a.on) ? 1 : 0
        }
        PanelZones._Filling := false
        PanelZones._ShowIcon()
        PanelZones._FillZones()
        PanelZones._OnSelect()
    }

    static _FillZones() {
        lv := PanelZones._Ctl.Has("lv") ? PanelZones._Ctl["lv"] : ""
        if !IsObject(lv) {
            return
        }
        PanelZones._Filling := true
        rows := []
        try {
            lv.Delete()
            exe := PanelZones._SelExe
            ok := false
            for i, z in PanelZones._DZones {
                if (z.exe = exe && i = PanelZones._SelIdx) {
                    ok := true
                }
            }
            if !ok {
                PanelZones._SelIdx := 0
                for i, z in PanelZones._DZones {
                    if (z.exe = exe) {
                        PanelZones._SelIdx := i
                        break
                    }
                }
            }
            for i, z in PanelZones._DZones {
                if (z.exe != exe) {
                    continue
                }
                rows.Push(i)
                r := lv.Add(z.on ? "Check" : "", PanelZones._ZoneCols(z)*)
                if (i = PanelZones._SelIdx) {
                    lv.Modify(r, "Select Focus Vis")
                }
            }
        }
        PanelZones._Rows := rows
        PanelZones._Filling := false
        PanelZones._NoHScroll(lv)
    }

    static _OnAppPick(c) {
        if PanelZones._Filling {
            return
        }
        i := c.Value
        if (i < 1 || i > PanelZones._AppList.Length) {
            return
        }
        PanelZones._SelExe := PanelZones._AppList[i]
        PanelZones._SelIdx := 0
        a := PanelZones._SelApp()
        PanelZones._Filling := true
        try PanelZones._Ctl["chkAppOn"].Value := (IsObject(a) && a.on) ? 1 : 0
        PanelZones._Filling := false
        PanelZones._ShowIcon()
        PanelZones._FillZones()
        PanelZones._OnSelect()
    }

    static _OnAppOn(c) {
        a := PanelZones._SelApp()
        if (PanelZones._Filling || !IsObject(a)) {
            return
        }
        if !PanelZones._DEnabled {
            c.Value := a.on ? 1 : 0
            return
        }
        a.on := !!c.Value
        PanelZones._FillTree(PanelZones._SelKey())
        PanelZones._Dirty()
        PanelZones._LiveRefresh()
    }

    static _OnZonePick(row, selected) {
        if selected {
            PanelZones._PickRow(row)
        }
    }

    ; Selects the zone in table row `row` and fills the editors. Called from ItemSelect, Click and ItemFocus, so the selection
    ; registers on the first click even if one of those events is swallowed; repeated calls for the same zone do nothing.
    static _PickRow(row) {
        if PanelZones._Filling {
            SetTimer(ObjBindMethod(PanelZones, "_PickRow", row), -30)    ; never drop a click that arrives while the table is being refilled
            return
        }
        if (PanelZones._LvLocked || row < 1 || row > PanelZones._Rows.Length) {
            return
        }
        idx := PanelZones._Rows[row]
        if ((PanelZones._SelExe "|" idx) = PanelZones._UiKey) {
            return
        }
        PanelZones._SelIdx := idx
        PanelZones._OnSelect()
    }

    static _OnZoneCheck(row, checked) {
        if (PanelZones._Filling || row < 1 || row > PanelZones._Rows.Length) {
            return
        }
        if (!PanelZones._DEnabled || PanelZones._LvLocked) {
            SetTimer(() => PanelZones._FillZones(), -1)
            return
        }
        PanelZones._DZones[PanelZones._Rows[row]].on := !!checked
        PanelZones._Dirty()
        PanelZones._LiveRefresh()
    }

    ; Re-syncs the whole tab with the draft (also called after Apply, because the window stays open)
    static RefreshUi() {
        try {
            if !IsObject(PanelZones._TV()) {
                return
            }
            PanelZones._Ctl["chkOn"].Value := PanelZones._DEnabled ? 1 : 0
            PanelZones._FillTree(PanelZones._SelKey())
        }
    }

    static _Settle() {
        try {
            if IsObject(PanelZones._TV()) {
                PanelZones._ApplyEnabled()
            }
        }
    }

    ; Reset This Tab (the Engine's ResetZonesTab can simply call this)
    static ResetTab() {
        PanelZones._DEnabled := false
              for exe, a in PanelZones._DApps {
            a.dim := 100
            a.fade := 300
            a.mon := 0
            a.st := 7
        }
        for z in PanelZones._DZones {
            z.dim := 100
        }
        if IsObject(PanelZones._TV()) {
            PanelZones._Ctl["chkOn"].Value := 0
        }
        PanelZones._StopPreview()
        PanelZones._FillTree(PanelZones._SelKey())
        PanelZones._Dirty()
    }

    ; Master switch: fades the table and greys out the controls; the selection decides which editors are live
    static _ApplyEnabled() {
        ctl := PanelZones._Ctl
        if !ctl.Has("master") {
            return
        }
        on := PanelZones._DEnabled
        app := PanelZones._SelApp()
        zone := PanelZones._SelZone()
        hasApp := on && IsObject(app)
        appOn := hasApp && app.on
        hasZone := appOn && IsObject(zone)
        ; main switch off: everything on the tab is greyed out except the switch itself
        SetControlsEnabled(ctl["master"], on)
        SetControlsEnabled([ctl["ddlApp"]], on && PanelZones._AppList.Length > 0)    ; [empty-list] nothing to drop down without apps
        PanelZones._GreySections(on)
        PanelZones._LockTable(!appOn)
        ; app switched off: its fade / monitor and all of its zone controls are greyed out too
        SetControlsEnabled(ctl["appKeep"], hasApp)
        SetControlsEnabled(ctl["appAll"], appOn)
        SetControlsEnabled(ctl["zoneAll"], hasZone)
        rectSel := hasZone && zone.shape = "rect"
        SetControlsEnabled(ctl["fea"], rectSel && !zone.inv)
        SetControlsEnabled(ctl["pin"], rectSel)
        SetControlsEnabled(ctl["off"], rectSel && zone.pin)
        SetControlsEnabled(ctl["delay"], hasZone && zone.hover)
    }

    ; Section frames / titles (whatever AddSectionBox returned): greyed together with the controls inside them
    static _GreySections(on) {
        secs := PanelZones._Ctl.Has("secs") ? PanelZones._Ctl["secs"] : []
        for sec in secs {
            try {
                if (Type(sec) = "Array") {
                    for c in sec {
                        try c.Enabled := on
                    }
                } else if IsObject(sec) {
                    SetControlsEnabled([sec.title], on)    ; [grey-all] the section heading too
                }
            }
        }
    }

    ; Master switch / "App on" off: the table keeps its normal look (never greyed or whitened by "disabled" drawing).
    ; It only becomes non-interactive and a little darker.
    static _LockTable(lock) {
        global ThemeSurfaceRgb, ThemeTextRgb
        lv := PanelZones._Ctl.Has("lv") ? PanelZones._Ctl["lv"] : ""
        if !IsObject(lv) {
            return
        }
        PanelZones._LvLocked := lock
        if (lock = PanelZones._LvShownLocked) {
            return
        }
        PanelZones._LvShownLocked := lock
        try {
            txt := PanelZones._Scale(ThemeTextRgb, lock ? 0.72 : 1.0)
            bg  := PanelZones._Scale(ThemeSurfaceRgb, lock ? 0.80 : 1.0)
            lv.Opt("c" Format("{:06X}", txt) " Background" Format("{:06X}", bg))
            lv.Redraw()
        }
    }

    ; Sizes the columns to the table's visible width (minus the vertical scrollbar) so there is never a horizontal scrollbar
    static _FitCols(lv) {
        rc := Buffer(16, 0)
        DllCall("GetClientRect", "Ptr", lv.Hwnd, "Ptr", rc)
        dpi := 0
        try dpi := DllCall("user32\GetDpiForWindow", "Ptr", lv.Hwnd, "UInt")
        if !dpi {
            dpi := A_ScreenDPI
        }
        sbW := 0
        try sbW := DllCall("user32\GetSystemMetricsForDpi", "Int", 2, "UInt", dpi, "Int")
        if !sbW {
            sbW := DllCall("GetSystemMetrics", "Int", 2, "Int")
        }
        usable := NumGet(rc, 8, "Int") - sbW - 2
        usable := Floor(usable * 96.0 / A_ScreenDPI)    ; ModifyCol scales by A_ScreenDPI/96; client rect & sbW are physical px
        if (usable < 100) {
            usable := 100
        }
        fr := [0.22, 0.17, 0.11, 0.19, 0.19]
        used := 0
        for i, f in fr {
            wi := Floor(usable * f)
            lv.ModifyCol(i, wi)
            used += wi
        }
        lv.ModifyCol(6, Max(20, usable - used))
        PanelZones._NoHScroll(lv)
        PanelZones._LockHeader(lv)
    }

    ; [fixed-columns] HDS_NOSIZING on the table's header: the user cannot resize any column (the script still sets the widths itself)
    static _LockHeader(lv) {
        try {
            hHdr := SendMessage(0x101F, 0, 0, lv.Hwnd)    ; LVM_GETHEADER
            if hHdr {
                st := DllCall("GetWindowLongW", "Ptr", hHdr, "Int", -16, "Int")
                if !(st & 0x0800) {
                    DllCall("SetWindowLongW", "Ptr", hHdr, "Int", -16, "Int", st | 0x0800)
                }
            }
        }
    }

    static _NoHScroll(lv) {
        try DllCall("user32\ShowScrollBar", "Ptr", lv.Hwnd, "Int", 0, "Int", 0)    ; SB_HORZ off
    }

    ; Multiplies the brightness of an 0xRRGGBB colour (keeps its hue, so dark stays dark instead of turning grey)
    static _Scale(rgb, k) {
        r := Min(255, Round(((rgb >> 16) & 0xFF) * k))
        g := Min(255, Round(((rgb >> 8) & 0xFF) * k))
        b := Min(255, Round((rgb & 0xFF) * k))
        return (r << 16) | (g << 8) | b
    }

    ; While the table is locked, mouse and keyboard input to it is swallowed (registered once, ahead of other handlers)
    static _HookTableInput() {
        if PanelZones._MsgHooked {
            return
        }
        PanelZones._MsgHooked := true
        fn := ObjBindMethod(PanelZones, "_TableMsg")
        for m in [0x114, 0x20E, 0x100, 0x101, 0x102, 0x104, 0x105, 0x201, 0x202, 0x203, 0x204, 0x205, 0x206] {
            OnMessage(m, fn, -1)
        }
    }

    static _TableMsg(wParam, lParam, msg, hwnd) {
        if ((msg = 0x114 || msg = 0x20E) && PanelZones._Ctl.Has("lv") && IsObject(PanelZones._Ctl["lv"])
            && hwnd = PanelZones._Ctl["lv"].Hwnd) {
            return 0    ; horizontal scroll (scrollbar or tilt wheel) is never allowed
        }
        if (PanelZones._LvLocked && PanelZones._Ctl.Has("lv") && IsObject(PanelZones._Ctl["lv"])
            && hwnd = PanelZones._Ctl["lv"].Hwnd) {
            return 0
        }
    }

    static _SelNode() {
        return PanelZones._SelKey()
    }

    static _SelApp() {
        exe := PanelZones._SelExe
        return (exe != "" && PanelZones._DApps.Has(exe)) ? PanelZones._DApps[exe] : ""
    }

    static _SelZone() {
        i := PanelZones._SelIdx
        if (i < 1 || i > PanelZones._DZones.Length || PanelZones._DZones[i].exe != PanelZones._SelExe) {
            return ""
        }
        return PanelZones._DZones[i]
    }

    static _OnSelect() {
        ctl := PanelZones._Ctl
        if (PanelZones._Filling || !ctl.Has("grow")) {
            return
        }
        app := PanelZones._SelApp()
        z := PanelZones._SelZone()
        PanelZones._Filling := true
        try {
            if IsObject(app) {
                ctl["sldFade"].Value := app.fade
                ctl["txtFade"].Text := app.fade " ms"
                ctl["ddlMon"].Value := (app.mon >= 0 && app.mon <= MonitorGetCount()) ? app.mon + 1 : 1
                ctl["txtApp"].Text := "App: " app.exe "  (fade and monitor apply to all of its zones)"
            } else {
                ctl["txtApp"].Text := "Add a zone, then pick its app above."
            }
            dimV := IsObject(z) ? z.dim : 100
            ctl["sldDim"].Value := dimV
            ctl["txtDim"].Text := dimV "%"
            ctl["chkBlk"].Value := (dimV = 100) ? 1 : 0
            if (IsObject(z) && z.dim < 100) {
                PanelZones._PrevDim[z.exe "|" PanelZones._SelIdx] := z.dim
            }
            for key, edt in ctl["grow"] {
                edt.Value := IsObject(z) ? z.%key% : 0
            }
            for key, edt in ctl["offE"] {
                edt.Value := IsObject(z) ? z.%key% : 0
            }
            for key, edt in ctl["feaE"] {
                edt.Value := IsObject(z) ? z.%key% : 0
            }
            ctl["edtName"].Value := IsObject(z) ? z.name : ""
            ctl["chkInv"].Value := IsObject(z) ? (z.inv ? 1 : 0) : 0
            ctl["chkPin"].Value := IsObject(z) ? (z.pin ? 1 : 0) : 0
            ctl["chkProp"].Value := IsObject(z) ? (z.prop ? 1 : 0) : 0
            ctl["chkHover"].Value := IsObject(z) ? (z.hover ? 1 : 0) : 0
            ctl["edtDelay"].Value := IsObject(z) ? z.delay : 2
        }
        PanelZones._Filling := false
        PanelZones._UiKey := PanelZones._SelExe "|" PanelZones._SelIdx
        PanelZones._ApplyEnabled()
        try PanelZones._RedrawSlider(ctl["sldDim"])
        try PanelZones._RedrawSlider(ctl["sldFade"])
    }

    static _RedrawSlider(c) {
        try {
            SliderRedrawNoErase(c)
        } catch {
            DllCall("RedrawWindow", "Ptr", c.Hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x0101)
        }
    }

    static _OnMaster(c) {
        PanelZones._DEnabled := !!c.Value
        PanelZones._ApplyEnabled()
        if PanelZones._DEnabled {
            PanelZones._LiveRefresh()
        } else {
            PanelZones._StopPreview()
        }
        PanelZones._Dirty()
    }

       ; ---- per-zone dim editors ----
    static _OnDim(c) {
        z := PanelZones._SelZone()
        if (PanelZones._Filling || !IsObject(z) || !PanelZones._DEnabled) {
            return
        }
        z.dim := c.Value
        PanelZones._Ctl["txtDim"].Text := z.dim "%"
        PanelZones._Ctl["chkBlk"].Value := (z.dim = 100) ? 1 : 0
        if (z.dim < 100) {
            PanelZones._PrevDim[z.exe "|" PanelZones._SelIdx] := z.dim
        }
        PanelZones._RedrawSlider(c)
        PanelZones._RefreshNode()
        PanelZones._LiveRefresh()
    }

    static _OnBlackout() {
        z := PanelZones._SelZone()
        if (PanelZones._Filling || !IsObject(z) || !PanelZones._DEnabled) {
            return
        }
        ctl := PanelZones._Ctl
        key := z.exe "|" PanelZones._SelIdx
        nv := ctl["chkBlk"].Value ? 100 : (PanelZones._PrevDim.Has(key) ? PanelZones._PrevDim[key] : 73)
        z.dim := nv
        ctl["sldDim"].Value := nv
        ctl["txtDim"].Text := nv "%"
        PanelZones._RedrawSlider(ctl["sldDim"])
        PanelZones._RefreshNode()
        PanelZones._LiveRefresh()
    }

    static _OnFade(c) {
        a := PanelZones._SelApp()
        if (PanelZones._Filling || !IsObject(a) || !PanelZones._DEnabled) {
            return
        }
        a.fade := c.Value
        PanelZones._Ctl["txtFade"].Text := a.fade " ms"
        PanelZones._RedrawSlider(c)
        PanelZones._RefreshNode()
        PanelZones._LiveRefresh()
    }

    static _OnMonitor(c) {
        a := PanelZones._SelApp()
        if (PanelZones._Filling || !IsObject(a) || !PanelZones._DEnabled) {
            return
        }
        a.mon := Max(0, c.Value - 1)
        PanelZones._RefreshNode()
        PanelZones._LiveRefresh()
    }

    ; ---- per-zone editors ----
    static _OnName() {
        z := PanelZones._SelZone()
        v := Trim(PanelZones._Ctl["edtName"].Value)
        if (PanelZones._Filling || !IsObject(z) || !PanelZones._DEnabled || v = "") {
            return
        }
        z.name := v
        PanelZones._RefreshNode()
    }

    static _OnGrow(key, ctrl, *) {
        z := PanelZones._SelZone()
        if (PanelZones._Filling || !IsObject(z) || !PanelZones._DEnabled || !IsInteger(ctrl.Value)) {
            return
        }
        nv := Max(-1000, Min(1000, Integer(ctrl.Value)))
        if (z.%key% = nv) {
            return
        }
        z.%key% := nv
        PanelZones._RefreshNode()
        PanelZones._LivePreview()
    }

    static _OnOff(key, ctrl, *) {
        z := PanelZones._SelZone()
        if (PanelZones._Filling || !IsObject(z) || !PanelZones._DEnabled || !IsInteger(ctrl.Value)) {
            return
        }
        nv := Max(0, Min(5000, Integer(ctrl.Value)))
        if (z.%key% = nv) {
            return
        }
        z.%key% := nv
        PanelZones._RefreshNode()
        PanelZones._LivePreview()
    }

    static _OnFeather(key, ctrl, *) {
        z := PanelZones._SelZone()
        if (PanelZones._Filling || !IsObject(z) || !PanelZones._DEnabled || !IsInteger(ctrl.Value)) {
            return
        }
        nv := Max(-500, Min(500, Integer(ctrl.Value)))
        if (z.%key% = nv) {
            return
        }
        z.%key% := nv
        PanelZones._RefreshNode()
        PanelZones._LivePreview()
    }

    static _OnInvert() {
        z := PanelZones._SelZone()
        if (PanelZones._Filling || !IsObject(z) || !PanelZones._DEnabled) {
            return
        }
        z.inv := !!PanelZones._Ctl["chkInv"].Value
        PanelZones._ApplyEnabled()
        PanelZones._RefreshNode()
        PanelZones._LivePreview()
    }

    static _OnProp() {
        z := PanelZones._SelZone()
        if (PanelZones._Filling || !IsObject(z) || !PanelZones._DEnabled) {
            return
        }
        z.prop := !!PanelZones._Ctl["chkProp"].Value
        PanelZones._LivePreview()
    }

    static _OnPin() {
        z := PanelZones._SelZone()
        if (PanelZones._Filling || !IsObject(z) || !PanelZones._DEnabled || z.shape != "rect") {
            return
        }
        z.pin := !!PanelZones._Ctl["chkPin"].Value
        ; first time pinned: start from the offsets of the rectangle that was drawn, so the zone doesn't jump
        if (z.pin && z.offL = 0 && z.offT = 0 && z.offR = 0 && z.offB = 0) {
            PanelZones._InitOffsets(z)
            PanelZones._Filling := true
            try {
                for key, edt in PanelZones._Ctl["offE"] {
                    edt.Value := z.%key%
                }
            }
            PanelZones._Filling := false
        }
        PanelZones._ApplyEnabled()
        PanelZones._RefreshNode()
        PanelZones._LivePreview()
    }

    ; Measures the drawn rectangle against a currently open window of the zone's app and stores it as edge offsets
    static _InitOffsets(z) {
        if (z.pts.Length < 3) {
            return
        }
        rc := 0
        hwndUsed := 0
        bsTmp := 0
        oldCtx := DllCall("SetThreadDpiAwarenessContext", "Ptr", -4, "Ptr")
        try {
            for hwnd in WinGetList("ahk_exe " z.exe) {
                if PanelZones._IsMainWindow(hwnd, z) {
                    rc := PanelZones._WinRect(hwnd)
                    if rc {
                        hwndUsed := hwnd
                        break
                    }
                }
            }
            if rc {
                bsTmp := z.cb ? PanelZones._Basis(hwndUsed, rc) : 0    ; measured while still physical-pixel aware
            }
        } finally {
            if oldCtx {
                DllCall("SetThreadDpiAwarenessContext", "Ptr", oldCtx, "Ptr")
            }
        }
        if !rc {
            return
        }
        bs := IsObject(bsTmp) ? bsTmp : { l: rc.l, t: rc.t, w: rc.r - rc.l, h: rc.b - rc.t }
        minX := 1, minY := 1, maxX := 0, maxY := 0
        for p in z.pts {
            minX := Min(minX, p[1]), maxX := Max(maxX, p[1])
            minY := Min(minY, p[2]), maxY := Max(maxY, p[2])
        }
        ; the drawn fractions are of the content area; the pinned offsets are measured from the window frame
        z.offL := Max(0, Min(5000, Round(bs.l - rc.l + minX * bs.w)))
        z.offT := Max(0, Min(5000, Round(bs.t - rc.t + minY * bs.h)))
        z.offR := Max(0, Min(5000, Round(rc.r - (bs.l + maxX * bs.w))))
        z.offB := Max(0, Min(5000, Round(rc.b - (bs.t + maxY * bs.h))))
    }

    static _OnHover() {
        z := PanelZones._SelZone()
        if (PanelZones._Filling || !IsObject(z) || !PanelZones._DEnabled) {
            return
        }
        z.hover := !!PanelZones._Ctl["chkHover"].Value
        PanelZones._RefreshNode()
        PanelZones._LiveRefresh()
        PanelZones._ApplyEnabled()
    }

    static _OnDelay() {
        z := PanelZones._SelZone()
        v := PanelZones._Ctl["edtDelay"].Value
        if (PanelZones._Filling || !IsObject(z) || !PanelZones._DEnabled || !IsInteger(v)) {
            return
        }
        z.delay := Max(0, Min(600, Integer(v)))
        PanelZones._RefreshNode()
        PanelZones._LiveRefresh()
    }

       static _RefreshNode() {
        lv := PanelZones._Ctl.Has("lv") ? PanelZones._Ctl["lv"] : ""
        z := PanelZones._SelZone()
        if (IsObject(lv) && IsObject(z)) {
            PanelZones._Filling := true
            try {
                for row, idx in PanelZones._Rows {
                    if (idx = PanelZones._SelIdx) {
                        lv.Modify(row, "", PanelZones._ZoneCols(z)*)
                        break
                    }
                }
            }
            PanelZones._Filling := false
        }
        PanelZones._Dirty()
    }

    static _RemoveZone() {
        z := PanelZones._SelZone()
        if (!IsObject(z) || !PanelZones._DEnabled) {
            return
        }
        exe := z.exe
        PanelZones._DZones.RemoveAt(PanelZones._SelIdx)
        PanelZones._SelIdx := 0
        sel := { kind: "app", exe: exe, idx: 0 }
        if !PanelZones._HasZones(exe) {
            if PanelZones._DApps.Has(exe) {
                PanelZones._DApps.Delete(exe)
            }
            sel := ""
        }
        PanelZones._FillTree(sel)
        PanelZones._Dirty()
        if PanelZones._PreviewUntil {
            PanelZones.Preview(PanelZones._HoldMs)
        }
    }

    static _RemoveApp() {
        a := PanelZones._SelApp()
        if (!IsObject(a) || !PanelZones._DEnabled) {
            return
        }
        exe := a.exe
        cnt := PanelZones._CountZones(exe)
        if (cnt > 1 && MsgBox("Remove " exe " and all " cnt " of its zones?", "Panel Zones", "YesNo Icon?") != "Yes") {
            return
        }
        i := PanelZones._DZones.Length
        while (i >= 1) {
            if (PanelZones._DZones[i].exe = exe) {
                PanelZones._DZones.RemoveAt(i)
            }
            i -= 1
        }
        if PanelZones._DApps.Has(exe) {
            PanelZones._DApps.Delete(exe)
        }
        PanelZones._SelIdx := 0
        ; [remove-smooth] hold a picture of the page while its controls update, so the changes appear in one step
        if (cnt > 1) {
            Sleep(200)    ; let the question box finish closing, so it is not in the picture
        }
        try WinActivate("ahk_id " PanelZones._Gui.Hwnd)    ; the picture is only taken when this window is in front
        TabCurtainShow()
        try {
            PanelZones._FillTree("")
            PanelZones._Dirty()
        } finally {
            SetTimer(PanelZonesReveal, -200)    ; late repaints and fades finish behind the picture first
        }
        if PanelZones._PreviewUntil {
            PanelZones.Preview(PanelZones._HoldMs)
        }
    }

    ; =========================================================================
    ; 5. Live preview (no Apply needed)
    ; =========================================================================
    ; Shows / updates the zones on the real windows immediately.
    ; If a preview is already running, the overlays are updated in place so they don't flash or re-fade.
    static _LivePreview() {
        if (!PanelZones._DEnabled || PanelZones._Picking) {
            return
        }
        if !PanelZones._PreviewUntil {
            PanelZones.Preview(PanelZones._HoldMs)
            return
        }
        run := PanelZones._BuildRun("draft")
        PanelZones._Run := run
        stale := []
        for key, e in PanelZones._Ov {
            idx := Integer(StrSplit(key, "|")[1])
            if (idx >= 1 && idx <= run.zones.Length) {
                if (PanelZones._HasFeather(run.zones[idx]) != e.per) {
                    stale.Push(key)
                    continue
                }
                e.z := run.zones[idx]
                e.key := ""            ; force re-layout with the new values
                e.rgnPending := true
            }
        }
        for key in stale {
            try PanelZones._FreeMask(PanelZones._Ov[key])
            try PanelZones._Ov[key].ov.Destroy()
            PanelZones._Ov.Delete(key)
        }
        PanelZones._ScanTick := 0      ; pick up check box changes straight away
        PanelZones._PreviewUntil := A_TickCount + PanelZones._HoldMs
    }

    ; Refreshes a running preview after any other edit (dim, fade, monitor, hover, delay)
    static _LiveRefresh() {
        ; always start / update the live preview: edits show on the real windows without pressing Apply
        PanelZones._LivePreview()
    }

    static _StopPreview() {
        if PanelZones._PreviewUntil {
            PanelZones._PreviewUntil := 0
            PanelZones._ClearOverlays()
            PanelZones._SyncRuntime()
        }
    }
}
; 32-bit user32 has no *WindowLongPtr exports
WinLongFn(verb) {
    return "user32\" verb (A_PtrSize = 8 ? "WindowLongPtrW" : "WindowLongW")
}

; [remove-smooth] repaint the whole window once, then lift the picture
PanelZonesReveal() {
    try DllCall("RedrawWindow", "Ptr", PanelZones._Gui.Hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x0181)
    TabCurtainRelease()
}

; [draw-awake] While zones are being drawn or edited, the monitor under the mouse counts as active.
; The timer stops by itself when the editor closes. Manual dim / blackout is not changed.
PanelZonesHoldAwake() {
    global lastPrimaryActiveTick, extraMonLastActiveTick, lastExtraActiveTick
    if !PanelZones._Picking {
        SetTimer(PanelZonesHoldAwake, 0)
        return
    }
    pt := Buffer(8, 0)
    if !DllCall("GetCursorPos", "Ptr", pt) {
        return
    }
    x := NumGet(pt, 0, "Int"), y := NumGet(pt, 4, "Int")
    Loop MonitorGetCount() {
        MonitorGet(A_Index, &l, &t, &r, &b)
        if (x >= l && x < r && y >= t && y < b) {
            if (A_Index = MonitorGetPrimary()) {
                lastPrimaryActiveTick := A_TickCount
            } else {
                extraMonLastActiveTick[A_Index] := A_TickCount
                lastExtraActiveTick := A_TickCount
            }
            return
        }
    }
}

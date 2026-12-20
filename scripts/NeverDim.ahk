#Requires AutoHotkey v2.0
class NeverDim {
    static ALL        := 31
    static Rules      := Map()
    static Why        := ""
    static ExeCache   := Map()
    static ExeCacheTick := 0

    static Dlg   := ""
    static Ui    := 0
    static Draft := []
    static Edt   := ""
    static AllItems := []

    static ParseItems(text) {
        items := []
        index := Map()
        for part in StrSplit(text, ",") {
            part := Trim(part)
            if (part = "") {
                continue
            }
            exe := part
            mask := this.ALL
            p := InStr(part, ":", , -1)
            if (p && RegExMatch(SubStr(part, p + 1), "i)^\s*(?:[FMWBN]*|-)\s*$")) {    ; a drive letter's colon is not a condition suffix
                exe := Trim(SubStr(part, 1, p - 1))
                letters := StrUpper(Trim(SubStr(part, p + 1)))
                if (letters != "") {
                    mask := 0
                    Loop Parse letters {
                        q := InStr("FMWBN", A_LoopField)
                        if q {
                            mask |= (1 << (q - 1))
                        }
                    }
                }
            }
            exe := RegExReplace(Trim(exe, ' "'), "^.*\\")    ; a pasted full path is matched by its file name
            if (exe = "") {
                continue
            }
            key := StrLower(exe)
            if index.Has(key) {
                items[index[key]].mask |= mask
            } else {
                items.Push({ exe: exe, mask: mask })
                index[key] := items.Length
            }
        }
        return items
    }

    static Parse(text) {
        rules := Map()
        names := []
        for it in this.ParseItems(text) {
            rules[StrLower(it.exe)] := it.mask
            names.Push(it.exe)
        }
        this.Rules := rules
        return names
    }

    static StateName(bit) {
        static names := ["Fullscreen", "Maximized", "Windowed", "In the background", "Minimized / tray only"]
        Loop 5 {
            if (bit = (1 << (A_Index - 1))) {
                return names[A_Index]
            }
        }
        return ""
    }

    static Summary(mask) {
        if (mask = this.ALL) {
            return "Always (any state)"
        }
        if (mask = 0) {
            return "Never (rule is off)"
        }
        out := ""
        Loop 5 {
            if ((mask >> (A_Index - 1)) & 1) {
                out .= (out = "" ? "" : ", ") this.StateName(1 << (A_Index - 1))
            }
        }
        return out
    }

    static PdhState   := 0
    static PdhQuery   := 0
    static PdhCounter := 0
    static PdhTick    := 0
    static GpuUntil   := 0
    static GpuWhy     := ""
    static GpuExe     := ""

    static CheckGpuEncode() {
        now := A_TickCount
        if (now - this.PdhTick >= 2000) {
            this.PdhTick := now
            try this.SampleGpu(now)
        }
        return (now < this.GpuUntil)
    }

    static PdhInit() {
        if (this.PdhState != 0) {
            return (this.PdhState = 1)
        }
        this.PdhState := -1
        DllCall("kernel32\LoadLibraryW", "WStr", "pdh.dll", "Ptr")    ; keep loaded: query handles live across calls
        q := 0
        if (DllCall("pdh\PdhOpenQueryW", "Ptr", 0, "UPtr", 0, "Ptr*", &q, "UInt") != 0) {
            return false
        }
        c := 0
        if (DllCall("pdh\PdhAddEnglishCounterW", "Ptr", q, "WStr", "\GPU Engine(*)\Utilization Percentage", "UPtr", 0, "Ptr*", &c, "UInt") != 0) {
            DllCall("pdh\PdhCloseQuery", "Ptr", q)
            return false
        }
        DllCall("pdh\PdhCollectQueryData", "Ptr", q, "UInt")
        this.PdhQuery := q
        this.PdhCounter := c
        this.PdhState := 1
        return true
    }

    ; Closes the PDH query on exit / reload (the DLL itself stays pinned for the life of the process)
    static PdhShutdown() {
        if (this.PdhQuery) {
            try DllCall("pdh\PdhCloseQuery", "Ptr", this.PdhQuery, "UInt")
        }
        this.PdhQuery := 0
        this.PdhCounter := 0
        this.PdhState := 0
    }

    static SampleGpu(now) {
        static skip := Map("system", 1, "dwm.exe", 1, "nvidia share.exe", 1, "nvcontainer.exe", 1, "nvsphelper64.exe", 1,
            "gamebar.exe", 1, "gamebarftserver.exe", 1, "gamebarpresencewriter.exe", 1)
        if !this.PdhInit() {
            return
        }
        DllCall("pdh\PdhCollectQueryData", "Ptr", this.PdhQuery, "UInt")
        size := 0, count := 0
        rc := DllCall("pdh\PdhGetFormattedCounterArrayW", "Ptr", this.PdhCounter, "UInt", 0x200, "UInt*", &size, "UInt*", &count, "Ptr", 0, "UInt")
        if (rc != 0x800007D2 || size = 0) {
            return
        }
        buf := Buffer(size, 0)
        rc := DllCall("pdh\PdhGetFormattedCounterArrayW", "Ptr", this.PdhCounter, "UInt", 0x200, "UInt*", &size, "UInt*", &count, "Ptr", buf, "UInt")
        if (rc != 0) {
            return
        }
        own := DllCall("GetCurrentProcessId", "UInt")
        ; PDH_FMT_COUNTERVALUE_ITEM_W = { LPWSTR szName; PDH_FMT_COUNTERVALUE FmtValue; }
        ; PDH_FMT_COUNTERVALUE has 8-byte alignment (double/LONGLONG) on both x86 and x64,
        ; so CStatus is at +8, doubleValue at +16, and sizeof = 24 on both 32-bit and 64-bit.
        itemSize := 24
        Loop count {
            off := (A_Index - 1) * itemSize
            if (NumGet(buf, off + 8, "UInt") > 1 || NumGet(buf, off + 16, "Double") <= 0) {    ; CStatus 0 / 1 = valid data
                continue
            }
            namePtr := NumGet(buf, off, "Ptr")
            if !namePtr {
                continue
            }
            name := StrGet(namePtr, "UTF-16")
            if (!InStr(name, "engtype_VideoEncode") || !RegExMatch(name, "pid_(\d+)_", &m)) {
                continue
            }
            pid := Integer(m[1])
            exe := ""
            try exe := ProcessGetName(pid)
            if (pid = own || exe = "" || skip.Has(StrLower(exe))) {
                continue
            }
            this.GpuExe := StrLower(exe)
            this.GpuWhy := RegExReplace(exe, "i)\.exe$") " (sharing / streaming)"
            this.GpuUntil := now + 8000
            return
        }
    }

    static DiscordApps := Map("discord.exe", true, "discordptb.exe", true, "discordcanary.exe", true)

    static QueryDiscordDisplayRequests() {
        if (VerCompare(A_OSVersion, "10.0.14393") < 0) {
            return Map()
        }
        static requests := Buffer(16384, 0)
        Loop {
            status := DllCall("powrprof\PowerInformationWithPrivileges", "Int", 45, "Ptr", 0, "UInt", 0, "Ptr", requests.Ptr, "UInt", requests.Size, "UInt")
            if (status = 0) {
                break
            }
            if (status = 0xC0000023 && requests.Size < 1048576) {
                requests := Buffer(requests.Size * 2, 0)
                continue
            }
            throw Error("GetPowerRequestList returned " Format("0x{:08X}", status))
        }
        return this.GetDiscordDisplayRequestApps(requests)
    }

    static GetDiscordDisplayRequestApps(requests) {
        wordSize := A_Is64bitOS ? 8 : 4
        wordType := A_Is64bitOS ? "UInt64" : "UInt"
        diagOffset := A_Is64bitOS ? 32 : 28
        if (requests.Size < wordSize) {
            throw Error("Truncated power request list")
        }
        count := NumGet(requests, 0, wordType)
        if (count < 0 || count > requests.Size // wordSize - 1) {
            throw Error("Invalid power request count")
        }
        apps := Map()
        Loop count {
            offset := NumGet(requests, A_Index * wordSize, wordType)
            if (offset < (count + 1) * wordSize || offset > requests.Size - diagOffset - 5 * wordSize) {
                throw Error("Invalid power request offset")
            }
            if (!(NumGet(requests, offset, "UInt") & 1) || !NumGet(requests, offset + 4, "UInt")
                || NumGet(requests, offset + diagOffset + wordSize, "UInt") != 1) {
                continue
            }
            pid := NumGet(requests, offset + diagOffset + 3 * wordSize, "UInt")
            exe := ""
            try exe := StrLower(ProcessGetName(pid))
            if this.DiscordApps.Has(exe) {
                apps[exe] := true
            }
        }
        return apps
    }

    static Evaluate() {
        if this.EvaluateList() {
            return true
        }
        this.GetActiveShareExes(&backgroundDiscord)
        if backgroundDiscord {
            this.Why := "Discord (live stream)"
            this.LogShare()
            return true
        }
        return false
    }

    static GetActiveShareExes(&backgroundDiscord := false) {
        global Never_Dim_On_Share, Share_Fullscreen_Apps
        static cache := Map(), cachedBackgroundDiscord := false, lastTick := 0
        backgroundDiscord := false
        if !Never_Dim_On_Share {
            return Map()
        }
        if (A_TickCount - lastTick < 500) {
            backgroundDiscord := cachedBackgroundDiscord
            return cache
        }
        lastTick := A_TickCount
        active := Map()

        running := this.AllProcessNames()
        if (Share_Fullscreen_Apps != "") {
            need := Map()
            for part in StrSplit(Share_Fullscreen_Apps, ",") {
                nm := StrLower(Trim(part))
                if (nm != "" && running.Has(nm)) {
                    need[nm] := true
                }
            }
            if (need.Count > 0) {
                states := this.WalkWindows(need)
                for nm in need {
                    if (states.Has(nm) && states[nm] = 1) {
                        active[nm] := RegExReplace(running[nm], "i)\.exe$") " (fullscreen)"
                    }
                }
                hasDiscordNeed := false
                for exe in this.DiscordApps {
                    if need.Has(exe) {
                        hasDiscordNeed := true
                        break
                    }
                }
                if hasDiscordNeed {
                    try {
                        for exe in this.QueryDiscordDisplayRequests() {
                            if need.Has(exe) {
                                active[exe] := "Discord (live stream)"
                                ; A minimized or tray-only stream has no visible window to protect a monitor.
                                if !states.Has(exe) {
                                    backgroundDiscord := true
                                }
                            }
                        }
                    }
                }
            }
        }

        static base := "HKCU\Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\"
        static caps := ["graphicsCaptureProgrammatic", "graphicsCaptureWithoutBorder"]
        nowFt  := DateDiff(A_NowUTC, "16010101000000", "Seconds") * 10000000
        bootFt := nowFt - A_TickCount * 10000
        for cap in caps {
            root := base cap
            try {
                Loop Reg, root, "K" {
                    name := A_LoopRegName
                    if (name = "NonPackaged") {
                        npRoot := root "\NonPackaged"
                        Loop Reg, npRoot, "K" {
                            exePath := A_LoopRegName
                            exe := SubStr(exePath, InStr(exePath, "#", , -1) + 1)
                            key := StrLower(exe)
                            if ((running.Count ? running.Has(key) : ProcessExist(exe)) && this.CaptureActive(npRoot "\" exePath, bootFt)) {
                                active[key] := RegExReplace(exe, "i)\.exe$") " (screen share)"
                            }
                        }
                    } else if this.CaptureActive(root "\" name, bootFt) {
                        pkg := StrLower(StrSplit(name, "_")[1])
                        active[pkg] := StrSplit(name, "_")[1] " (screen share)"
                    }
                }
            }
        }

        if (this.CheckGpuEncode() && this.GpuExe != "") {
            active[this.GpuExe] := this.GpuWhy
        }

        cache := active
        cachedBackgroundDiscord := backgroundDiscord
        return active
    }

    static CaptureActive(key, bootFt) {
        sub   := SubStr(key, 6)
        stop  := this.ReadNum(sub, "LastUsedTimeStop")
        start := this.ReadNum(sub, "LastUsedTimeStart")
        if (stop = "" || start = "") {
            return false
        }
        return (stop = 0 && start > 0 && start >= bootFt - 600000000)
    }

    static ReadNum(sub, name) {
        buf := Buffer(8, 0)
        cb  := 8
        rc := DllCall("advapi32\RegGetValueW", "Ptr", -2147483647, "WStr", sub, "WStr", name, "UInt", 0x50, "Ptr", 0, "Ptr", buf, "UInt*", &cb, "Int")
        return (rc = 0) ? NumGet(buf, 0, "Int64") : ""
    }

    static LogShare() {
        static last := ""
        if (this.Why != last) {
            last := this.Why
            try DebugLogEvent("Never dim: " this.Why, "DEBUG")
        }
    }

    static SetShare(on) {
        global Never_Dim_On_Share, lastExcludedCheckTick, IniPath, ConfigDir
        Never_Dim_On_Share := !!on
        lastExcludedCheckTick := 0
        try DirCreate(ConfigDir)
        try IniWrite(on ? 1 : 0, IniPath, "NeverDim", "OnShare")
        try DebugLogEvent("Never dim during screen share: " (on ? "on" : "off"), "DEBUG")
    }

    static EvaluateList() {
        this.Why := ""
        need := Map()
        for key, mask in this.Rules {
            if (mask = 0 || !ProcessExist(key)) {
                continue
            }
            if (mask = this.ALL) {
                this.Why := key " (running)"
                return true
            }
            need[key] := true
        }
        if (need.Count = 0) {
            return false
        }
        states := this.WalkWindows(need)
        for key in need {
            st := states.Has(key) ? states[key] : 16
            if (this.Rules[key] & st) {
                this.Why := key " (" this.StateName(st) ")"
                return true
            }
        }
        return false
    }

    static WalkWindows(need) {
        states := Map()
        aboves := []
        rc := Buffer(16, 0)
        mi := Buffer(40, 0)
        h := DllCall("GetTopWindow", "Ptr", 0, "Ptr")
        Loop 500 {
            if !h {
                break
            }
            cur := h
            h := DllCall("GetWindow", "Ptr", cur, "UInt", 2, "Ptr")
            pid := 0
            if !this.IsAppWindow(cur, &pid) {
                continue
            }
            if DllCall("IsIconic", "Ptr", cur, "Int") {
                continue
            }
            if !DllCall("GetWindowRect", "Ptr", cur, "Ptr", rc.Ptr) {
                continue
            }
            wl := NumGet(rc, 0, "Int"), wt := NumGet(rc, 4, "Int"), wr := NumGet(rc, 8, "Int"), wb := NumGet(rc, 12, "Int")
            if (wr - wl < 2 || wb - wt < 2) {
                continue
            }
            exe := this.ExeOf(cur, pid)
            if (exe != "" && need.Has(exe) && !states.Has(exe)) {
                area := (wr - wl) * (wb - wt)
                covered := false
                for a in aboves {
                    ix := Min(wr, a[3]) - Max(wl, a[1])
                    iy := Min(wb, a[4]) - Max(wt, a[2])
                    if (ix > 0 && iy > 0 && ix * iy * 2 > area) {
                        covered := true
                        break
                    }
                }
                if covered {
                    st := 8
                } else {
                    hMon := DllCall("MonitorFromWindow", "Ptr", cur, "UInt", 2, "Ptr")
                    NumPut("UInt", 40, mi, 0)
                    DllCall("GetMonitorInfoW", "Ptr", hMon, "Ptr", mi.Ptr)
                    ml := NumGet(mi, 4, "Int"), mt := NumGet(mi, 8, "Int"), mr := NumGet(mi, 12, "Int"), mb := NumGet(mi, 16, "Int")
                    spans := (wl <= ml + 1 && wt <= mt + 1 && wr >= mr - 1 && wb >= mb - 1)
                    zoomed := DllCall("IsZoomed", "Ptr", cur, "Int")
                    caption := ((DllCall("GetWindowLongW", "Ptr", cur, "Int", -16, "UInt") & 0xC00000) = 0xC00000)
                    workFull := (NumGet(mi, 20, "Int") <= ml + 1 && NumGet(mi, 24, "Int") <= mt + 1 && NumGet(mi, 28, "Int") >= mr - 1 && NumGet(mi, 32, "Int") >= mb - 1)
                    if (zoomed && (caption || workFull)) {
                        st := 2
                    } else if spans {
                        st := 1
                    } else if zoomed {
                        st := 2
                    } else {
                        st := 4
                    }
                }
                states[exe] := st
                if (states.Count >= need.Count) {
                    break
                }
            }
            if (aboves.Length < 200) {
                aboves.Push([wl, wt, wr, wb])
            }
        }
        return states
    }

    static IsAppWindow(h, &pid) {
        static skip := Map("Progman", 1, "WorkerW", 1, "Shell_TrayWnd", 1, "Shell_SecondaryTrayWnd", 1,
            "Windows.UI.Core.CoreWindow", 1, "XamlExplorerHostIslandWindow", 1, "TopLevelWindowForOverflowXamlIsland", 1,
            "NotifyIconOverflowWindow", 1, "#32768", 1, "Xaml_WindowedPopupClass", 1)
        static cls := Buffer(512, 0)
        static own := DllCall("GetCurrentProcessId", "UInt")
        pid := 0
        if !DllCall("IsWindowVisible", "Ptr", h, "Int") {
            return false
        }
        ex := DllCall("GetWindowLongW", "Ptr", h, "Int", -20, "UInt")
        if (((ex & 0x80) && !(ex & 0x40000)) || (ex & 0x08000000) || (ex & 0x20)) {
            return false
        }
        cloaked := 0
        DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", h, "UInt", 14, "UInt*", &cloaked, "UInt", 4)
        if cloaked {
            return false
        }
        DllCall("GetWindowThreadProcessId", "Ptr", h, "UInt*", &pid, "UInt")
        if (!pid || pid = own) {
            return false
        }
        if DllCall("GetClassNameW", "Ptr", h, "Ptr", cls.Ptr, "Int", 256) {
            if skip.Has(StrGet(cls.Ptr, "UTF-16")) {
                return false
            }
        }
        return true
    }

    static ExeOf(h, pid) {
        if (A_TickCount - this.ExeCacheTick > 60000) {
            this.ExeCache := Map()
            this.ExeCacheTick := A_TickCount
        }
        if this.ExeCache.Has(pid) {
            return this.ExeCache[pid]
        }
        name := ""
        try name := StrLower(WinGetProcessName("ahk_id " h))
        this.ExeCache[pid] := name
        return name
    }

    static ListWindowApps() {
        apps := []
        seen := Map()
        h := DllCall("GetTopWindow", "Ptr", 0, "Ptr")
        Loop 500 {
            if !h {
                break
            }
            cur := h
            h := DllCall("GetWindow", "Ptr", cur, "UInt", 2, "Ptr")
            pid := 0
            if !this.IsAppWindow(cur, &pid) {
                continue
            }
            exe := this.ExeOf(cur, pid)
            if (exe = "" || seen.Has(exe)) {
                continue
            }
            title := ""
            try title := WinGetTitle("ahk_id " cur)
            if (title = "") {
                continue
            }
            seen[exe] := true
            apps.Push({ exe: exe, title: SubStr(title, 1, 60) })
        }
        return apps
    }

    static AllProcessNames() {
        names := Map()
        snap := DllCall("CreateToolhelp32Snapshot", "UInt", 0x2, "UInt", 0, "Ptr")
        if (!snap || snap = -1) {
            return names
        }
        pe := Buffer(A_PtrSize = 8 ? 568 : 556, 0)
        NumPut("UInt", pe.Size, pe, 0)
        off := (A_PtrSize = 8) ? 44 : 36
        ok := DllCall("Process32FirstW", "Ptr", snap, "Ptr", pe.Ptr, "Int")
        while ok {
            nm := StrGet(pe.Ptr + off, "UTF-16")
            if (nm != "") {
                names[StrLower(nm)] := nm
            }
            ok := DllCall("Process32NextW", "Ptr", snap, "Ptr", pe.Ptr, "Int")
        }
        DllCall("CloseHandle", "Ptr", snap)
        return names
    }

    static IsNoise(key) {
        static noise := Map("system", 1, "system idle process", 1, "registry", 1, "memory compression", 1,
            "smss.exe", 1, "csrss.exe", 1, "wininit.exe", 1, "services.exe", 1, "lsass.exe", 1, "svchost.exe", 1,
            "fontdrvhost.exe", 1, "winlogon.exe", 1, "dwm.exe", 1, "conhost.exe", 1, "runtimebroker.exe", 1,
            "sihost.exe", 1, "taskhostw.exe", 1, "ctfmon.exe", 1, "dllhost.exe", 1, "audiodg.exe", 1,
            "wudfhost.exe", 1, "spoolsv.exe", 1, "searchindexer.exe", 1, "securityhealthservice.exe", 1)
        return noise.Has(key)
    }

    static BuildItems(includeBackground) {
        items := []
        seen := Map()
        for a in this.ListWindowApps() {
            items.Push(a.exe " | " a.title)
            seen[a.exe] := true
        }
        if includeBackground {
            lst := ""
            for key, nm in this.AllProcessNames() {
                if (!seen.Has(key) && !this.IsNoise(key)) {
                    lst .= nm " | (no window)`n"
                }
            }
            if (lst != "") {
                for line in StrSplit(Sort(RTrim(lst, "`n")), "`n") {
                    items.Push(line)
                }
            }
        }
        return items
    }

    static Open(edt) {
        global UI_Dark_Mode, SettingsGui, ThemeSurfaceRgb
        if IsObject(this.Dlg) {
            try {
                this.Dlg.Show()
                return
            }
        }
        this.Edt := edt
        this.Draft := this.ParseItems(edt.Value)
        this.AllItems := this.BuildItems(false)
        dark := UI_Dark_Mode
        owner := IsObject(SettingsGui) ? (" +Owner" SettingsGui.Hwnd) : ""
        g := Gui("+DPIScale -MaximizeBox -MinimizeBox" owner, "Never Dim - apps and conditions")
        ApplyGuiTheme(g, dark)
        g.MarginX := 16
        g.MarginY := 14
        ui := {}

        t0 := g.AddText("x16 y14 w588 +0x100", "Pick an app, then choose when it should keep the screen from dimming.")
        StyleControlTheme(t0, dark)
        tRun := g.AddText("x16 y46 w588 +0x100", "Running apps  (pick one, search, or type an .exe name)")
        StyleControlTheme(tRun, dark, true)
        ui.cmb := g.AddComboBox("x16 y68 w356 r14", this.AllItems)
        ui.btnRef := g.AddButton("x378 y67 w90 h26", "Refresh")
        ui.btnAdd := g.AddButton("x474 y67 w130 h26 Default", "Add to list")
        ui.flt := g.AddEdit("x16 y100 w356 r1")
        try DllCall("SendMessageW", "Ptr", ui.flt.Hwnd, "UInt", 0x1501, "Ptr", 0, "Str", "Filter apps or .exe names...", "Ptr")
        ui.chkBg := g.AddCheckbox("x378 y103 w226", "Include background processes")
        for c in [ui.cmb, ui.btnRef, ui.btnAdd, ui.flt, ui.chkBg] {
            StyleControlTheme(c, dark)
        }

        tList := g.AddText("x16 y134 w588 +0x100", "Apps that keep the screen from dimming")
        StyleControlTheme(tList, dark, true)
        lvColors := (dark ? "cFFFFFF" : "c000000") " Background" Format("{:06X}", ThemeSurfaceRgb)
        ui.lv := g.AddListView("x16 y154 w588 h138 -Multi NoSortHdr Grid " lvColors, ["App", "Dimming is blocked while it is..."])
        StyleControlTheme(ui.lv, dark)
        ui.btnDel := g.AddButton("x16 y298 w110 h26", "Remove")
        StyleControlTheme(ui.btnDel, dark)

        AddSectionBox(g, 16, 334, 588, 224, "Block dimming while the selected app is...", dark)
        rows := [
            ["Fullscreen", "Covers its whole monitor (games, borderless games, fullscreen video)."],
            ["Maximized", "Fills the screen apart from the taskbar."],
            ["Windowed", "Open at a normal size and not hidden behind other windows."],
            ["In the background", "Another window is covering most of it."],
            ["Minimized / tray only", "Minimized, or running without any window."]
        ]
        ui.chks := []
        ui.descs := []
        y := 360
        for r in rows {
            c := g.AddCheckbox("x32 y" y " w190", r[1])
            d := g.AddText("x226 y" (y + 2) " w366 h34 +0x100", r[2])
            StyleControlTheme(c, dark)
            StyleControlTheme(d, dark, true)
            c.OnEvent("Click", (*) => this.OnToggle())
            ui.chks.Push(c)
            ui.descs.Push(d)
            y += 38
        }

        hint := g.AddText("x16 y566 w588 h36", "Dimming stays off while ANY listed app matches. If an app is mostly covered by another window it counts as 'In the background'; otherwise it is judged by its size.")
        StyleControlTheme(hint, dark, true)

        ui.btnAll := g.AddButton("x16 y610 w100 h30", "Select all")
        ui.btnNone := g.AddButton("x122 y610 w100 h30", "Clear")
        ui.btnOk := g.AddButton("x404 y610 w96 h30", "OK")
        ui.btnCancel := g.AddButton("x508 y610 w96 h30", "Cancel")
        for c in [ui.btnAll, ui.btnNone, ui.btnOk, ui.btnCancel] {
            StyleControlTheme(c, dark)
        }

        ui.btnRef.OnEvent("Click", (*) => this.RefreshItems())
        ui.chkBg.OnEvent("Click", (*) => this.RefreshItems())
        ui.flt.OnEvent("Change", (*) => this.ApplyFilter())
        ui.btnAdd.OnEvent("Click", (*) => this.AddFromCombo())
        ui.btnDel.OnEvent("Click", (*) => this.RemoveSelected())
        ui.btnAll.OnEvent("Click", (*) => this.SetAllStates(true))
        ui.btnNone.OnEvent("Click", (*) => this.SetAllStates(false))
        ui.btnOk.OnEvent("Click", (*) => this.Accept())
        ui.btnCancel.OnEvent("Click", (*) => this.CloseDlg())
        ui.lv.OnEvent("ItemSelect", (*) => this.OnSelect())
        g.OnEvent("Close", (*) => this.CloseDlg())
        g.OnEvent("Escape", (*) => this.CloseDlg())

        this.Dlg := g
        this.Ui := ui
        this.FillList(1)
        if IsObject(SettingsGui) {
            try SettingsGui.Opt("+Disabled")
        }
        g.Show("w620 h656 Center")
    }

    static FillList(sel := 0) {
        ui := this.Ui
        if !IsObject(ui) {
            return
        }
        ui.lv.Delete()
        for it in this.Draft {
            ui.lv.Add("", it.exe, this.Summary(it.mask))
        }
        ui.lv.ModifyCol(1, 210)
        ui.lv.ModifyCol(2, 360)
        if (sel >= 1 && this.Draft.Length >= 1) {
            ui.lv.Modify(Min(sel, this.Draft.Length), "Select Focus")
        }
        this.OnSelect()
    }

    static OnSelect() {
        ui := this.Ui
        if !IsObject(ui) {
            return
        }
        row := ui.lv.GetNext(0)
        has := (row >= 1 && row <= this.Draft.Length)
        mask := has ? this.Draft[row].mask : 0
        Loop 5 {
            ui.chks[A_Index].Value := (mask >> (A_Index - 1)) & 1
        }
        SetControlsEnabled(ui.chks, has)
        SetControlsEnabled(ui.descs, has)
        ui.btnDel.Enabled := has
        for c in ui.chks {
            RedrawNoErase(c)
        }
    }

    static OnToggle() {
        ui := this.Ui
        if !IsObject(ui) {
            return
        }
        row := ui.lv.GetNext(0)
        if (row < 1 || row > this.Draft.Length) {
            return
        }
        mask := 0
        Loop 5 {
            if ui.chks[A_Index].Value {
                mask |= (1 << (A_Index - 1))
            }
        }
        this.Draft[row].mask := mask
        ui.lv.Modify(row, "Col2", this.Summary(mask))
    }

    static SetAllStates(on) {
        ui := this.Ui
        if !IsObject(ui) {
            return
        }
        row := ui.lv.GetNext(0)
        if (row < 1 || row > this.Draft.Length) {
            return
        }
        this.Draft[row].mask := on ? this.ALL : 0
        ui.lv.Modify(row, "Col2", this.Summary(this.Draft[row].mask))
        this.OnSelect()
    }

    static RefreshItems() {
        ui := this.Ui
        if !IsObject(ui) {
            return
        }
        this.AllItems := this.BuildItems(!!ui.chkBg.Value)
        this.ApplyFilter()
    }

    static ApplyFilter() {
        ui := this.Ui
        if !IsObject(ui) {
            return
        }
        query := Trim(ui.flt.Value)
        shown := []
        for line in this.AllItems {
            ok := true
            for term in StrSplit(query, " ") {
                if (term != "" && !InStr(line, term)) {
                    ok := false
                    break
                }
            }
            if ok {
                shown.Push(line)
            }
        }
        ui.cmb.Delete()
        if (shown.Length >= 1) {
            ui.cmb.Add(shown)
            if (query != "") {
                try ui.cmb.Choose(1)
            }
        }
    }

    static AddFromCombo() {
        ui := this.Ui
        if !IsObject(ui) {
            return
        }
        txt := Trim(ui.cmb.Text)
        if (txt = "") {
            return
        }
        p := InStr(txt, " | ")
        if p {
            txt := SubStr(txt, 1, p - 1)
        }
        last := 0
        for piece in StrSplit(txt, ",") {
            exe := Trim(piece)
            if (exe = "") {
                continue
            }
            if !InStr(exe, ".") {
                exe .= ".exe"
            }
            idx := 0
            for i, it in this.Draft {
                if (StrLower(it.exe) = StrLower(exe)) {
                    idx := i
                    break
                }
            }
            if !idx {
                this.Draft.Push({ exe: exe, mask: this.ALL })
                idx := this.Draft.Length
            }
            last := idx
        }
        if !last {
            return
        }
        this.FillList(last)
        try ui.cmb.Choose(0)
        DllCall("SendMessageW", "Ptr", ui.cmb.Hwnd, "UInt", 0xC, "Ptr", 0, "Str", "")
    }

    static RemoveSelected() {
        ui := this.Ui
        if !IsObject(ui) {
            return
        }
        row := ui.lv.GetNext(0)
        if (row < 1 || row > this.Draft.Length) {
            return
        }
        this.Draft.RemoveAt(row)
        this.FillList(row)
    }

    static Accept() {
        parts := []
        for it in this.Draft {
            if (it.mask = this.ALL) {
                parts.Push(it.exe)
            } else if (it.mask = 0) {
                parts.Push(it.exe ":-")
            } else {
                letters := ""
                Loop 5 {
                    if ((it.mask >> (A_Index - 1)) & 1) {
                        letters .= SubStr("FMWBN", A_Index, 1)
                    }
                }
                parts.Push(it.exe ":" letters)
            }
        }
        text := JoinArray(parts, ", ")
        edt := this.Edt
        this.CloseDlg()
        try {
            edt.Value := text
            MarkSettingsDirty()
        }
    }

    static CloseDlg() {
        global SettingsGui
        if IsObject(SettingsGui) {
            try SettingsGui.Opt("-Disabled")
        }
        dlg := this.Dlg
        this.Dlg := ""
        this.Ui := 0
        if IsObject(dlg) {
            try dlg.Destroy()
        }
        if IsObject(SettingsGui) {
            try WinActivate("ahk_id " SettingsGui.Hwnd)
        }
    }
}
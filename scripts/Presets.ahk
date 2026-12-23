; ==============================================================================
; Presets.ahk  -  Per-app presets: data model, matching the running / focused app, reading and writing the presets ini
;
; Part of OLED Engine. Included by OLED_Engine.ahk (see its "FEATURE MODULES" block);
; do not run this file on its own. The code below was moved out of OLED_Engine.ahk unchanged (the tab builder was moved there last).
;
; Functions (31):
;   NewPresetObj, PresetMax, PresetInt, InvalidatePresetCache, ClonePresetObj, PresetExeName,
;   PresetNormalizeExe, PresetHasExe, PresetNameTaken, PresetUniqueName, PresetSanitize,
;   PresetConflictName, PresetIsPinned, PresetTemplates, GetPresetForegroundExe, PresetAppRunning,
;   GetActivePresetIdx, GetPresetValue, PresetNeverDimActive, GetDesktopIdleSec, PresetTaskbarTarget,
;   PresetApplyTaskbar, ParsePresetsText, PresetToIniText, PresetsToIniText, LoadPresetsFromIni,
;   PresetNotifySaveFailure, SavePresetsToIni, PresetSummaryText,
;   PresetPickRunningApps, BuildPresetsTab (the Presets tab layout and its "pick from running programs" window)
; ==============================================================================

; ------------------------------------------------------------------------------
; PRESETS - data model
; A preset is a named bundle of overrides that switches on while its apps run (or are focused), or when
; it is activated by hand. The first enabled preset in the list that matches wins (list order = priority).
; Every number is "0 = keep the normal setting".
; ------------------------------------------------------------------------------
NewPresetObj(name) {
    return { name: name, enabled: true, paths: [], neverDim: false, fgOnly: false, tbHide: false, timeOn: false, timeFrom: 1320, timeTo: 420, m1Sec: 0, m1Dim: 0, m2Sec: 0, m2Dim: 0, deskSec: 0 }
}

PresetMax() {
    return 50
}

PresetInt(v, maxV := 3600) {
    return IsInteger(v) ? Max(0, Min(maxV, Integer(v))) : 0
}

; ---- time-of-day window (schedule) helpers: times are minutes after midnight, 0-1439 ----
; Accepts 24-hour and 12-hour typing: "22:00", "2200", "7:30", "10:00 PM", "10pm", "10.30 p.m." -> minutes; -1 if not a time
PresetParseHHmm(s) {
    s := StrLower(Trim(s))
    ap := ""
    if RegExMatch(s, "\s*([ap])\.?\s*m?\.?$", &q) {
        ap := q[1]
        s := Trim(SubStr(s, 1, q.Pos - 1))
    }
    h := -1, mi := 0
    if RegExMatch(s, "^(\d{1,2})[:.](\d{2})$", &m) {
        h := Integer(m[1]), mi := Integer(m[2])
    } else if RegExMatch(s, "^(\d{2})(\d{2})$", &m) {
        h := Integer(m[1]), mi := Integer(m[2])
    } else if (ap != "" && RegExMatch(s, "^(\d{1,2})$", &m)) {
        h := Integer(m[1])
    }
    if (h < 0 || mi > 59) {
        return -1
    }
    if (ap != "") {
        if (h < 1 || h > 12) {
            return -1
        }
        h := Mod(h, 12) + (ap = "p" ? 12 : 0)
    } else if (h > 23) {
        return -1
    }
    return h * 60 + mi
}

; Which clock style the time boxes use on screen (saved in the presets file as an extra). The file itself always stores 24-hour.
PresetUse12h(set := "") {
    static v := ""
    if (set != "") {
        v := set ? 1 : 0
    }
    if (v = "") {    ; nothing saved yet: follow the Windows clock setting (LOCALE_ITIME: 0 = 12-hour, 1 = 24-hour)
        v := 0
        try {
            buf := Buffer(16, 0)
            if DllCall("GetLocaleInfoEx", "Ptr", 0, "UInt", 0x23, "Ptr", buf, "Int", 8) {
                v := (StrGet(buf, "UTF-16") = "0") ? 1 : 0
            }
        }
    }
    return !!v
}

PresetFmtHHmm(mins) {
    mins := Max(0, Min(1439, IsInteger(mins) ? Integer(mins) : 0))
    return Format("{:02d}:{:02d}", mins // 60, Mod(mins, 60))
}

; Time as shown to the user, in the chosen clock style: "22:00" or "10:00 PM"
PresetShowTime(mins) {
    mins := Max(0, Min(1439, IsInteger(mins) ? Integer(mins) : 0))
    if !PresetUse12h() {
        return PresetFmtHHmm(mins)
    }
    h := mins // 60
    h12 := Mod(h, 12)
    return Format("{}:{:02d} {}", (h12 = 0 ? 12 : h12), Mod(mins, 60), (h >= 12 ? "PM" : "AM"))
}

; True while the clock is inside the preset's window. Windows may cross midnight (22:00 -> 07:00).
; From = To means "all day". A preset with the schedule switched off is not limited by time at all.
PresetInTimeWindow(p) {
    if !p.timeOn {
        return true
    }
    nowM := Integer(A_Hour) * 60 + Integer(A_Min)
    if (p.timeFrom = p.timeTo) {
        return true
    }
    if (p.timeFrom < p.timeTo) {
        return (nowM >= p.timeFrom && nowM < p.timeTo)
    }
    return (nowM >= p.timeFrom || nowM < p.timeTo)
}

InvalidatePresetCache() {
    global presetCacheTick, presetForceApply
    presetCacheTick := 0
    presetForceApply := true
}

ClonePresetObj(src) {
    c := NewPresetObj(src.name)
    c.enabled := !!src.enabled
    c.neverDim := !!src.neverDim
    c.fgOnly := !!src.fgOnly
    c.tbHide := !!src.tbHide
    c.timeOn := !!src.timeOn
    c.timeFrom := src.timeFrom
    c.timeTo := src.timeTo
    c.m1Sec := src.m1Sec
    c.m1Dim := src.m1Dim
    c.m2Sec := src.m2Sec
    c.m2Dim := src.m2Dim
    c.deskSec := src.deskSec
    for pa in src.paths {
        c.paths.Push(pa)
    }
    return c
}

; "C:\Apps\Foo\foo.exe" -> "foo.exe"; "foo.exe" -> "foo.exe"
PresetExeName(path) {
    p := Trim(path, " `t`"")
    if (p = "") {
        return ""
    }
    SplitPath(p, &exeName)
    return exeName
}

; Turns whatever the user typed into a clean .exe file name, or "" when it can't be one
PresetNormalizeExe(nm) {
    n := Trim(nm, " `t`"'")
    if (n = "") {
        return ""
    }
    SplitPath(n, &base)
    if (base = "" || StrLen(base) > 120 || RegExMatch(base, '[\*\?"<>\|/:]')) {
        return ""
    }
    if !RegExMatch(base, "i)\.exe$") {
        base .= ".exe"
    }
    return base
}

PresetHasExe(p, exeName) {
    for pa in p.paths {
        if (PresetExeName(pa) = exeName) {
            return true
        }
    }
    return false
}

PresetNameTaken(nm, skip, list) {
    for q in list {
        if (IsObject(skip) && ObjPtr(q) = ObjPtr(skip)) {
            continue
        }
        if (q.name = nm) {
            return true
        }
    }
    return false
}

PresetUniqueName(name, skip := "", list := "") {
    global Presets
    if !IsObject(list) {
        list := Presets
    }
    cand := name
    n := 1
    while PresetNameTaken(cand, skip, list) {
        n += 1
        cand := name " (" n ")"
    }
    return cand
}

; Makes any preset (loaded, imported or hand-edited) safe to use: clean name, no blank / duplicate apps, numbers in range
PresetSanitize(p, idx := 1) {
    p.name := Trim(StrReplace(StrReplace(p.name, "`r", " "), "`n", " "))
    if (p.name = "") {
        p.name := "Preset " idx
    }
    if (StrLen(p.name) > 48) {
        p.name := SubStr(p.name, 1, 48)
    }
    cleaned := []
    seen := Map()
    for pa in p.paths {
        en := PresetExeName(pa)
        if (en = "" || seen.Has(StrLower(en)) || cleaned.Length >= 40) {
            continue
        }
        seen[StrLower(en)] := 1
        cleaned.Push(pa)
    }
    p.paths := cleaned
    p.enabled := !!p.enabled
    p.neverDim := !!p.neverDim
    p.fgOnly := !!p.fgOnly
    p.tbHide := !!p.tbHide
    p.timeOn := !!p.timeOn
    p.timeFrom := PresetInt(p.timeFrom, 1439)
    p.timeTo := PresetInt(p.timeTo, 1439)
    p.m1Sec := PresetInt(p.m1Sec)
    p.m1Dim := PresetInt(p.m1Dim, 100)
    p.m2Sec := PresetInt(p.m2Sec)
    p.m2Dim := PresetInt(p.m2Dim, 100)
    p.deskSec := PresetInt(p.deskSec)
}

; Name of an earlier (higher-priority) enabled preset that shares an app with p, or ""
PresetConflictName(p) {
    global Presets
    for q in Presets {
        if (ObjPtr(q) = ObjPtr(p)) {
            return ""
        }
        if !q.enabled {
            continue
        }
        for pa in p.paths {
            en := PresetExeName(pa)
            if (en != "" && PresetHasExe(q, en)) {
                return q.name
            }
        }
    }
    return ""
}

PresetIsPinned(p) {
    global presetPinned
    return IsObject(p) && IsObject(presetPinned) && ObjPtr(p) = ObjPtr(presetPinned)
}

; Ready-made starting points offered by the New button
PresetTemplates() {
    ; Ready-made presets shown in the New menu. label = what the menu shows ("Name  -  what it does");
    ; sep = draw a divider line above this entry in the menu.
    list := []

    t := NewPresetObj("Creative apps")
    t.label := "Creative apps  -  never dim"
    t.paths := ["Resolve.exe", "Adobe Premiere Pro.exe", "AfterFX.exe", "Photoshop.exe", "Illustrator.exe", "Lightroom.exe", "blender.exe", "krita.exe"]
    t.neverDim := true
    list.Push(t)

    t := NewPresetObj("Video calls")
    t.label := "Video calls  -  never dim"
    t.paths := ["Zoom.exe", "ms-teams.exe", "Teams.exe", "slack.exe", "Webex.exe"]
    t.neverDim := true
    list.Push(t)

    t := NewPresetObj("Streaming and recording")
    t.label := "Streaming and recording  -  never dim"
    t.paths := ["obs64.exe", "obs32.exe", "Streamlabs Desktop.exe"]
    t.neverDim := true
    list.Push(t)

    t := NewPresetObj("Presentations")
    t.label := "Presentations  -  never dim while in focus"
    t.paths := ["POWERPNT.EXE"]
    t.fgOnly := true
    t.neverDim := true
    list.Push(t)

    t := NewPresetObj("Reading and documents")
    t.label := "Reading and documents  -  dim slower"
    t.paths := ["AcroRd32.exe", "Acrobat.exe", "SumatraPDF.exe", "WINWORD.EXE", "ONENOTE.EXE", "Kindle.exe"]
    t.fgOnly := true
    t.m1Sec := 120
    t.m2Sec := 60
    list.Push(t)

    t := NewPresetObj("Night mode")
    t.label := "Night mode  -  dim sooner, 10 PM to 7 AM"
    t.sep := true
    t.timeOn := true
    t.timeFrom := 1320
    t.timeTo := 420
    t.m1Sec := 10
    t.m2Sec := 5
    list.Push(t)

    t := NewPresetObj("Keep screens on")
    t.label := "Keep screens on  -  manual (use Activate Now)"
    t.neverDim := true
    list.Push(t)

    return list
}

; ------------------------------------------------------------------------------
; PRESETS - matching (what the engine asks, many times a second, so it is cached)
; ------------------------------------------------------------------------------
; Exe name of the window you are working in. Our own windows (Settings, overlays) never change the answer.
GetPresetForegroundExe() {
    global presetFgExe
    try {
        hwnd := WinExist("A")
        if hwnd {
            pid := WinGetPID("ahk_id " hwnd)
            if (pid != ProcessExist()) {
                presetFgExe := WinGetProcessName("ahk_id " hwnd)
            }
        } else {
            presetFgExe := ""    ; no window has focus (lock screen, desktop switch): do not keep matching the last app
        }
    } catch {
        presetFgExe := ""
    }
    return presetFgExe
}

PresetAppRunning(p) {
    ; Schedule: outside its time window the preset never matches. With a schedule and no apps it is a pure
    ; time-of-day preset (e.g. a night profile) and matches for as long as the window is open.
    if !PresetInTimeWindow(p) {
        return false
    }
    if (p.paths.Length = 0) {
        return !!p.timeOn
    }
    fgExe := ""
    if p.fgOnly {
        fgExe := GetPresetForegroundExe()
        if (fgExe = "") {
            return false
        }
    }
    for path in p.paths {
        exeName := PresetExeName(path)
        if (exeName = "") {
            continue
        }
        if (fgExe != "") {
            if (exeName = fgExe) {
                return true
            }
        } else if ProcessExist(exeName) {
            return true
        }
    }
    return false
}

GetActivePresetIdx(force := false) {
    global Presets, presetActiveIdx, presetCacheTick, presetPinned, presetForceApply
    if (!force && (A_TickCount - presetCacheTick) < 1500) {
        return presetActiveIdx
    }
    presetCacheTick := A_TickCount
    found := 0
    ; A preset activated by hand wins over everything, until it is released, disabled or deleted
    if IsObject(presetPinned) {
        for i, p in Presets {
            if (ObjPtr(p) = ObjPtr(presetPinned)) {
                if p.enabled {
                    found := i
                }
                break
            }
        }
        if !found {
            presetPinned := ""
        }
    }
    if !found {
        for i, p in Presets {
            if (p.enabled && PresetAppRunning(p)) {
                found := i
                break
            }
        }
    }
    forceApply := IsSet(presetForceApply) && presetForceApply
    presetForceApply := false
    if (found != presetActiveIdx) {
        presetActiveIdx := found
        DebugLogEvent(found ? ("Preset active: " Presets[found].name) : "No preset active - using the normal settings")
        SetTimer(PresetApplyTaskbar, -150)
    } else if forceApply {
        SetTimer(PresetApplyTaskbar, -150)    ; the list changed under an unchanged active index: re-apply the taskbar state
    }
    return presetActiveIdx
}

GetPresetValue(key) {
    global Presets
    idx := GetActivePresetIdx()
    if (idx < 1 || idx > Presets.Length) {
        return 0
    }
    p := Presets[idx]
    return p.HasProp(key) ? p.%key% : 0
}

PresetNeverDimActive() {
    return !!GetPresetValue("neverDim")
}

GetDesktopIdleSec() {
    global Desktop_Idle_Sec
    v := GetPresetValue("deskSec")
    return (v > 0) ? v : Desktop_Idle_Sec
}

; The taskbar hides when the General-tab switch is on, or while a preset with "Hide the taskbar" is active
PresetTaskbarTarget() {
    global Taskbar_AutoHide_Enabled
    if Taskbar_AutoHide_Enabled {
        return true
    }
    return (GetPresetValue("tbHide") && !GetPresetValue("neverDim")) ? true : false
}

PresetApplyTaskbar() {
    try SyncWindowsTaskbarAutoHide(PresetTaskbarTarget())
}

; ------------------------------------------------------------------------------
; PRESETS - storage (<script>.presets.ini, written atomically with a .bak of the previous save)
; ------------------------------------------------------------------------------
ParsePresetsText(text, extras := "") {
    list := []
    cur := ""
    section := ""
    if (SubStr(text, 1, 1) = Chr(0xFEFF)) {
        text := SubStr(text, 2)
    }
    for rawLine in StrSplit(StrReplace(text, "`r", ""), "`n") {
        ln := Trim(rawLine)
        if (ln = "" || SubStr(ln, 1, 1) = ";") {
            continue
        }
        if (ln = "[Extras]") {
            section := "extras"
            continue
        }
        if (ln = "[Preset]") {
            cur := NewPresetObj("")
            list.Push(cur)
            section := "preset"
            continue
        }
        if (SubStr(ln, 1, 1) = "[") {
            section := ""
            continue
        }
        eq := InStr(ln, "=")
        if !eq {
            continue
        }
        k := Trim(SubStr(ln, 1, eq - 1))
        v := Trim(SubStr(ln, eq + 1))
        if (section = "extras") {
            if IsObject(extras) {
                extras[k] := v
            }
        } else if (section = "preset" && IsObject(cur)) {
            switch k {
                case "Name": cur.name := v
                case "Enabled": cur.enabled := (v = "1")
                case "Paths": cur.paths := (v = "") ? [] : StrSplit(v, "|", " `t")
                case "NeverDim": cur.neverDim := (v = "1")
                case "FgOnly": cur.fgOnly := (v = "1")
                case "TbHide": cur.tbHide := (v = "1")
                case "TimeOn": cur.timeOn := (v = "1")
                case "TimeFrom": cur.timeFrom := Max(0, PresetParseHHmm(v))
                case "TimeTo": cur.timeTo := Max(0, PresetParseHHmm(v))
                case "M1Sec": cur.m1Sec := PresetInt(v)
                case "M1Dim": cur.m1Dim := PresetInt(v, 100)
                case "M2Sec": cur.m2Sec := PresetInt(v)
                case "M2Dim": cur.m2Dim := PresetInt(v, 100)
                case "DeskSec": cur.deskSec := PresetInt(v)
            }
        }
    }
    return list
}

PresetToIniText(p) {
    t := "`n[Preset]`n"
    t .= "Name=" StrReplace(StrReplace(p.name, "`r", " "), "`n", " ") "`n"
    t .= "Enabled=" (p.enabled ? 1 : 0) "`n"
    t .= "Paths=" JoinArray(p.paths, "|") "`n"
    t .= "NeverDim=" (p.neverDim ? 1 : 0) "`n"
    t .= "FgOnly=" (p.fgOnly ? 1 : 0) "`n"
    t .= "TbHide=" (p.tbHide ? 1 : 0) "`n"
    t .= "TimeOn=" (p.timeOn ? 1 : 0) "`n"
    t .= "TimeFrom=" PresetFmtHHmm(p.timeFrom) "`n"
    t .= "TimeTo=" PresetFmtHHmm(p.timeTo) "`n"
    t .= "M1Sec=" p.m1Sec "`n"
    t .= "M1Dim=" p.m1Dim "`n"
    t .= "M2Sec=" p.m2Sec "`n"
    t .= "M2Dim=" p.m2Dim "`n"
    t .= "DeskSec=" p.deskSec "`n"
    return t
}

PresetsToIniText(list, withExtras := true) {
    global Taskbar_AutoHide_Enabled, LongIdle_Off_Enabled, LongIdle_Off_Min, LongIdle_Off_Monitors, Run_As_Admin
    global Browser_Dim_Enabled, Browser_Dim_Percent, Browser_Dim_Delay_Sec, Browser_Dim_VideoOnly, Browser_Dim_FallbackH, Browser_Dim_Fade_Ms
    out := ""
    if withExtras {
        out .= "[Extras]`n"
        out .= "TaskbarAutoHide=" (Taskbar_AutoHide_Enabled ? 1 : 0) "`n"
        out .= "LongIdleOff=" (LongIdle_Off_Enabled ? 1 : 0) "`n"
        out .= "LongIdleMin=" LongIdle_Off_Min "`n"
        out .= "LongIdleMonitors=" LongIdle_Off_Monitors "`n"
        out .= "RunAsAdmin=" (Run_As_Admin ? 1 : 0) "`n"
        out .= "TimeFormat12h=" (PresetUse12h() ? 1 : 0) "`n"
        out .= "BrowserDim=" (Browser_Dim_Enabled ? 1 : 0) "`n"
        out .= "BrowserDimPct=" Browser_Dim_Percent "`n"
        out .= "BrowserDimDelay=" Browser_Dim_Delay_Sec "`n"
        out .= "BrowserDimVideoOnly=" (Browser_Dim_VideoOnly ? 1 : 0) "`n"
        out .= "BrowserDimFallbackH=" Browser_Dim_FallbackH "`n"
        out .= "BrowserDimFadeMs=" (IsSet(Browser_Dim_Fade_Ms) ? Browser_Dim_Fade_Ms : 350) "`n"
    }
    for p in list {
        out .= PresetToIniText(p)
    }
    return out
}

LoadPresetsFromIni() {
    global Presets, PresetsIniPath, Taskbar_AutoHide_Enabled, LongIdle_Off_Enabled, LongIdle_Off_Min, LongIdle_Off_Monitors, Run_As_Admin
    global Browser_Dim_Enabled, Browser_Dim_Percent, Browser_Dim_Delay_Sec, Browser_Dim_VideoOnly, Browser_Dim_FallbackH, Browser_Dim_Fade_Ms
    global preservePresetBackup
    preservePresetBackup := true
    Presets := []
    ; Main file first; if it is unreadable or damaged, fall back to the backup of the previous save
    for srcPath in [PresetsIniPath, PresetsIniPath ".bak"] {
        if !FileExist(srcPath) {
            continue
        }
        text := ""
        try {
            text := FileRead(srcPath, "UTF-8")
        } catch {
            continue
        }
        if (Trim(text) = "") {
            continue
        }
        extras := Map()
        list := ParsePresetsText(text, extras)
        if (list.Length = 0 && extras.Count = 0) {
            continue
        }
        if extras.Has("TaskbarAutoHide") {
            Taskbar_AutoHide_Enabled := (extras["TaskbarAutoHide"] = "1")
        }
        if extras.Has("LongIdleOff") {
            LongIdle_Off_Enabled := (extras["LongIdleOff"] = "1")
        }
        if extras.Has("LongIdleMin") {
            LongIdle_Off_Min := Max(1, PresetInt(extras["LongIdleMin"], 1440))
        }
        if extras.Has("LongIdleMonitors") {
            LongIdle_Off_Monitors := (Trim(extras["LongIdleMonitors"]) = "") ? "all" : Trim(extras["LongIdleMonitors"])
        }
        if extras.Has("RunAsAdmin") {
            Run_As_Admin := (extras["RunAsAdmin"] = "1")
        }
                if extras.Has("TimeFormat12h") {
            PresetUse12h(extras["TimeFormat12h"] = "1")
        }
        if extras.Has("BrowserDim") {
            Browser_Dim_Enabled := (extras["BrowserDim"] = "1")
        }
        if extras.Has("BrowserDimPct") {
            Browser_Dim_Percent := PresetInt(extras["BrowserDimPct"], 100)
        }
        if extras.Has("BrowserDimDelay") {
            Browser_Dim_Delay_Sec := Max(0, PresetInt(extras["BrowserDimDelay"], 3600))
        }
        if extras.Has("BrowserDimVideoOnly") {
            Browser_Dim_VideoOnly := (extras["BrowserDimVideoOnly"] = "1")
        }
        if extras.Has("BrowserDimFallbackH") {
            Browser_Dim_FallbackH := Max(20, PresetInt(extras["BrowserDimFallbackH"], 400))
        }
        if extras.Has("BrowserDimFadeMs") {
            Browser_Dim_Fade_Ms := IsInteger(Trim(extras["BrowserDimFadeMs"])) ? PresetInt(extras["BrowserDimFadeMs"], 2000) : 350
        }
        for i, p in list {
            if (Presets.Length >= PresetMax()) {
                break
            }
            PresetSanitize(p, i)
            p.name := PresetUniqueName(p.name)
            Presets.Push(p)
        }
        preservePresetBackup := srcPath != PresetsIniPath
        if preservePresetBackup {
            DebugLogEvent("Presets file was unreadable - restored from the backup copy")
        }
        return
    }
}

PresetNotifySaveFailure() {
    static lastTick := 0
    if (lastTick && (A_TickCount - lastTick) < 60000) {
        return
    }
    lastTick := A_TickCount
    try TrayTip("Your presets could not be saved. Check that the config folder is writable and the disk is not full.", "OLED Engine - Presets", 2)
}

QueuePresetSave() {
    global presetSavePending
    presetSavePending := true
    SetTimer(SavePresetsToIni, -500)
}

SavePresetsToIni() {
    global Presets, PresetsIniPath, preservePresetBackup, presetSavePending
    SetTimer(SavePresetsToIni, 0)
    if (PresetsIniPath = "") {
        return false
    }
    out := PresetsToIniText(Presets, true)
    tmp := PresetsIniPath ".tmp"
    try {
        if FileExist(tmp) {
            FileDelete(tmp)
        }
        f := FileOpen(tmp, "w", "UTF-8")
        f.Write(out)
        f.Close()
        if (FileGetSize(tmp) < 1) {
            throw Error("The temporary presets file came out empty")
        }
        ; After fallback the .bak is the only known good copy.
        if (IsSet(preservePresetBackup) && !preservePresetBackup && FileExist(PresetsIniPath)) {
            try FileCopy(PresetsIniPath, PresetsIniPath ".bak", 1)
        }
        FileMove(tmp, PresetsIniPath, 1)
        preservePresetBackup := false
        presetSavePending := false
        return true
    } catch as err {
        DebugLogEvent("Saving presets failed: " err.Message)
        PresetNotifySaveFailure()
        return false
    }
}

; ------------------------------------------------------------------------------
; PRESETS - one-line description of what a preset does (shown on the tab)
; ------------------------------------------------------------------------------
PresetSummaryText(p) {
    if !p.enabled {
        return "This preset is switched off, so it never turns on."
    }
    dot := "  " Chr(0xB7) "  "
    n := p.paths.Length
    win := p.timeOn ? (PresetShowTime(p.timeFrom) " " Chr(0x2013) " " PresetShowTime(p.timeTo)) : ""

    ; line 1: when it turns on
    if (n = 0) {
        when := p.timeOn ? ("Turns on every day, " win) : "Turns on only with Activate Now"
    } else {
        what := (n = 1) ? PresetExeName(p.paths[1]) : ("any of " n " apps")
        when := "Turns on while " what (n = 1 ? " is " : " is ") (p.fgOnly ? "in focus" : "running")
        if p.timeOn {
            when .= dot win
        }
    }

    ; line 2: what it does
    if p.neverDim {
        does := "Nothing dims, blacks out or hides"
    } else {
        ov := []
        if (p.m1Dim > 0 || p.m1Sec > 0) {
            ov.Push("Monitor 1 dims" (p.m1Dim > 0 ? " to " p.m1Dim "%" : "") (p.m1Sec > 0 ? " after " p.m1Sec " s" : ""))
        }
        if (p.m2Dim > 0 || p.m2Sec > 0) {
            ov.Push("Monitors 2+ dim" (p.m2Dim > 0 ? " to " p.m2Dim "%" : "") (p.m2Sec > 0 ? " after " p.m2Sec " s" : ""))
        }
        if (p.deskSec > 0) {
            ov.Push("Icons hide after " p.deskSec " s")
        }
        if p.tbHide {
            ov.Push("Taskbar hidden")
        }
        does := ov.Length ? JoinArray(ov, dot) : "Uses your normal settings"
    }
    out := when "`n" does

    cf := PresetConflictName(p)
    if (cf != "") {
        out .= "`nShares an app with '" cf "' (higher in the list), which wins"
    }
    return out
}

; ------------------------------------------------------------------------------
; PRESETS - "pick from running programs" window (returns an array of .exe names, empty if cancelled)
; ------------------------------------------------------------------------------
PresetPickRunningApps(owner, dark, p) {
    result := []
    seen := Map()
    ownPid := ProcessExist()
    for hwnd in WinGetList() {
        exe := ""
        title := ""
        try {
            if (DllCall("IsWindowVisible", "Ptr", hwnd, "Int") && !(WinGetExStyle("ahk_id " hwnd) & 0x80)) {
                title := WinGetTitle("ahk_id " hwnd)
                if (WinGetPID("ahk_id " hwnd) != ownPid) {
                    exe := WinGetProcessName("ahk_id " hwnd)
                }
            }
        }
        if (exe = "" || title = "" || title = "Program Manager" || seen.Has(StrLower(exe)) || PresetHasExe(p, exe)) {
            continue
        }
        seen[StrLower(exe)] := Map("exe", exe, "title", title)
    }
    if (seen.Count = 0) {
        owner.Opt("+OwnDialogs")
        MsgBox("No other open programs were found (or they are already in this preset).`n`nOpen the program first, or use 'Type an .exe name'.", "Add a running program", "Iconi")
        return result
    }
    lst := ""
    for k in seen {
        lst .= k "`n"
    }
    order := StrSplit(Sort(RTrim(lst, "`n")), "`n")

    pg := Gui("+Owner" owner.Hwnd " +ToolWindow", "Add a running program")
    ApplyGuiTheme(pg, dark)
    pg.MarginX := 14
    pg.MarginY := 12
    pg.AddText("w500", "Pick one or more programs (hold Ctrl or Shift to select several).")
    lv := pg.AddListView("w500 r14", ["Program", "Window title"])
    for key in order {
        it := seen[key]
        lv.Add(, it["exe"], it["title"])
    }
    lv.ModifyCol(1, 190)
    lv.ModifyCol(2, 290)
    StyleControlTheme(lv, dark)
    btnOk := pg.AddButton("xm y+12 w150 h28 Default", "Add Selected")
    btnCancel := pg.AddButton("x+8 yp w100 h28", "Cancel")
    StyleControlTheme(btnOk, dark)
    StyleControlTheme(btnCancel, dark)

    DoOk(*) {
        local rowNo := 0
        local chosen := []
        while (rowNo := lv.GetNext(rowNo)) {
            chosen.Push(lv.GetText(rowNo, 1))
        }
        if (chosen.Length = 0) {
            return
        }
        for nm in chosen {
            result.Push(nm)
        }
        pg.Destroy()
    }
    DoCancel(*) {
        pg.Destroy()
    }
    btnOk.OnEvent("Click", DoOk)
    btnCancel.OnEvent("Click", DoCancel)
    lv.OnEvent("DoubleClick", DoOk)
    pg.OnEvent("Close", DoCancel)
    pg.OnEvent("Escape", DoCancel)

    try {
        owner.Opt("+Disabled")
        pg.Show()
        WinWaitClose("ahk_id " pg.Hwnd)
    } finally {
        owner.Opt("-Disabled")
        try WinActivate("ahk_id " owner.Hwnd)
    }
    return result
}

; GUI -> logic: Presets tab. Logic: Presets.ahk
; ------------------------------------------------------------------------------
; PRESETS TAB
; ------------------------------------------------------------------------------
BuildPresetsTab(g, dark, tabIdx := 0) {
    global Presets, SettingsLayout, SettingsTabsCtrl
    lay := SettingsLayout
    state := Map("busy", false, "sel", 0)
    gHwnd := g.Hwnd
    arrow := Chr(0x25BE)

    ; ---- top row: preset picker + list actions ----
    tbW := 76
    moreX := lay.ir - tbW
    delX := moreX - 6 - tbW
    dupX := delX - 6 - tbW
    newX := dupX - 6 - tbW
    lblPreset := g.AddText("x28 y49 w60 +0x100", "Preset")
    ddl := g.AddDropDownList("x92 y45 w" (newX - 8 - 92))
    btnNew := g.AddButton("x" newX " y44 w" tbW " h26", "New " arrow)
    btnDup := g.AddButton("x" dupX " y44 w" tbW " h26", "Duplicate")
    btnDel := g.AddButton("x" delX " y44 w" tbW " h26", "Delete")
    btnMore := g.AddButton("x" moreX " y44 w" tbW " h26", "More " arrow)
    txtActive := g.AddText("x28 y76 w" (lay.bw - 6) " h20 +0x100", "")

    ; ---- card 1: name ----
    AddSectionBox(g, lay.bx, 100, lay.bw, 58, "Preset", dark)
    lblName := g.AddText("x42 y128 w50 +0x100", "Name")
    edtName := g.AddEdit("x96 y124 w" (lay.ir - 110 - 10 - 96) " -Multi Limit48")
    chkOn := g.AddCheckbox("x" (lay.ir - 110) " y124 h23 w110", "Enabled")

    ; ---- card 2: when it turns on ----
    AddSectionBox(g, lay.bx, 166, lay.bw, 176, "Turns on when", dark)
    lbApps := g.AddListBox("x42 y194 w" (lay.ir - 120 - 10 - 42) " r4")
    btnAdd := g.AddButton("x" (lay.ir - 120) " y194 w120 h28", "Add App " arrow)
    btnRem := g.AddButton("x" (lay.ir - 120) " y228 w120 h28", "Remove")
    chkFg := g.AddCheckbox("x42 y282 w" lay.iw, "Only while the app is in focus (not just open)")
    chkTime := g.AddCheckbox("x42 y306 h23 w170", "Only between")
    edtTimeFrom := g.AddEdit("x216 y306 w84 -Multi Limit8 Center")
    lblTimeAnd := g.AddText("x308 y310 w30 +0x100 Center", "and")
    edtTimeTo := g.AddEdit("x344 y306 w84 -Multi Limit8 Center")
    ddlTimeFmt := g.AddDropDownList("x" (lay.ir - 96) " y306 w96", ["24-hour", "12-hour"])

    ; ---- card 3: what it does ----
    AddSectionBox(g, lay.bx, 350, lay.bw, 176, "While it's on", dark)
    chkNever := g.AddCheckbox("x42 y376 w" lay.iw, "Never dim or hide anything")
    lblCaption := g.AddText("x42 y408 w" (lay.iw - 150) " +0x100", "Or fine-tune  (0 = use my normal setting)")
    btnReset := g.AddButton("x" (lay.ir - 140) " y403 w140 h26", "Reset to normal")
    lblM1S := g.AddText("x42 y440 w" lay.lblW " +0x100", "Monitor 1 delay (s)")
    edtM1S := g.AddEdit("x" lay.e1 " y436 w56 Number Limit4")
    lblM1D := g.AddText("x" lay.c2x " y440 w" lay.lblW " +0x100", "Monitor 1 dim %")
    edtM1D := g.AddEdit("x" (lay.ir - 56) " y436 w56 Number Limit3")
    lblM2S := g.AddText("x42 y470 w" lay.lblW " +0x100", "Monitors 2+ delay (s)")
    edtM2S := g.AddEdit("x" lay.e1 " y466 w56 Number Limit4")
    lblM2D := g.AddText("x" lay.c2x " y470 w" lay.lblW " +0x100", "Monitors 2+ dim %")
    edtM2D := g.AddEdit("x" (lay.ir - 56) " y466 w56 Number Limit3")
    lblDesk := g.AddText("x42 y500 w" lay.lblW " +0x100", "Desktop icons idle (s)")
    edtDesk := g.AddEdit("x" lay.e1 " y496 w56 Number Limit4")
    chkTbHide := g.AddCheckbox("x" lay.c2x " y496 h23 w" lay.colW, "Hide the taskbar")

    ; ---- summary + actions ----
    txtSum := g.AddText("x42 y536 w" lay.iw " h44", "")
    btnW3 := Floor((lay.iw - 12) / 3)
    btnUp := g.AddButton("x42 y582 w" btnW3 " h30", "Move Up")
    btnDn := g.AddButton("x" (42 + btnW3 + 6) " y582 w" btnW3 " h30", "Move Down")
    btnPin := g.AddButton("x" (42 + 2 * (btnW3 + 6)) " y582 w" btnW3 " h30", "Activate Now")

    ruleCtrls := [lbApps, btnAdd, btnRem, chkFg, chkNever, chkTime]
    timeCtrls := [edtTimeFrom, lblTimeAnd, edtTimeTo, ddlTimeFmt]
    overrideCtrls := [lblM1S, edtM1S, lblM1D, edtM1D, lblM2S, edtM2S, lblM2D, edtM2D, lblDesk, edtDesk, chkTbHide, btnReset]
    allCtrls := [lblPreset, ddl, btnNew, btnDup, btnDel, btnMore, lblName, edtName, chkOn, lbApps, btnAdd, btnRem, chkFg, chkNever, chkTime, edtTimeFrom, lblTimeAnd, edtTimeTo, ddlTimeFmt
        , lblM1S, edtM1S, lblM1D, edtM1D, lblM2S, edtM2S, lblM2D, edtM2D, lblDesk, edtDesk, chkTbHide, btnUp, btnDn, btnPin, btnReset
]
    for ctlItem in allCtrls {
        StyleControlTheme(ctlItem, dark)
    }
    for ctlItem in [txtActive, txtSum, lblCaption] {
        StyleControlTheme(ctlItem, dark, true)
    }

    RegisterTip(ddl, "Presets are checked from the top of this list down; the first enabled one that matches is used. Reorder them with Move Up / Move Down.")
    RegisterTip(btnNew, "Start from a ready-made preset (creative apps, meetings, streaming, presentations, reading) or a blank one.")
    RegisterTip(btnMore, "Export your presets to a file, import presets from one, or open the presets file.")
    RegisterTip(lbApps, "The preset is active while any of these programs is running (or focused, if that box is ticked). Matching is by .exe file name.")
    RegisterTip(btnAdd, "Browse for a program, pick one that is open right now, or type its .exe name.")
    RegisterTip(chkFg, "On: the preset only applies while one of these programs is the window you are working in. Off: it applies whenever one of them is running, even in the background.")
    RegisterTip(chkTime, "Limits the preset to a time of day, every day. It can cross midnight (10 PM to 7 AM). With apps listed: those apps, only inside the window. With no apps listed: a night / day profile that needs no app.")
    RegisterTip(edtTimeFrom, "Start time. Type it either way: 22:00, 2200, 10pm or 10:00 PM.")
    RegisterTip(ddlTimeFmt, "How times are shown: 24-hour (22:00) or 12-hour (10:00 PM). Applies to every preset; you can type times either way.")
    RegisterTip(edtTimeTo, "End time (same formats). The same time as the start means all day.")
    RegisterTip(chkNever, "While this preset is active nothing dims or blacks out, and the cursor, icons and taskbar are left alone.")
    RegisterTip(edtM1S, "Idle delay for Monitor 1 in every situation except a paused video. 0 = use the normal delays.")
    RegisterTip(edtM1D, "Dim level for Monitor 1 while this preset is active (100 = full blackout). 0 = use the normal level.")
    RegisterTip(edtM2S, "Idle delay for Monitors 2 and up. 0 = use the normal delays.")
    RegisterTip(edtM2D, "Dim level for Monitors 2 and up (100 = full blackout). 0 = use the normal level.")
    RegisterTip(edtDesk, "Seconds of idle time before the cursor is hidden and desktop icons fade. 0 = use the normal delay.")
    RegisterTip(chkTbHide, "Turns on Windows' taskbar auto-hide while this preset is active, then puts it back as it was. Ignored by 'Never dim' presets.")
    RegisterTip(btnPin, "Switches this preset on right now, whatever is running. It stays on until you release it, disable the preset or restart OLED Engine.")
    RegisterTip(btnReset, "Sets every number below back to 0 (use your normal settings).")

    ; ---- helpers (nested functions: every variable they assign is declared local on purpose) ----
    SelPreset() {
        local ix := state["sel"]
        return (ix >= 1 && ix <= Presets.Length) ? Presets[ix] : ""
    }

    SyncPresetGreyStates() {
        local sp := SelPreset()
        local hasSel := IsObject(sp)
        local presetOn := hasSel && !!chkOn.Value
        local neverOn := presetOn && !!chkNever.Value
        SetControlsEnabled([btnDup, btnDel, lblName, edtName, chkOn], hasSel)
        SetControlsEnabled(ruleCtrls, presetOn)
        SetControlsEnabled(overrideCtrls, presetOn && !neverOn)
        SetControlsEnabled(timeCtrls, presetOn && !!chkTime.Value)
        SetControlsEnabled([btnUp], hasSel && state["sel"] > 1)
        SetControlsEnabled([btnDn], hasSel && state["sel"] < Presets.Length)
        SetControlsEnabled([btnPin], presetOn)
    }

    RefreshActiveText() {
        local ai := GetActivePresetIdx(true)
        local msg := "Active right now: none (normal settings)"
        local sp := SelPreset()
        if (ai >= 1 && ai <= Presets.Length) {
            msg := "Active right now: " Presets[ai].name (PresetIsPinned(Presets[ai]) ? "  (activated by hand)" : "")
        } else if IsObject(sp) {
            ; Explain why the selected preset is not active, so the line never looks stuck
            if !sp.enabled {
                msg .= "  -  '" sp.name "' is switched off"
            } else if (sp.timeOn && !PresetInTimeWindow(sp)) {
                msg .= "  -  '" sp.name "' is outside its time window (" PresetShowTime(sp.timeFrom) " to " PresetShowTime(sp.timeTo) ")"
            } else if (sp.paths.Length = 0 && !sp.timeOn) {
                msg .= "  -  '" sp.name "' has no apps yet (add one or use Activate Now)"
            } else {
                msg .= "  -  waiting for one of its apps " (sp.fgOnly ? "to be focused" : "to start")
            }
        }
        if (txtActive.Text != msg) {
            txtActive.Text := msg
        }
        local pinTxt := PresetIsPinned(sp) ? "Stop Activating" : "Activate Now"
        if (btnPin.Text != pinTxt) {
            btnPin.Text := pinTxt
        }
    }

    RefreshSummary() {
        local sp := SelPreset()
        txtSum.Text := IsObject(sp) ? PresetSummaryText(sp) : "No presets yet. Click New to start from a ready-made preset, or add a blank one."
    }

    FillAppList() {
        local sp := SelPreset()
        local names := []
        local nm := ""
        lbApps.Delete()
        if (IsObject(sp) && sp.paths.Length > 0) {
            for nm in sp.paths {
                names.Push(PresetExeName(nm))
            }
            lbApps.Add(names)
        }
    }

    LoadSel() {
        local sp
        state["busy"] := true
        try {
            state["sel"] := (Presets.Length > 0) ? ddl.Value : 0
            sp := SelPreset()
            if IsObject(sp) {
                edtName.Value := sp.name
                chkOn.Value := sp.enabled ? 1 : 0
                chkFg.Value := sp.fgOnly ? 1 : 0
                chkNever.Value := sp.neverDim ? 1 : 0
                chkTbHide.Value := sp.tbHide ? 1 : 0
                chkTime.Value := sp.timeOn ? 1 : 0
                ddlTimeFmt.Value := PresetUse12h() ? 2 : 1
                edtTimeFrom.Value := PresetShowTime(sp.timeFrom)
                edtTimeTo.Value := PresetShowTime(sp.timeTo)
                edtM1S.Value := sp.m1Sec
                edtM1D.Value := sp.m1Dim
                edtM2S.Value := sp.m2Sec
                edtM2D.Value := sp.m2Dim
                edtDesk.Value := sp.deskSec
            } else {
                edtName.Value := ""
                chkOn.Value := 0
                chkFg.Value := 0
                chkNever.Value := 0
                chkTbHide.Value := 0
                chkTime.Value := 0
                edtTimeFrom.Value := ""
                edtTimeTo.Value := ""
                edtM1S.Value := ""
                edtM1D.Value := ""
                edtM2S.Value := ""
                edtM2D.Value := ""
                edtDesk.Value := ""
            }
            FillAppList()
        } finally {
            state["busy"] := false
        }
        SyncPresetGreyStates()
        RefreshActiveText()
        RefreshSummary()
    }

    RebuildDdl(pick) {
        local names := []
        local pn
        ddl.Delete()
        for pn in Presets {
            names.Push(pn.name != "" ? pn.name : "(unnamed)")
        }
        if (names.Length > 0) {
            ddl.Add(names)
            ddl.Choose(Max(1, Min(names.Length, pick)))
        }
    }

    FillDdl(pick) {
        RebuildDdl(pick)
        LoadSel()
    }

    SaveSoon() {
        InvalidatePresetCache()
        QueuePresetSave()
    }

    OnTimeFormat(*) {
        PresetUse12h(ddlTimeFmt.Value = 2)
        NormalizeTimes()
        RefreshActiveText()
        RefreshSummary()
        SaveSoon()
    }

    NormalizeTimes(*) {
        local sp := SelPreset()
        if !IsObject(sp) {
            return
        }
        state["busy"] := true
        try {
            edtTimeFrom.Value := PresetShowTime(sp.timeFrom)
            edtTimeTo.Value := PresetShowTime(sp.timeTo)
        } finally {
            state["busy"] := false
        }
    }

    ReadEditors(*) {
        local pe
        if (state["busy"]) {
            return
        }
        pe := SelPreset()
        if !IsObject(pe) {
            return
        }
        pe.name := Trim(edtName.Value)
        pe.enabled := !!chkOn.Value
        pe.fgOnly := !!chkFg.Value
        pe.neverDim := !!chkNever.Value
        pe.tbHide := !!chkTbHide.Value
        pe.timeOn := !!chkTime.Value
        local tf := PresetParseHHmm(edtTimeFrom.Value)
        local tt := PresetParseHHmm(edtTimeTo.Value)
        if (tf >= 0) {
            pe.timeFrom := tf    ; half-typed text ("2", "22:") is ignored until it is a valid time
        }
        if (tt >= 0) {
            pe.timeTo := tt
        }
        pe.m1Sec := PresetInt(edtM1S.Value)
        pe.m1Dim := PresetInt(edtM1D.Value, 100)
        pe.m2Sec := PresetInt(edtM2S.Value)
        pe.m2Dim := PresetInt(edtM2D.Value, 100)
        pe.deskSec := PresetInt(edtDesk.Value)
        SyncPresetGreyStates()
        SaveSoon()
        RefreshActiveText()
        RefreshSummary()
    }

    ; When a box loses focus, show what was really stored (blank -> 0, 5000 -> 3600, name made unique)
    NormalizeNumbers(*) {
        local sp := SelPreset()
        if !IsObject(sp) {
            return
        }
        state["busy"] := true
        edtM1S.Value := sp.m1Sec
        edtM1D.Value := sp.m1Dim
        edtM2S.Value := sp.m2Sec
        edtM2D.Value := sp.m2Dim
        edtDesk.Value := sp.deskSec
        state["busy"] := false
    }

    FinalizeName(*) {
        local sp := SelPreset()
        local nm
        if !IsObject(sp) {
            return
        }
        nm := Trim(edtName.Value)
        if (nm = "") {
            nm := "Preset " state["sel"]
        }
        nm := PresetUniqueName(nm, sp)
        if (nm != sp.name || nm != edtName.Value) {
            sp.name := nm
            state["busy"] := true
            edtName.Value := nm
            state["busy"] := false
            QueuePresetSave()
        }
        RebuildDdl(state["sel"])
        RefreshSummary()
    }

    AddNewPreset(tplObj) {
        local np
        if (Presets.Length >= PresetMax()) {
            g.Opt("+OwnDialogs")
            MsgBox("You can have up to " PresetMax() " presets. Delete one you no longer need first.", "Presets", "Icon!")
            return
        }
        np := ClonePresetObj(tplObj)
        PresetSanitize(np, Presets.Length + 1)
        np.name := PresetUniqueName(np.name = "" ? ("Preset " (Presets.Length + 1)) : np.name)
        Presets.Push(np)
        SaveSoon()
        FillDdl(Presets.Length)
        try edtName.Focus()
    }

    MakeTemplateAdder(tplObj) {
        return (*) => AddNewPreset(tplObj)
    }

    OnNew(*) {
        local m := Menu()
        local tpl
        m.Add("Blank preset", (*) => AddNewPreset(NewPresetObj("Preset " (Presets.Length + 1))))
        m.Add()
        for tpl in PresetTemplates() {
            if tpl.HasProp("sep") {
                m.Add()
            }
            m.Add(tpl.label, MakeTemplateAdder(tpl))
        }
        m.Show()
    }

    OnDuplicate(*) {
        local sp := SelPreset()
        local cp
        if !IsObject(sp) {
            return
        }
        if (Presets.Length >= PresetMax()) {
            g.Opt("+OwnDialogs")
            MsgBox("You can have up to " PresetMax() " presets. Delete one you no longer need first.", "Presets", "Icon!")
            return
        }
        cp := ClonePresetObj(sp)
        cp.name := PresetUniqueName(sp.name " (copy)")
        Presets.InsertAt(state["sel"] + 1, cp)
        SaveSoon()
        FillDdl(state["sel"] + 1)
    }

    OnDelete(*) {
        global presetPinned
        local ix := state["sel"]
        local sp := SelPreset()
        local ans
        if !IsObject(sp) {
            return
        }
        g.Opt("+OwnDialogs")
        ans := MsgBox("Delete the preset '" sp.name "'?`n`nThis cannot be undone.", "Delete preset", "YesNo Icon! Default2")
        if (ans != "Yes") {
            return
        }
        if PresetIsPinned(sp) {
            presetPinned := ""
            InvalidatePresetCache()
        }
        Presets.RemoveAt(ix)
        SaveSoon()
        FillDdl(Min(ix, Presets.Length))
    }

    MovePreset(dir) {
        local ix := state["sel"]
        local sp := SelPreset()
        local target := ix + dir
        if (!IsObject(sp) || target < 1 || target > Presets.Length) {
            return
        }
        Presets.RemoveAt(ix)
        Presets.InsertAt(target, sp)
        SaveSoon()
        FillDdl(target)
    }

    OnPin(*) {
        global presetPinned
        local sp := SelPreset()
        if (!IsObject(sp) || !sp.enabled) {
            return
        }
        presetPinned := PresetIsPinned(sp) ? "" : sp
        InvalidatePresetCache()
        RefreshActiveText()
    }

    OnResetOverrides(*) {
        local sp := SelPreset()
        if !IsObject(sp) {
            return
        }
        sp.m1Sec := 0
        sp.m1Dim := 0
        sp.m2Sec := 0
        sp.m2Dim := 0
        sp.deskSec := 0
        sp.tbHide := false
        state["busy"] := true
        chkTbHide.Value := 0
        state["busy"] := false
        NormalizeNumbers()
        SaveSoon()
        RefreshActiveText()
        RefreshSummary()
    }

    ; ---- apps ----
    AddExeNames(names) {
        local sp := SelPreset()
        local nm, ex
        local added := 0
        local dups := 0
        local bad := []
        if !IsObject(sp) {
            return
        }
        for nm in names {
            ex := PresetNormalizeExe(nm)
            if (ex = "") {
                if (Trim(nm) != "") {
                    bad.Push(Trim(nm))
                }
                continue
            }
            if PresetHasExe(sp, ex) {
                dups += 1
                continue
            }
            if (sp.paths.Length >= 40) {
                break
            }
            sp.paths.Push(ex)
            added += 1
        }
        FillAppList()
        SaveSoon()
        RefreshSummary()
        RefreshActiveText()
        if (bad.Length > 0) {
            g.Opt("+OwnDialogs")
            MsgBox("These don't look like program names and were skipped:`n`n" JoinArray(bad, "`n"), "Add App", "Icon!")
        }
    }

    OnAddBrowse(*) {
        local picked
        if !IsObject(SelPreset()) {
            return
        }
        g.Opt("+OwnDialogs")
        picked := FileSelect(3, , "Pick the app's .exe", "Programs (*.exe)")
        if (picked != "") {
            AddExeNames([PresetExeName(picked)])
        }
    }

    OnAddRunning(*) {
        local sp := SelPreset()
        local picked
        if !IsObject(sp) {
            return
        }
        picked := PresetPickRunningApps(g, dark, sp)
        if (picked.Length > 0) {
            AddExeNames(picked)
        }
    }

    OnAddByName(*) {
        local ib
        if !IsObject(SelPreset()) {
            return
        }
        g.Opt("+OwnDialogs")
        ib := InputBox("Type the program's .exe file name, for example  Code.exe  or  vlc.exe`nSeparate several names with commas.", "Add by .exe name", "w400 h150")
        if (ib.Result != "OK") {
            return
        }
        AddExeNames(StrSplit(ib.Value, [",", ";", "|", "`n"], " `t`r"))
    }

    OnAddMenu(*) {
        local m := Menu()
        m.Add("Browse for a program (.exe)...", (*) => OnAddBrowse())
        m.Add("Pick from running programs...", (*) => OnAddRunning())
        m.Add("Type an .exe name...", (*) => OnAddByName())
        m.Show()
    }

    OnRemoveApp(*) {
        local sp := SelPreset()
        local row := lbApps.Value
        if (!IsObject(sp) || row < 1 || row > sp.paths.Length) {
            return
        }
        sp.paths.RemoveAt(row)
        FillAppList()
        if (sp.paths.Length > 0) {
            lbApps.Choose(Min(row, sp.paths.Length))
        }
        SaveSoon()
        RefreshSummary()
        RefreshActiveText()
    }

    ; ---- export / import ----
    OnExport(*) {
        local dest, f
        if (Presets.Length = 0) {
            g.Opt("+OwnDialogs")
            MsgBox("There are no presets to export yet.", "Export presets", "Iconi")
            return
        }
        g.Opt("+OwnDialogs")
        dest := FileSelect("S16", A_Desktop "\OLED Engine presets.ini", "Export presets", "Preset files (*.ini)")
        if (dest = "") {
            return
        }
        if !RegExMatch(dest, "i)\.ini$") {
            dest .= ".ini"
        }
        try {
            f := FileOpen(dest, "w", "UTF-8")
            f.Write(PresetsToIniText(Presets, false))
            f.Close()
            MsgBox("Exported " Presets.Length " preset(s) to:`n" dest, "Export presets", "Iconi")
        } catch as err {
            MsgBox("That file could not be written:`n" err.Message, "Export presets", "Icon!")
        }
    }

    OnImport(*) {
        local picked, text, list, ip, added
        g.Opt("+OwnDialogs")
        picked := FileSelect(1, A_Desktop, "Import presets", "Preset files (*.ini)")
        if (picked = "") {
            return
        }
        text := ""
        try {
            text := FileRead(picked, "UTF-8")
        } catch as err {
            MsgBox("That file could not be read:`n" err.Message, "Import presets", "Icon!")
            return
        }
        list := ParsePresetsText(text)
        if (list.Length = 0) {
            MsgBox("No presets were found in that file.", "Import presets", "Icon!")
            return
        }
        added := 0
        for ip in list {
            if (Presets.Length >= PresetMax()) {
                break
            }
            PresetSanitize(ip, Presets.Length + 1)
            ip.name := PresetUniqueName(ip.name)
            Presets.Push(ip)
            added += 1
        }
        SaveSoon()
        FillDdl(Max(1, Presets.Length - added + 1))
        MsgBox("Imported " added " preset(s)." (added < list.Length ? "`n`nThe limit of " PresetMax() " presets was reached, so the rest were skipped." : ""), "Import presets", "Iconi")
    }

    OnShowFile(*) {
        global PresetsIniPath
        try {
            if FileExist(PresetsIniPath) {
                RunAsDesktopUser(A_WinDir "\explorer.exe", '/select,"' PresetsIniPath '"')
            } else {
                RunAsDesktopUser(A_WinDir "\explorer.exe", '"' A_ScriptDir '"')
            }
        }
    }

    OnMore(*) {
        local m := Menu()
        m.Add("Export presets to a file...", (*) => OnExport())
        m.Add("Import presets from a file...", (*) => OnImport())
        m.Add()
        m.Add("Show the presets file", (*) => OnShowFile())
        m.Show()
    }

    ; Keeps the "Active right now" line live while this tab is on screen.
    ; A hiccup in one tick is ignored; the timer only stops when the Settings window is really gone.
    LiveTick() {
        local live := false
        try {
            if !DllCall("IsWindow", "Ptr", gHwnd, "Int") {
                SetTimer(LiveTick, 0)
                return
            }
            if (tabIdx > 0 && IsObject(SettingsTabsCtrl)) {
                live := (SettingsTabsCtrl.Value = tabIdx)
            } else {
                live := DllCall("IsWindowVisible", "Ptr", txtActive.Hwnd, "Int")
            }
            if (live && !state["busy"] && DllCall("IsWindowVisible", "Ptr", gHwnd, "Int")) {
                RefreshActiveText()
            }
        }
    }

    ddl.OnEvent("Change", (*) => LoadSel())
    btnNew.OnEvent("Click", OnNew)
    btnDup.OnEvent("Click", OnDuplicate)
    btnDel.OnEvent("Click", OnDelete)
    btnMore.OnEvent("Click", OnMore)
    btnAdd.OnEvent("Click", OnAddMenu)
    btnRem.OnEvent("Click", OnRemoveApp)
    btnUp.OnEvent("Click", (*) => MovePreset(-1))
    btnDn.OnEvent("Click", (*) => MovePreset(1))
    btnPin.OnEvent("Click", OnPin)
    btnReset.OnEvent("Click", OnResetOverrides)
    for ctlItem in [edtName, edtM1S, edtM1D, edtM2S, edtM2D, edtDesk, edtTimeFrom, edtTimeTo] {
        ctlItem.OnEvent("Change", ReadEditors)
    }
    for ctlItem in [chkOn, chkFg, chkNever, chkTbHide, chkTime] {
        ctlItem.OnEvent("Click", ReadEditors)
    }
    for ctlItem in [edtM1S, edtM1D, edtM2S, edtM2D, edtDesk] {
        ctlItem.OnEvent("LoseFocus", NormalizeNumbers)
    }
    for ctlItem in [edtTimeFrom, edtTimeTo] {
        ctlItem.OnEvent("LoseFocus", NormalizeTimes)    ; snap the box back to the saved HH:mm
    }
    ddlTimeFmt.OnEvent("Change", OnTimeFormat)
    edtName.OnEvent("LoseFocus", FinalizeName)

    FillDdl(1)
    SetTimer(LiveTick, 1000)
}

; ---- moved here from OLED_Engine.ahk (tray UI) ----
RefreshTrayPresetsMenu() {
    global TrayPresetsMenu, Presets, presetPinned
    TrayPresetsMenu.Delete()

    if (!IsObject(Presets) || Presets.Length = 0) {
        TrayPresetsMenu.Add("No presets yet (create them in Settings)", (*) => OpenSettingsGui())
        TrayPresetsMenu.Disable("No presets yet (create them in Settings)")
        return
    }

    activeIdx := 0
    try activeIdx := GetActivePresetIdx(true)

    autoLbl := "Automatic (follow running apps)"
    TrayPresetsMenu.Add(autoLbl, TrayPresetAutomatic)
    if !IsObject(presetPinned) {
        TrayPresetsMenu.Check(autoLbl)
    }
    TrayPresetsMenu.Add()

    for i, p in Presets {
        lbl := StrReplace(p.name, "&", "&&")
        if (lbl = "") {
            lbl := "Preset " i
        }
        TrayPresetsMenu.Add(lbl, TrayPresetPick.Bind(p))
        if (i = activeIdx) {
            TrayPresetsMenu.Check(lbl)
        }
        if !p.enabled {
            TrayPresetsMenu.Disable(lbl)
        }
    }
}

TrayPresetPick(p, *) {
    global presetPinned
    if (!IsObject(p) || !p.enabled) {
        return
    }
    ; Same as the Pin button in Settings: picking a preset switches to it, picking the active manual one releases it
    presetPinned := PresetIsPinned(p) ? "" : p
    InvalidatePresetCache()
    GetActivePresetIdx(true)
    DebugLogEvent("Preset " (IsObject(presetPinned) ? "switched on from the tray: " p.name : "released from the tray: " p.name))
    ResetAllIdleTimers()
    SetupTrayMenu()
}

TrayPresetAutomatic(*) {
    global presetPinned
    presetPinned := ""
    InvalidatePresetCache()
    GetActivePresetIdx(true)
    DebugLogEvent("Presets set back to automatic from the tray")
    SetupTrayMenu()
}
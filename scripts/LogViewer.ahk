; LogViewer.ahk - in-app viewer for errors.log / debug log, with copy and a sanitised GitHub export.
; Included by OLED_Engine.ahk. The log files themselves are unchanged, so Notepad still works.
class LogViewer {
    static Hdr := 0, ById := Map(), SortCol := 2, SortDesc := true, G := "", Mode := "errors", Override := "", Items := [], Shown := []

    static Show(mode := "errors", override := "") {
        global UI_Dark_Mode, ThemeBgRgb, ThemeTextRgb
        this.Mode := mode, this.Override := override
        if IsObject(this.G)
            this.G.Destroy()
        g := Gui("+Resize +AlwaysOnTop +MinSize760x520 +0x02000000", "OLED Engine - Logs")
        this.G := g
        g.BackColor := Format("{:06X}", ThemeBgRgb)
        g.SetFont("s10 c" Format("{:06X}", ThemeTextRgb), "Segoe UI")
        try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", g.Hwnd, "UInt", 20, "Int*", UI_Dark_Mode ? 1 : 0, "UInt", 4)
        this.Tabs := g.AddDropDownList("x12 y12 w150 Choose" (mode = "errors" ? 1 : 2), ["Error log", "Debug log"])
        this.Filter := g.AddDropDownList("x170 y12 w170 Choose1", ["All", "Problems only", "All + extra detail"])
        g.AddText("x354 y16 w52", "Search")
        this.Find := g.AddEdit("x410 y12 w230")
        this.Dev := g.AddCheckbox("x656 y15 w240", "Show developer details")
        this.LV := g.AddListView("x12 y50 w896 h220 Grid NoSort -LV0x10", ["ID", "Date / time", "Type", "What happened", "File : line", "Times"])
        ; columns cannot be dragged wider, narrower or into another order
        this.Hdr := SendMessage(0x101F, 0, 0, this.LV)
        ControlSetStyle("+0x800", this.Hdr)
        SetTimer(ObjBindMethod(this, "HeaderTip", g), 150)
        this.SortCol := 2, this.SortDesc := true
        this.LV.OnEvent("ColClick", (lv, col) => this.SortBy(col))
        DllCall("LoadLibrary", "Str", "Msftedit.dll", "Ptr")
        this.RE := g.AddCustom("ClassRICHEDIT50W x12 y278 w896 h290 +0x200844")
        this.Note := g.AddText("x12 y576 w896 h20", "")
        this.Btns := []
        for d in [["Copy selected", (*) => this.CopyOut(false)], ["Copy last 3 errors", (*) => this.CopyOut(true)]
                , ["Export for GitHub", (*) => this.Export()], ["Open in Notepad", (*) => this.Notepad()]
                , ["Open logs folder", (*) => OpenLogsFolder()], ["Refresh", (*) => this.Load()]] {
            b := g.AddButton("x" (12 + (A_Index - 1) * 150) " y602 w144 h30", d[1])
            b.OnEvent("Click", d[2])
            this.Btns.Push(b)
        }
        for c in [this.Tabs, this.Filter, this.Find, this.Dev, this.LV, this.Btns*]
            StyleControlTheme(c, UI_Dark_Mode)
        try DllCall("uxtheme\SetWindowTheme", "Ptr", this.RE.Hwnd, "Str", UI_Dark_Mode ? "DarkMode_Explorer" : "Explorer", "Ptr", 0)
        this.Tabs.OnEvent("Change", (*) => (this.Mode := this.Tabs.Value = 1 ? "errors" : "debug", this.Load()))
        this.Filter.OnEvent("Change", (*) => this.Fill())
        this.Find.OnEvent("Change", (*) => this.Fill())
        this.Dev.OnEvent("Click", (*) => this.Detail())
        this.LV.OnNotify(-101, (lv, info) => this.Changed(info))    ; LVN_ITEMCHANGED
        g.OnEvent("Size", (gg, mm, w, h) => this.Resize(mm, w, h))
        g.OnEvent("Escape", (*) => (g.Destroy(), this.G := ""))
        g.OnEvent("Close", (*) => this.G := "")
        DllCall("SetPropW", "Ptr", g.Hwnd, "Str", "OEAnimate", "Ptr", 1)
        DllCall("SetPropW", "Ptr", g.Hwnd, "Str", "OENoBackdrop", "Ptr", 1)    ; follow the app theme
        SkinWindow(g.Hwnd)
        g.Show("w920 h644")
        this.Load()
    }

    static Resize(mm, w, h) {
        if (mm = -1)
            return
        listH := Round((h - 150) * 0.56)
        this.LV.Move(, , w - 24, listH)
        this.LV.ModifyCol(4, Max(200, w - 544))    ; only the message column follows the window
        this.RE.Move(, 58 + listH, w - 24, h - listH - 142)
        this.Note.Move(, h - 72, w - 24)
        for b in this.Btns
            b.Move(12 + (A_Index - 1) * ((w - 18) // 6), h - 42, (w - 18) // 6 - 6)
        DllCall("RedrawWindow", "Ptr", this.G.Hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x85)
    }

    static Path() {
        global ErrorLogPath
        return this.Mode = "errors" ? ErrorLogPath : GetEffectiveDebugLogPath(this.Override)
    }

    static Notepad() {
        if FileExist(this.Path())
            OpenInNotepad(this.Path())
        else
            this.Note.Text := "There is no log file yet."
    }

    static Load() {
        global RingLogBuffer, Debug_Log_Enabled
        text := ""
        try text := FileRead(this.Path(), "UTF-8")
        note := ""
        if (this.Mode = "errors") {
            this.Items := this.ParseErrors(text)
            note := this.Items.Length ? "Newest first. Click a row to read it. Ctrl+click picks several." : "No crashes or unexpected errors recorded. Nothing to do."
        } else {
            note := "Newest first."
            if (text = "" || !Debug_Log_Enabled) {
                note := "The debug log is off (it also turns off when a game starts). "
                if (text = "") {
                    loop RingLogBuffer.Length
                        text .= RingLogBuffer[RingLogBuffer.Length - A_Index + 1] "`n"
                    note .= "Showing recent events from this session."
                } else
                    note .= "Showing what was saved earlier."
            }
            this.Items := this.ParseActivity(text)
        }
        this.Note.Text := note
        this.Fill()
    }

    static Field(block, key) => RegExMatch(block, "m)^" key "\s*: (.*)$", &m) ? m[1] : ""

    static ParseErrors(text) {
        items := []
        for block in StrSplit(RegExReplace(StrReplace(text, "`r"), "m)^={60,}$", Chr(1)), Chr(1)) {
            t := ""
            if !RegExMatch(block, "m)^ERROR\s+(.+?)\s{3,}", &t)
                continue
            msg := this.Field(block, "Message")
            if (msg = "")    ; entries written before this update
                msg := this.Field(block, "What happened")
            extra := this.Field(block, "Extra info")
            if (InStr(msg, "has not been assigned") && extra ~= "^\w+$")
                msg .= " (variable: " extra ")"
            items.Push({when: t[1], level: "ERROR", msg: msg, raw: Trim(block, "`n -"), func: this.Field(block, "Function")
                , where: this.Field(block, "Where"), extra: extra, state: this.Field(block, "App state")})
        }
        return items
    }

    static ParseActivity(text) {
        items := [], repeat := ""
        loop parse text, "`n", "`r" {
            if RegExMatch(A_LoopField, "happened (\d+) times in a row", &m) {
                repeat := "  (x" m[1] ")"
                continue
            }
            if !RegExMatch(A_LoopField, "^(\d{4}-\d\d-\d\d [^|]*?)\s*\|\s*(\w+)\s*\|\s*(.*)$", &m)
                continue
            level := m[2], msg := m[3]
            if (level = "INFO" && msg ~= "i)^(Error in |Saving .* failed)|could not|did not (accept|answer)")
                level := "WARN"
            items.Push({when: m[1], level: level, msg: msg repeat, raw: A_LoopField})
            repeat := ""
            if (items.Length >= 1000)
                break
        }
        return items
    }

    ; Plain-English meaning and next step for common messages: [pattern, meaning, what to do]
    static Explain(msg) {
        static rules := [
            ["has no (property|method)|has not been assigned|nonexistent|Missing a required|Too many parameters|Expected a|Item has no value|Invalid index", "The app's own code hit a mistake (a bug).", "Not something you did. Export it and open a GitHub issue."],
            ["window not found|control not found", "A window closed or changed before the app could act on it.", "Usually harmless. Report it only if it keeps happening."],
            ["Access is denied|\(5\) ", "Windows refused permission for something.", "Check whether the other program runs as administrator, or an antivirus is blocking the app."],
            ["being used by another process|\(32\) ", "A file was busy because another program had it open.", "Close editors or sync tools using the app folder, then try again."],
            ["cannot find|does not exist|not found", "Something the app looked for was missing.", "Check that the app folder is complete and nothing was moved."],
            ["Parameter #|Invalid|out of range", "The app passed a value that Windows or AutoHotkey rejected.", "Note what you were doing, then export and report it."],
            ["DDC/CI|wake command", "A monitor did not respond to a power command.", "Turn on DDC/CI in the monitor's own menu, or use its power button."],
            ["dimmed again only", "Monitor 1 dimmed again very soon after waking (possible flicker).", "Try a longer idle time for that activity."],
            ["failed|could not|error", "Something did not work.", "If you noticed a problem at this time, export and report it."]]
        for r in rules
            if (msg ~= "i)" r[1])
                return {mean: r[2], todo: r[3]}
        return ""
    }

    static Short(when) {
        if !RegExMatch(when, "^(\d{4})-(\d\d)-(\d\d) (\d\d:\d\d)(?::\d\d)?(?:\.\d+)?\s*(.*)$", &m)
            return when
        return FormatTime(m[1] m[2] m[3], "MMM d") "   " m[4] " " m[5]
    }

    static Fill() {
        this.LV.Opt("-Redraw")
        this.LV.Delete()
        this.Shown := []
        seen := Map(), this.ById := Map()
        for index, it in this.Items {
            id := this.Items.Length - index + 1    ; oldest is 1, stays the same when filtering
            if (this.Filter.Value = 2 && !(it.level = "ERROR" || it.level = "WARN"))
                continue
            if (this.Filter.Value != 3 && it.level = "DEBUG")
                continue
            if (this.Find.Value != "" && !InStr(it.raw, this.Find.Value))
                continue
            this.Shown.Push(it)
            x := it.level = "ERROR" ? this.Explain(it.msg) : ""
            where := it.HasOwnProp("where") ? RegExReplace(RegExReplace(it.where, "^.*\\"), "i)[\s,(]+line (\d+)\)?", " : $1") : ""
            key := it.level "|" it.msg "|" where
            if (it.level = "ERROR" && seen.Has(key)) {    ; newest first, so later copies are older
                r := seen[key]
                this.LV.Modify(r, "Col6", this.LV.GetText(r, 6) + 1)
                continue
            }
            it.id := id
            this.Shown.Push(it), this.ById[id] := it
            r := this.LV.Add(, id, this.Stamp(it.when), it.level = "ERROR" ? "● Error" : it.level = "WARN" ? "▲ Warning" : it.level = "DEBUG" ? "Detail" : "Info", it.msg, where, 1)
            if (it.level = "ERROR")
                seen[key] := r
        }
        this.LV.GetPos(, , &lvW)
        for i, width in ["45 Integer", 140, 85, Max(200, lvW - 520), 170, "55 Integer"]
            this.LV.ModifyCol(i, width)
        this.ApplySort()
        this.LV.Opt("+Redraw")
        if this.Shown.Length
            this.LV.Modify(1, "Select Focus")
        this.Detail()
    }

    ; Clicking the sorted column flips it; a new column starts A to Z (dates and counts start high to low)
    static SortBy(col) {
        this.SortDesc := col = this.SortCol ? !this.SortDesc : (col = 1 || col = 2 || col = 6)
        this.SortCol := col
        this.ApplySort()
    }

    static ApplySort() {
        for i, name in ["ID", "Date / time", "Type", "What happened", "File : line", "Times"]
            this.LV.ModifyCol(i, , name (i = this.SortCol ? (this.SortDesc ? " ▾" : " ▴") : ""))
        this.LV.ModifyCol(this.SortCol, this.SortDesc ? "SortDesc" : "Sort")
    }

    static Changed(info) {
        row := NumGet(info, 3 * A_PtrSize, "Int") + 1
        newState := NumGet(info, 3 * A_PtrSize + 8, "UInt"), oldState := NumGet(info, 3 * A_PtrSize + 12, "UInt")
        if (row > 0 && (newState & 2) && !(oldState & 2))    ; this row has just become selected
            this.Detail(row)
    }

    ; Explains the sort order while the mouse rests on a column header
    static HeaderTip(win) {
        static last := ""
        text := ""
        if (this.G != win) {    ; window closed or rebuilt: this timer is finished
            SetTimer(, 0)
        } else {
            pt := Buffer(16, 0)
            DllCall("GetCursorPos", "Ptr", pt)
            if (DllCall("WindowFromPoint", "Int64", NumGet(pt, "Int64"), "Ptr") = this.Hdr) {
                DllCall("ScreenToClient", "Ptr", this.Hdr, "Ptr", pt)
                SendMessage(0x1206, 0, pt, this.Hdr)    ; HDM_HITTEST
                col := NumGet(pt, 12, "Int") + 1
                if (col >= 1 && col <= 6) {
                    orders := [["lowest ID first", "highest ID first"], ["oldest first", "newest first"], ["A to Z", "Z to A"]
                        , ["A to Z", "Z to A"], ["A to Z", "Z to A"], ["fewest first", "most first"]]
                    if (col = this.SortCol)
                        text := "Sorted " (this.SortDesc ? "descending: " : "ascending: ") orders[col][this.SortDesc ? 2 : 1] ".`nClick to reverse."
                    else {
                        desc := col = 1 || col = 2 || col = 6
                        text := "Click to sort " (desc ? "descending: " : "ascending: ") orders[col][desc ? 2 : 1] "."
                    }
                }
            }
        }
        if (text != last)
            ToolTip(text, , , 19), last := text
    }

    ; 24-hour text, so clicking the column header sorts in real time order
    static Stamp(when) {
        if !RegExMatch(when, "i)^(\d{4}-\d\d-\d\d) (\d\d)(:\d\d(?::\d\d)?)(?:\.\d+)?\s*([AP]M)?", &m)
            return when
        h := Integer(m[2])
        if (m[4] != "")
            h := Mod(h, 12) + (m[4] = "PM" ? 12 : 0)
        return m[1] "  " Format("{:02}", h) m[3]
    }

    ; The row's item, whatever order the table is sorted in
    static At(row) => this.ById[Integer(this.LV.GetText(row, 1))]

    static Esc(s) {
        out := ""
        loop parse s {
            n := Ord(A_LoopField)
            if (n = 10)
                out .= "\line "
            else if (n > 127)
                out .= "\u" (n > 32767 ? n - 65536 : n) "?"
            else if InStr("\{}", A_LoopField)
                out .= "\" A_LoopField
            else if (n != 13)
                out .= A_LoopField
        }
        return out
    }

    static Detail(row := 0) {
        global ThemeTextRgb, ThemeMutedRgb, ThemeSurfaceRgb, UI_Dark_Mode
        if !IsObject(this.G)
            return
        c := (rgb) => "\red" (rgb >> 16 & 255) "\green" (rgb >> 8 & 255) "\blue" (rgb & 255) ";"
        rtf := "{\rtf1\ansi{\fonttbl{\f0 Segoe UI;}{\f1 Consolas;}}{\colortbl;" c(ThemeTextRgb) c(ThemeMutedRgb)
            . c(UI_Dark_Mode ? 0xFF6B6B : 0xB3261E) c(UI_Dark_Mode ? 0xF5B041 : 0x8A5300) "}\f0\cf1\li120\ri120\sa60 "
        head := (s) => "\par\sb160\b\fs22 " this.Esc(s) "\b0\sb0\par\fs20 "
        if !row
            row := this.LV.GetNext()
        if !row
            rtf .= "\fs22 Nothing to show."
        else {
            it := this.At(row), x := this.Explain(it.msg)
            colour := it.level = "ERROR" ? 3 : it.level = "WARN" ? 4 : 1
            rtf .= "\cf" colour "\b\fs28 " this.Esc(x ? x.mean : it.msg) "\b0\cf1\par\cf2\fs18 " this.Esc(it.when "   |   ID " this.LV.GetText(row, 1)) "\cf1\par"
            if x
                rtf .= head("What you can do") this.Esc(x.todo) "\par"
            rtf .= head("Message") this.Esc(it.msg) "\par"
            if it.HasOwnProp("func") {
                rtf .= head("Where") this.Esc(RegExReplace(it.where, "^.*\\")) "\par"
                if this.Dev.Value
                    rtf .= head("Developer details") "\f1\fs17\cf2 " this.Esc(it.raw) "\f0\cf1\par"
            }
        }
        bytes := Buffer(StrPut(rtf "}", "CP0"))
        StrPut(rtf "}", bytes, "CP0")
        SendMessage(0x443, 0, RgbToBgr(ThemeSurfaceRgb), this.RE)    ; EM_SETBKGNDCOLOR
        SendMessage(0x461, Buffer(8, 0), bytes, this.RE)             ; EM_SETTEXTEX
        DllCall("RedrawWindow", "Ptr", this.RE.Hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x101)    ; paint now
    }

    ; Removes folders, user / PC names, addresses, tokens and app / preset names before text leaves the PC
    static Scrub(s) {
        s := RedactPaths(s)
        s := RegExReplace(s, "\\\\[^\\\r\n<> ]+\\[^\r\n|`"']*", "<network-path>")
        s := RegExReplace(s, "i)(\b[a-z]:[\\/]|%USERPROFILE%[\\/])([^\\/\r\n`"<>|*?:]+[\\/])*", "<path>\")
        s := RegExReplace(s, "i)<path>\\(?![^\\\r\n:|]*?\.(ahk|exe|dll|ini|log|txt|json|tmp)\b)[^\r\n|`"',;)]*", "<path>")
        for name, label in Map(A_UserName, "<user>", A_ComputerName, "<pc>")
            if (StrLen(name) > 2)
                s := RegExReplace(s, "i)(?<!\w)\Q" name "\E(?!\w)", label)
        s := RegExReplace(s, "[\w.+-]+@[\w-]+\.[\w.]+", "<email>")
        s := RegExReplace(s, "\b(\d{1,3}\.){3}\d{1,3}\b", "<ip>")
        s := RegExReplace(s, "S-1-5-21-[\d-]+", "<sid>")
        s := RegExReplace(s, "\b(gh[pousr]_|github_pat_)\w+", "<token>")
        s := RegExReplace(s, "i)(foreground app|deciding window|Preset active|Active preset|from the tray|Never dim|Command line): (?!(yes|no|none)\b)[^|\r\n]*", "$1: <hidden>")
        s := RegExReplace(s, "im)^(Extra info\s*: )(?!\w+$).*$", "$1<hidden>")
        s := RegExReplace(s, "i)(?<![\w.-])(?!(explorer|OLED-Engine|AutoHotkey\w*|notepad)\.exe)[\w.-]+\.exe\b", "<app>.exe")
        return StrReplace(s, "``````", "'''")
    }

    static Report(lastErrors) {
        global ErrorLogPath, RingLogBuffer
        picked := [], row := 0
        open := IsObject(this.G)
        if (lastErrors || !open || !this.LV.GetNext()) {
            text := ""
            try text := FileRead(ErrorLogPath, "UTF-8")
            for it in this.ParseErrors(text) {
                picked.Push(it)
                if (picked.Length = 3)
                    break
            }
        } else
            while (row := this.LV.GetNext(row))
                picked.Push(this.At(row))
        out := "## OLED Engine log report`n"
        for it in picked {
            body := it.raw
            if it.HasOwnProp("func")    ; keep the error itself plus only the newest recent-activity lines
                body := RegExReplace(body, "s)(Recent activity[^\n]*\n(?:[^\n]*\n){0,25}).*", "$1  ...")
            out .= "`n### " it.level " - " it.when (it.HasOwnProp("id") ? " - ID " it.id : "") "`n``````text`n" this.Scrub(body) "`n```````n"
            if (StrLen(out) > 40000)    ; GitHub issue limit is 65536 characters
                break
        }
        if !picked.Length
            out .= "`nNo errors recorded.`n"
        recent := "", i := RingLogBuffer.Length, count := 0
        while (i >= 1 && count < 30)
        {
            line := RingLogBuffer[i--]
            if !InStr(line, "| DEBUG |")
                recent .= line "`n", count += 1
        }
        return out "`n`n### Recent events (newest first)`n``````text`n" this.Scrub(recent) "``````"
    }

    static WinVer() {
        key := "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion", ver := "", ubr := ""
        build := StrSplit(A_OSVersion, ".")[3]
        try ver := RegRead(key, "DisplayVersion")
        try ubr := "." RegRead(key, "UBR")
        return "Windows " (build >= 22000 ? "11 " : "10 ") ver " (OS Build " build ubr ")"
    }

    static Setup() {
        dd := Buffer(840, 0), NumPut("UInt", 840, dd), gpu := "unknown GPU"
        if DllCall("EnumDisplayDevicesW", "Ptr", 0, "UInt", 0, "Ptr", dd, "UInt", 0)
            gpu := StrGet(dd.Ptr + 68, 128, "UTF-16")
        return gpu ", " MonitorGetCount() " monitor(s)"
    }

    static SystemInfo() {
        global APP_VERSION, BUILD_ID
        diag := "Could not collect diagnostics."
        try diag := BuildDiagnostics()
        return this.Scrub("Build: " BUILD_ID "`nAutoHotkey: " A_AhkVersion "`nSetup: " this.Setup() "`n`n" RTrim(diag, "`n"))
    }

    static CopyOut(lastErrors) {
        global APP_VERSION
        out := this.Report(lastErrors)
        if (out = "") {
            this.Note.Text := "Nothing to copy."
            return
        }
        A_Clipboard := "OLED Engine version: v" LTrim(APP_VERSION, "v") "`nWindows: " this.WinVer() "`n`n### Diagnostic report`n" this.SystemInfo() "`n`n" out
        this.Note.Text := "Copied, with personal details removed. Paste it into GitHub or a chat."
    }

    ; The person types in their own boxes; the log is added underneath and can be checked or edited
    static Export() {
        global UI_Dark_Mode, ThemeBgRgb, ThemeTextRgb
        out := this.Report(false)
        p := Gui("+AlwaysOnTop", "Report a problem")
        p.BackColor := Format("{:06X}", ThemeBgRgb)
        p.MarginX := 16, p.MarginY := 12
        try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", p.Hwnd, "UInt", 20, "Int*", UI_Dark_Mode ? 1 : 0, "UInt", 4)
        p.SetFont("s10 c" Format("{:06X}", ThemeTextRgb), "Segoe UI")
        vb := this.VersionBoxes(p), ver := vb[1], win := vb[2]
        this.TipHeading(p, "1.  What were you doing?", "Say what you were doing just before the problem.`nFor example: I alt-tabbed out of a game.")
        doing := p.AddEdit("xm y+4 w680 r2")
        this.TipHeading(p, "2.  What went wrong?", "Describe what happened and what you expected instead.`nFor example: the second monitor stayed black.")
        wrong := p.AddEdit("xm y+4 w680 r2")
        this.Heading(p, "3.  How often does it happen?")
        often := p.AddDropDownList("xm y+4 w220 Choose1", ["Not sure", "Just once", "Sometimes", "Every time"])
        this.Heading(p, "Diagnostic report", "Added for you.")
        info := p.AddEdit("xm y+4 w680 r4 ReadOnly", StrReplace(this.SystemInfo(), "`n", "`r`n"))
        this.Heading(p, "Log", "Added for you, with personal details removed. Read it once before sharing.")
        log := p.AddEdit("xm y+4 w680 r4", StrReplace(out, "`n", "`r`n"))
        nt := this.NewIssueTick(p), tick := nt[1]
        bGit := p.AddButton("xm y+14 w200 h32 Default", "Submit on GitHub")
        bClear := p.AddButton("x+8 w140 h32", "Clear")
        bSave := p.AddButton("x+8 w140 h32", "Save as .md")
        status := p.AddText("x+12 yp+7 w170", "")
        status.SetFont("s9 italic")
        for c in [ver, win, doing, wrong, often, info, log, tick, nt[2], bGit, bClear, bSave]
            StyleControlTheme(c, UI_Dark_Mode)
        filled := (ctl) => Trim(ctl.Value, " `t`r`n") = "" ? "_Not filled in_" : Trim(ctl.Value, " `t`r`n")
        build := (*) => "OLED Engine version: " ver.Value "`nWindows: " win.Value "`nNot reported before: " (tick.Value ? "yes, checked" : "not checked") "`n`n### What I was doing`n" filled(doing) "`n`n### What went wrong`n" filled(wrong)
            . "`n`n**How often:** " often.Text "`n`n### System and diagnostics`n" info.Value "`n`n" log.Value
        bClear.OnEvent("Click", (*) => (doing.Value := "", wrong.Value := "", often.Choose(1), tick.Value := 0, this.Flash(status, "Cleared."), doing.Focus()))
        bSave.OnEvent("Click", (*) => this.Save(p, build()))
        bGit.OnEvent("Click", (*) => !tick.Value ? this.Flash(status, "Tick the box first.") : this.OpenIssue(p, status, "bug-report.yml", "[Bug]: " wrong.Value, [["app-version", ver.Value], ["windows-build", win.Value]
            , ["gpu-display", this.Setup()], ["steps", "What I was doing:`n" filled(doing) "`n`nWhat went wrong:`n" filled(wrong) "`n`nHow often: " often.Text]
            , ["diagnostics", StrReplace(info.Value "`n`n" log.Value, "``````text", "")]], build()))
        p.OnEvent("Escape", (*) => p.Destroy())
        DllCall("SetPropW", "Ptr", p.Hwnd, "Str", "OEAnimate", "Ptr", 1)
        DllCall("SetPropW", "Ptr", p.Hwnd, "Str", "OENoBackdrop", "Ptr", 1)
        SkinWindow(p.Hwnd)
        p.Show()
        doing.Focus()
    }

    ; A bold heading, and the smaller italic line that explains it
    static Heading(p, text, hint := "", top := "y+12") {
        p.SetFont("bold"), p.AddText("xm " top " w680", text), p.SetFont("norm s10")
        if (hint != "")
            p.SetFont("s9 italic"), p.AddText("xm y+1 w680", hint), p.SetFont("norm s10")
    }

    ; A bold heading that explains itself while the mouse rests on it
    static TipHeading(p, text, tip) {
        p.SetFont("bold")
        hwnd := p.AddText("xm y+12 +0x100", text "  ⓘ").Hwnd    ; 0x100 lets the text notice the mouse
        p.SetFont("norm")
        shown := false
        SetTimer(Watch, 150)

        Watch() {
            alive := DllCall("IsWindow", "Ptr", hwnd), over := false
            if alive {
                pt := Buffer(8, 0)
                DllCall("GetCursorPos", "Ptr", pt)
                over := DllCall("WindowFromPoint", "Int64", NumGet(pt, "Int64"), "Ptr") = hwnd
            }
            if (over != shown)
                ToolTip(over ? tip : "", , , 18), shown := over
            if !alive
                SetTimer(, 0)
        }
    }

    ; Version and Windows side by side, filled in already
    static VersionBoxes(p) {
        global APP_VERSION
        p.SetFont("bold")
        p.AddText("xm ym w220", "OLED Engine version")
        p.AddText("x+16 yp w444", "Windows version")
        p.SetFont("norm")
        ver := p.AddEdit("xm y+4 w220", "v" LTrim(APP_VERSION, "v"))
        win := p.AddEdit("x+16 yp w444", this.WinVer())
        return [ver, win]
    }

    ; "Not reported before" tick, with a button to go and look
    static NewIssueTick(p) {
        global BUGREPORT_URL
        tick := p.AddCheckbox("xm y+12 w470", "I checked: this has not been reported before")
        find := p.AddButton("x+10 yp-4 w200 h28", "Open issues")
        link := RegExReplace(BUGREPORT_URL, "/new.*$")
        find.OnEvent("Click", (*) => (p.Opt("-AlwaysOnTop"), RunAsDesktopUser(link)))
        return [tick, find]
    }

    static Feature() {
        global UI_Dark_Mode, ThemeBgRgb, ThemeTextRgb
        p := Gui("+AlwaysOnTop", "Request a feature")
        p.BackColor := Format("{:06X}", ThemeBgRgb)
        p.MarginX := 16, p.MarginY := 12
        try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", p.Hwnd, "UInt", 20, "Int*", UI_Dark_Mode ? 1 : 0, "UInt", 4)
        p.SetFont("s10 c" Format("{:06X}", ThemeTextRgb), "Segoe UI")
        vb := this.VersionBoxes(p), ver := vb[1], win := vb[2]
        this.TipHeading(p, "1.  What would you like OLED Engine to do?", "Describe the feature or change you want.`nFor example: a hotkey that dims only the second monitor.")
        idea := p.AddEdit("xm y+4 w680 r4")
        this.TipHeading(p, "2.  Why would it help?", "Say what problem it solves or when you would use it.`nFor example: I watch videos there while I work.")
        why := p.AddEdit("xm y+4 w680 r4")
        this.Heading(p, "Diagnostic report", "Added for you.")
        info := p.AddEdit("xm y+4 w680 r5 ReadOnly", StrReplace(this.SystemInfo(), "`n", "`r`n"))
        nt := this.NewIssueTick(p), tick := nt[1]
        bGit := p.AddButton("xm y+14 w200 h32 Default", "Submit on GitHub")
        bClear := p.AddButton("x+8 w140 h32", "Clear")
        status := p.AddText("x+12 yp+7 w240", "")
        status.SetFont("s9 italic")
        for c in [ver, win, idea, why, info, tick, nt[2], bGit, bClear]
            StyleControlTheme(c, UI_Dark_Mode)
        build := () => "OLED Engine version: " ver.Value "`nWindows: " win.Value "`nNot requested before: " (tick.Value ? "yes, checked" : "not checked") "`n`n### What I would like`n" idea.Value "`n`n### Why it would help`n" why.Value "`n`n### System and diagnostics`n" info.Value
        bGit.OnEvent("Click", (*) => Trim(idea.Value) = "" ? this.Flash(status, "Fill in box 1 first.") : !tick.Value ? this.Flash(status, "Tick the box first.") : this.OpenIssue(p, status, "feature_request.yml", "[Feature]: " idea.Value, [["version", ver.Value], ["windows", win.Value]
            , ["setup", this.Setup()], ["problem", why.Value], ["solution", idea.Value], ["diagnostics", info.Value]], build()))
        bClear.OnEvent("Click", (*) => (idea.Value := "", why.Value := "", tick.Value := 0, this.Flash(status, "Cleared."), idea.Focus()))
        p.OnEvent("Escape", (*) => p.Destroy())
        DllCall("SetPropW", "Ptr", p.Hwnd, "Str", "OEAnimate", "Ptr", 1)
        DllCall("SetPropW", "Ptr", p.Hwnd, "Str", "OENoBackdrop", "Ptr", 1)
        SkinWindow(p.Hwnd)
        p.Show()
        idea.Focus()
    }

    ; Small message that clears itself after a few seconds
    static Flash(ctl, text) {
        static latest := Map()
        hwnd := ctl.Hwnd
        turn := latest.Get(hwnd, 0) + 1, latest[hwnd] := turn    ; a newer message takes over
        ctl.Text := text
        SetTimer(Clear, -2500)

        Clear() {
            if (latest[hwnd] = turn && DllCall("IsWindow", "Ptr", hwnd))
                ctl.Text := ""
        }
    }

    static Version() {
        global APP_VERSION
        return APP_VERSION
    }

    ; Opens one of the repository's issue forms with its boxes filled in (names match the field ids in .github)
    static OpenIssue(p, status, template, title, fields, report) {
        global BUGREPORT_URL
        A_Clipboard := report
        base := RegExReplace(BUGREPORT_URL, "(/choose$|\?.*$)") "?template=" template "&title=" this.UrlEncode(SubStr(Trim(RegExReplace(title, "\s+", " ")), 1, 80))
        cut := false
        loop {
            url := base, longest := 1
            for i, f in fields {
                url .= "&" f[1] "=" this.UrlEncode(f[2])
                if (StrLen(f[2]) > StrLen(fields[longest][2]))
                    longest := i
            }
            if (StrLen(url) <= 7000)    ; longer links get refused
                break
            fields[longest][2] := SubStr(fields[longest][2], 1, Floor(StrLen(fields[longest][2]) * 0.8)) "`n[Cut short. The full report is on your clipboard.]"
            cut := true
        }
        ; stop being on top, or the browser opens hidden behind these windows
        p.Opt("-AlwaysOnTop")
        if IsObject(this.G)
            this.G.Opt("-AlwaysOnTop")
        ok := RunAsDesktopUser(url)
        if !ok
            try ok := (Run(url), true)
        this.Flash(status, !ok ? "Copied. Browser failed." : cut ? "Opened. Paste full copy." : "Opened, filled in.")
    }

    static UrlEncode(text) {
        buf := Buffer(StrPut(text, "UTF-8")), StrPut(text, buf, "UTF-8"), out := ""
        loop buf.Size - 1 {
            n := NumGet(buf, A_Index - 1, "UChar")
            out .= (Chr(n) ~= "^[A-Za-z0-9_.~-]$") ? Chr(n) : Format("%{:02X}", n)
        }
        return out
    }

    static Save(owner, text) {
        owner.Opt("+OwnDialogs")
        file := FileSelect("S16", "oled-engine-report.md", "Save report", "Markdown (*.md)")
        if (file = "")
            return
        if !(file ~= "i)\.md$")
            file .= ".md"
        try {
            f := FileOpen(file, "w", "UTF-8")
            f.Write(text)
            f.Close()
        } catch as e
            MsgBox("Could not save the report.`n" e.Message, "OLED Engine", "Icon!")
    }
}

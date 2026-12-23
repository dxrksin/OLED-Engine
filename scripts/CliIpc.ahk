; ==============================================================================
; CliIpc.ahk  -  Command-line control: "OLED_Engine.exe --blackout on" makes the RUNNING copy do it
;
; Part of OLED Engine. Included by OLED_Engine.ahk (see its "FEATURE MODULES" block);
; do not run this file on its own.
;
; How it works
;   - A second launch with a command (see CliCommandNames) never starts a new engine. CliRunClient() (called at the very top
;     of OLED_Engine.ahk, before the single-instance check) finds the running copy's hidden receiver window, sends the command
;     with WM_COPYDATA, prints the answer and exits with an exit code.
;   - The running copy listens through CliOnCopyData (registered by CliIpcInit). Every command ends up in the same functions
;     the tray menu and the hotkeys already use, so a command behaves exactly like the matching click or key press.
;   - Answers travel back through a small temp file that the CLIENT creates (OLED_Engine_cli_<pid>.txt in %TEMP%). The engine
;     only ever writes to a file with that exact name pattern, and only if it already exists.
;   - If the engine runs as administrator, ChangeWindowMessageFilterEx lets a normal (non-elevated) caller such as Stream Deck
;     or Task Scheduler reach it.
;
; Exit codes: 0 done / 1 bad command or value / 2 the command failed / 3 OLED Engine is not running (or did not answer)
;
; Functions:
;   CliIsCommandLaunch, CliRunClient, CliFindReceiver, CliPrintOut, CliIpcInit, CliOnCopyData, CliDispatch,
;   CliCmdDim, CliApplyDim, CliCmdHdr, CliApplyHdr, CliStatusText, CliHelpText and small parsing helpers
;   In-app guide: CliGuideText, CliProgramStart, OpenCliGuideWindow (opened from Settings > Help / About)
; ==============================================================================

; ---- constants (functions, so they work before the main script has set any variables) ----
CliWindowTitle() {
    return "OLED_Engine_CLI_Receiver"
}

CliMagic() {
    return 0x4F4C4544    ; "OLED"
}

CliReplyPath(pid) {
    return A_Temp "\OLED_Engine_cli_" pid ".txt"
}

; name -> true. Anything that is not in here is NOT a command launch (so /startup, --safe, --wait-pid keep working).
CliCommandNames() {
    static names := ""
    if !IsObject(names) {
        names := Map()
        for n in ["help", "version", "status", "list-presets", "list-monitors", "blackout", "dim", "wake", "toggle"
            , "preset", "pause", "resume", "auto-dim", "hdr", "hdr-auto", "hide-cursor", "hide-icons"
            , "display-off", "display-on", "pixel-refreshed", "restore-cursor", "diagnostics", "settings"
            , "stats", "reload", "exit"] {
            names[n] := true
        }
    }
    return names
}

; "--Blackout=on" / "/blackout" / "-blackout" -> "blackout" (the part before "=" only). "" when it is not a known command.
CliCanonical(arg) {
    s := StrLower(Trim(arg, ' "`t'))
    p := InStr(s, "=")
    if (p > 1) {
        s := SubStr(s, 1, p - 1)
    }
    s := RegExReplace(s, "^(--|-|/)", "")
    s := StrReplace(s, "_", "-")
    switch s {
        case "h", "?", "usage":                           s := "help"
        case "v", "ver":                                  s := "version"
        case "pixel-refresh", "mark-refreshed", "refreshed": s := "pixel-refreshed"
        case "unpause", "unblackout":                     s := "resume"
        case "sleep", "screen-off", "monitor-off":        s := "display-off"
        case "screen-on", "monitor-on":                   s := "display-on"
        case "cursor-restore":                            s := "restore-cursor"
        case "autodim":                                   s := "auto-dim"
        case "hdr-sdr", "hdr-profiles":                   s := "hdr-auto"
        case "presets":                                   s := "list-presets"
        case "monitors":                                  s := "list-monitors"
    }
    return CliCommandNames().Has(s) ? s : ""
}

; Splits the client-only options (--wait SEC, --quiet) from the command arguments. "--cmd=value" becomes "--cmd", "value".
CliSplitClientArgs(args, &waitSec, &quiet) {
    waitSec := 0
    quiet := false
    out := []
    i := 1
    while (i <= args.Length) {
        a := args[i]
        low := StrLower(Trim(a, ' "`t'))
        if (RegExMatch(low, "^(--|-|/)(quiet|q)$")) {
            quiet := true
        } else if (RegExMatch(low, "^(--|-|/)wait$")) {
            if (i < args.Length && IsInteger(Trim(args[i + 1], ' "`t'))) {
                waitSec := Max(0, Min(600, Integer(Trim(args[i + 1], ' "`t'))))
                i += 1
            }
        } else if (RegExMatch(low, "^(--|-|/)wait=(\d+)$", &m)) {
            waitSec := Max(0, Min(600, Integer(m[2])))
        } else {
            eq := InStr(a, "=")
            if (out.Length = 0 && eq > 1 && CliCanonical(SubStr(a, 1, eq - 1)) != "") {
                out.Push(SubStr(a, 1, eq - 1))
                out.Push(SubStr(a, eq + 1))
            } else {
                out.Push(a)
            }
        }
        i += 1
    }
    return out
}

; ==============================================================================
; CLIENT SIDE  (runs in the short-lived second process)
; ==============================================================================

; True when this launch is a command ("OLED_Engine.exe --blackout on"), not a normal start.
CliIsCommandLaunch() {
    if (A_Args.Length < 1) {
        return false
    }
    waitSec := 0
    quiet := false
    args := CliSplitClientArgs(A_Args, &waitSec, &quiet)
    return (args.Length >= 1 && CliCanonical(args[1]) != "")
}

CliRunClient() {
    waitSec := 0
    quiet := false
    args := CliSplitClientArgs(A_Args, &waitSec, &quiet)
    name := CliCanonical(args[1])

    if (name = "help") {
        CliPrintOut(CliHelpText(), true)
        return 0
    }

    hwnd := CliFindReceiver(waitSec)
    if !hwnd {
        CliPrintOut("OLED Engine is not running.", false)
        return 3
    }

    pid := DllCall("kernel32\GetCurrentProcessId", "UInt")
    replyFile := CliReplyPath(pid)
    try FileDelete(replyFile)
    try FileAppend("", replyFile)    ; the engine only answers into a file that already exists

    payload := "OLEDCLI1`n" pid
    for a in args {
        payload .= "`n" a
    }
    cb := (StrLen(payload) + 1) * 2
    buf := Buffer(cb, 0)
    StrPut(payload, buf, "UTF-16")
    cds := Buffer(3 * A_PtrSize, 0)
    NumPut("UPtr", CliMagic(), cds, 0)
    NumPut("UInt", cb, cds, A_PtrSize)
    NumPut("Ptr", buf.Ptr, cds, 2 * A_PtrSize)

    handled := 0
    try {
        DetectHiddenWindows(true)
        handled := SendMessage(0x4A, 0, cds.Ptr, , "ahk_id " hwnd, , , , 8000)
    }

    reply := ""
    try reply := FileRead(replyFile, "UTF-8")
    try FileDelete(replyFile)

    if (!handled || reply = "") {
        CliPrintOut("OLED Engine did not answer.", false)
        return 3
    }

    nl := InStr(reply, "`n")
    head := Trim(nl ? SubStr(reply, 1, nl - 1) : reply, "`r`n `t")
    body := Trim(nl ? SubStr(reply, nl + 1) : "", "`r`n `t")
    if (SubStr(head, 1, 3) = "ERR") {
        code := 2
        parts := StrSplit(head, " ")
        if (parts.Length >= 2 && IsInteger(parts[2])) {
            code := Integer(parts[2])
        }
        CliPrintOut(body != "" ? body : "The command failed.", false)
        return code
    }
    if (head = "OUT") {
        CliPrintOut(body, true)
    } else if (!quiet && body != "") {
        CliPrintOut(body, false)
    }
    return 0
}

CliFindReceiver(waitSec) {
    DetectHiddenWindows(true)
    SetTitleMatchMode(3)
    endTick := A_TickCount + waitSec * 1000
    loop {
        h := WinExist(CliWindowTitle() " ahk_class AutoHotkeyGUI")
        if h {
            return h
        }
        if (A_TickCount >= endTick) {
            break
        }
        Sleep(250)
    }
    return 0
}

; Prints to the console that started us (cmd / PowerShell / a script). Without a console it stays silent, except for
; answers the person asked for (help, status, lists), which fall back to a small message box when popupFallback is true.
CliPrintOut(text, popupFallback := false) {
    static attached := -1
    if (attached = -1) {
        attached := DllCall("kernel32\AttachConsole", "UInt", 0xFFFFFFFF, "Int")
    }
    if attached {
        try FileAppend(text "`n", "*")
    } else if popupFallback {
        MsgBox(text, "OLED Engine command line")
    }
}

; ==============================================================================
; ENGINE SIDE  (runs in the real, long-lived instance)
; ==============================================================================

CliReceiverHwnd(set := 0) {
    static h := 0
    if set {
        h := set
    }
    return h
}

CliIpcInit() {
    if CliReceiverHwnd() {
        return
    }
    g := Gui("+ToolWindow -Caption", CliWindowTitle())    ; never shown: it only receives the messages
    CliReceiverHwnd(g.Hwnd)
    ; a normal-privilege caller (Stream Deck, Task Scheduler) must reach us even when this copy runs as administrator
    try DllCall("user32\ChangeWindowMessageFilterEx", "Ptr", g.Hwnd, "UInt", 0x4A, "UInt", 1, "Ptr", 0)
    OnMessage(0x4A, CliOnCopyData)
}

CliOnCopyData(wParam, lParam, msg, hwnd) {
    if (hwnd != CliReceiverHwnd()) {
        return    ; not for the CLI window: leave it to any other handler
    }
    if (NumGet(lParam, 0, "UPtr") != CliMagic()) {
        return 0
    }
    len := NumGet(lParam, A_PtrSize, "UInt")
    ptr := NumGet(lParam, 2 * A_PtrSize, "Ptr")
    if (!ptr || len < 4 || len > 16384) {
        return 0
    }
    text := StrGet(ptr, len // 2, "UTF-16")
    text := RTrim(text, "`0")
    lines := StrSplit(text, "`n", "`r")
    if (lines.Length < 3 || lines[1] != "OLEDCLI1" || !RegExMatch(lines[2], "^\d{1,10}$")) {
        return 0
    }
    pid := lines[2]
    args := []
    Loop lines.Length - 2 {
        args.Push(lines[A_Index + 2])
    }

    res := ""
    try {
        res := CliDispatch(args)
    } catch as err {
        res := { ok: false, code: 2, text: "Internal error: " err.Message, run: "", query: false }
    }

    ; answer first (the caller is waiting), run the action right after
    head := res.ok ? (res.query ? "OUT" : "OK") : ("ERR " res.code)
    path := CliReplyPath(pid)
    if FileExist(path) && !InStr(FileExist(path), "D") {    ; only into the file the caller created, never a new or other path
        try {
            f := FileOpen(path, "w", "UTF-8-RAW")
            f.Write(head "`n" res.text)
            f.Close()
        }
    }
    cmdLine := ""
    for a in args {
        cmdLine .= (cmdLine = "" ? "" : " ") a
    }
    try DebugLogEvent("Command line: " cmdLine " -> " (res.ok ? "accepted" : "rejected: " res.text))
    if (res.ok && IsObject(res.run)) {
        SetTimer(CliRunQueued.Bind(res.run), -1)
    }
    return 1
}

CliRunQueued(fn) {
    try {
        fn()
    } catch as err {
        try DebugLogEvent("Command line action failed: " err.Message, "ERROR")
    }
}

; ---- parsing helpers ----
CliFail(code, msg) {
    return { ok: false, code: code, text: msg, run: "", query: false }
}

CliOk(msg, run := "") {
    return { ok: true, code: 0, text: msg, run: run, query: false }
}

CliAnswer(msg) {
    return { ok: true, code: 0, text: msg, run: "", query: true }
}

; on / off / toggle from many spellings; "" when the word is none of them
CliParseState(word) {
    switch StrLower(Trim(word)) {
        case "on", "1", "true", "yes", "enable", "enabled", "start":    return "on"
        case "off", "0", "false", "no", "disable", "disabled", "stop":  return "off"
        case "toggle", "t", "flip", "switch":                           return "toggle"
    }
    return ""
}

; Splits the arguments after the command into { mon: "...", words: [...], state: "on|off|toggle|" }
CliParseRest(rest) {
    opts := { mon: "", words: [], state: "" }
    i := 1
    while (i <= rest.Length) {
        t := Trim(rest[i], ' "`t')
        low := StrLower(t)
        if (RegExMatch(low, "^(--|-|/)(monitor|mon|m)$")) {
            if (i < rest.Length) {
                opts.mon := Trim(rest[i + 1], ' "`t')
                i += 1
            }
        } else if (RegExMatch(low, "^(--|-|/)(monitor|mon|m)=(.*)$", &m)) {
            opts.mon := m[3]
        } else {
            opts.words.Push(t)
        }
        i += 1
    }
    for w in opts.words {
        s := CliParseState(w)
        if (s != "") {
            opts.state := s
            break
        }
    }
    return opts
}

CliAddUnique(out, seen, n) {
    if !seen.Has(n) {
        seen[n] := true
        out.Push(n)
    }
}

; "all", "primary", "others", "2", "1,3" -> [indexes]. defaultSpec is used when nothing was given.
CliParseMonitors(spec, &err, defaultSpec) {
    err := ""
    count := GetDetectedMonitorCount()
    pri := MonitorGetPrimary()
    spec := StrLower(Trim(spec, " `t"))
    if (spec = "") {
        spec := defaultSpec
    }
    out := []
    seen := Map()
    for part in StrSplit(spec, [",", ";", " "], " `t") {
        if (part = "") {
            continue
        }
        if (part = "all") {
            Loop count {
                CliAddUnique(out, seen, A_Index)
            }
        } else if (part = "primary" || part = "main") {
            CliAddUnique(out, seen, pri)
        } else if (part = "others" || part = "secondary" || part = "extra") {
            Loop count {
                if (A_Index != pri) {
                    CliAddUnique(out, seen, A_Index)
                }
            }
        } else if IsInteger(part) {
            n := Integer(part)
            if (n < 1 || n > count) {
                err := "Monitor " n " does not exist (this PC has " count ")."
                return []
            }
            CliAddUnique(out, seen, n)
        } else {
            err := "Unknown monitor '" part "' (use a number, all, primary or others)."
            return []
        }
    }
    if (out.Length = 0) {
        err := "No matching monitor."
    }
    return out
}

CliJoin(list, sep := ", ") {
    s := ""
    for v in list {
        s .= (s = "" ? "" : sep) v
    }
    return s
}

; ==============================================================================
; COMMANDS
; ==============================================================================
CliDispatch(args) {
    global APP_VERSION
    if (args.Length = 0) {
        return CliFail(1, "No command given. Run with --help to see the commands.")
    }
    name := CliCanonical(args[1])
    if (name = "") {
        return CliFail(1, "Unknown command '" args[1] "'. Run with --help to see the commands.")
    }
    rest := []
    Loop args.Length - 1 {
        rest.Push(args[A_Index + 1])
    }
    opts := CliParseRest(rest)

    switch name {
        case "help":
            return CliAnswer(CliHelpText())
        case "version":
            return CliAnswer("OLED Engine " APP_VERSION)
        case "status":
            return CliAnswer(CliStatusText())
        case "list-presets":
            return CliAnswer(CliPresetListText())
        case "list-monitors":
            return CliAnswer(CliMonitorListText())

        case "blackout":
            return CliCmdDim(opts, true, "toggle")
        case "dim":
            return CliCmdDim(opts, false, "toggle")
        case "toggle":
            return CliCmdDim(opts, false, "toggle")
        case "wake":
            return CliCmdWake(opts)

        case "preset":
            return CliCmdPreset(opts)
        case "pause":
            return CliCmdPause(opts)
        case "resume":
            return CliOk("Dimming resumes.", () => ResumeDimmingNow())
        case "auto-dim":
            return CliCmdAutoDim(opts)
        case "hdr":
            return CliCmdHdr(opts)
        case "hdr-auto":
            return CliCmdHdrAuto(opts)
        case "hide-cursor":
            return CliCmdSwitch(opts, "Cursor_Hide_Enabled", "Hide cursor on idle", () => ToggleCursorHideNow())
        case "hide-icons":
            return CliCmdSwitch(opts, "Desktop_Hide_Enabled", "Hide desktop icons on idle", () => ToggleDesktopIconsAndCursorNow())

        case "display-off":
            return CliCmdDisplayOff(opts)
        case "display-on":
            return CliOk("Displays switching back on.", () => CliDisplayOn())

        case "pixel-refreshed":
            return CliOk("Pixel refresh marked as done.", () => MarkPixelRefreshed())
        case "restore-cursor":
            return CliOk("Cursor restored.", () => (SetCursorIdleHidden(false), RestoreSystemCursors()))
        case "diagnostics":
            return CliOk("Diagnostics shown / hidden.", () => ShowHideDiagnostics())
        case "settings":
            tab := 0
            for w in opts.words {
                if IsInteger(w) {
                    tab := Integer(w)
                    break
                }
            }
            return CliOk("Settings opened.", () => OpenSettingsGui(tab))
        case "stats":
            return CliOk("Stats opened.", () => ShowOledCareStatus())
        case "reload":
            return CliOk("Reloading OLED Engine.", () => SafeReload())
        case "exit":
            return CliOk("OLED Engine is closing.", () => ExitApp())
    }
    return CliFail(1, "Unknown command '" args[1] "'.")
}

; --blackout / --dim / --toggle  [on|off|toggle] [--monitor ...]
; Same code the hotkeys and the tray use. Default monitors: all. --blackout forces a FULL blackout on Monitor 1;
; other monitors use their own Dim Level (set it to 100% for a full blackout there), exactly like their hotkey.
CliCmdDim(opts, force, defaultState) {
    state := (opts.state = "") ? defaultState : opts.state
    err := ""
    mons := CliParseMonitors(opts.mon, &err, "all")
    if (err != "") {
        return CliFail(1, err)
    }
    if (state = "toggle") {
        anyDimmed := false
        for idx in mons {
            if IsMonitorDimmedNow(idx) {
                anyDimmed := true
                break
            }
        }
        state := anyDimmed ? "off" : "on"    ; same rule as the group hotkey: any dimmed -> wake, none dimmed -> dim
    }
    want := (state = "on")
    what := force ? "Blackout" : "Dim"
    return CliOk(what " " state " - monitor " CliJoin(mons, ","), CliApplyDim.Bind(mons, want, force))
}

CliApplyDim(mons, want, force) {
    global isManualBlackoutOn
    pri := MonitorGetPrimary()
    count := GetDetectedMonitorCount()
    for idx in mons {
        if (idx > count) {
            continue
        }
        cur := IsMonitorDimmedNow(idx)    ; checked live: waking one extra monitor can wake the others too
        if (idx = pri) {
            if (force && want) {
                if !isManualBlackoutOn {
                    SetManualBlackout(true)
                }
            } else if (want != cur) {
                TogglePrimaryDimOrBlackout()
            }
        } else if (want != cur) {
            ToggleSpecificExtraMonitor(idx)
        }
    }
    if !want {
        ResetAllIdleTimers()
    }
}

; --wake [--monitor ...]: undim / un-blackout, bring back switched-off displays, restart the idle timers
CliCmdWake(opts) {
    err := ""
    mons := CliParseMonitors(opts.mon, &err, "all")
    if (err != "") {
        return CliFail(1, err)
    }
    return CliOk("Wake - monitor " CliJoin(mons, ","), () => (CliApplyDim(mons, false, false), CliDisplayOn()))
}

CliDisplayOn() {
    try LongIdleWakeAll()
    try PostMessage(0x0112, 0xF170, -1, , "Program Manager")    ; SC_MONITORPOWER: on
    ResetAllIdleTimers()
}

CliCmdDisplayOff(opts) {
    err := ""
    mons := []
    if (opts.mon = "") {
        mons := LongIdleSelectedMonitors()    ; the monitors chosen under OLED Care > display off
    } else {
        mons := CliParseMonitors(opts.mon, &err, "all")
        if (err != "") {
            return CliFail(1, err)
        }
    }
    if (mons.Length = 0) {
        return CliFail(1, "No monitor selected.")
    }
    return CliOk("Display off - monitor " CliJoin(mons, ","), () => LongIdleTurnOff(mons))
}

; --preset <name> | auto
CliCmdPreset(opts) {
    global Presets
    name := Trim(CliJoin(opts.words, " "))
    low := StrLower(name)
    if (low = "") {
        return CliAnswer(CliPresetListText())
    }
    if (low = "auto" || low = "automatic" || low = "none" || low = "release" || low = "off") {
        return CliOk("Presets follow the running apps again.", () => TrayPresetAutomatic())
    }
    if (!IsObject(Presets) || Presets.Length = 0) {
        return CliFail(1, "There are no presets yet.")
    }
    hit := ""
    for p in Presets {
        if (StrLower(p.name) = low) {
            hit := p
            break
        }
    }
    if !IsObject(hit) {
        found := []
        for p in Presets {
            if (SubStr(StrLower(p.name), 1, StrLen(low)) = low) {
                found.Push(p)
            }
        }
        if (found.Length = 1) {
            hit := found[1]
        } else if (found.Length > 1) {
            return CliFail(1, "'" name "' matches more than one preset. Use the full name (see --list-presets).")
        }
    }
    if (!IsObject(hit) && RegExMatch(name, "^#(\d+)$", &m) && Integer(m[1]) >= 1 && Integer(m[1]) <= Presets.Length) {
        hit := Presets[Integer(m[1])]
    }
    if !IsObject(hit) {
        return CliFail(1, "No preset called '" name "' (see --list-presets).")
    }
    if !hit.enabled {
        return CliFail(1, "Preset '" hit.name "' is switched off in Settings.")
    }
    if PresetIsPinned(hit) {
        return CliOk("Preset '" hit.name "' is already active.")
    }
    return CliOk("Preset '" hit.name "' switched on.", () => TrayPresetPick(hit))
}

; --pause [minutes | on | off | toggle]      (a plain number means minutes; "on" pauses until you resume)
CliCmdPause(opts) {
    global isAutomationPaused
    for w in opts.words {
        if (IsInteger(w) && Integer(w) >= 1) {
            mins := Min(1440, Integer(w))
            return CliOk("Dimming paused for " mins " min.", () => TrayPauseFor(mins))
        }
    }
    state := (opts.state = "") ? "on" : opts.state
    if (state = "toggle") {
        return CliOk("Pause toggled.", () => ToggleAutomationPause())
    }
    if (state = "off") {
        return CliOk("Dimming resumes.", () => ResumeDimmingNow())
    }
    if isAutomationPaused {
        return CliOk("Dimming is already paused.")
    }
    return CliOk("Dimming paused.", () => ToggleAutomationPause())
}

; --auto-dim [on|off|toggle]
CliCmdAutoDim(opts) {
    global Primary_Auto_Enabled
    cur := !!(Primary_Auto_Enabled || IsAnyExtraMonAutoEnabled())
    state := (opts.state = "") ? "toggle" : opts.state
    want := (state = "toggle") ? !cur : (state = "on")
    if (want = cur) {
        return CliOk("Auto dim is already " (cur ? "on" : "off") ".")
    }
    return CliOk("Auto dim " (want ? "on" : "off") ".", () => ToggleAutoDimMaster())
}

; Generic on/off switch backed by one global setting + the toggle function the tray uses
CliCmdSwitch(opts, varName, label, toggleFn) {
    cur := !!%varName%
    state := (opts.state = "") ? "toggle" : opts.state
    want := (state = "toggle") ? !cur : (state = "on")
    if (want = cur) {
        return CliOk(label " is already " (cur ? "on" : "off") ".")
    }
    return CliOk(label " " (want ? "on" : "off") ".", toggleFn)
}

; --hdr [on|off|toggle] [--monitor ...]   Windows HDR on the chosen monitors (default: primary)
CliCmdHdr(opts) {
    err := ""
    mons := CliParseMonitors(opts.mon, &err, "primary")
    if (err != "") {
        return CliFail(1, err)
    }
    state := (opts.state = "") ? "toggle" : opts.state
    plan := []
    for idx in mons {
        info := GetMonitorHdrInfo(idx)
        if !info.supported {
            if (mons.Length = 1) {
                return CliFail(2, "Monitor " idx " does not support HDR.")
            }
            continue
        }
        plan.Push({ idx: idx, want: (state = "toggle") ? !info.enabled : (state = "on") })
    }
    if (plan.Length = 0) {
        return CliFail(2, "None of those monitors supports HDR.")
    }
    desc := ""
    for e in plan {
        desc .= (desc = "" ? "" : ", ") e.idx "=" (e.want ? "HDR" : "SDR")
    }
    return CliOk("HDR: monitor " desc ".", CliApplyHdr.Bind(plan))
}

CliApplyHdr(plan) {
    pri := MonitorGetPrimary()
    for e in plan {
        if (e.idx = pri) {
            if (QueryWindowsPrimaryHdrState() != e.want) {
                ToggleActiveHdrSdrSwitch()    ; the same call as the tray item: also saves the mode and refreshes the indicators
            }
        } else {
            SetMonitorHdrState(e.idx, e.want)
        }
    }
    SyncLiveHdrIndicators()
    SetupTrayMenu()
}

; --hdr-auto [on|off|toggle]: the tray's "Use Separate HDR / SDR Profiles" switch
CliCmdHdrAuto(opts) {
    return CliCmdSwitch(opts, "OLED_HDR_SDR_Mode_Enabled", "Separate HDR / SDR profiles", () => ToggleHdrSdrMode())
}

; ==============================================================================
; TEXT ANSWERS
; ==============================================================================
CliStatusText() {
    global APP_VERSION, isAutomationPaused, pauseResumeAtTick, presetPinned, Presets, oledActiveMsSinceRefresh
    lines := []
    lines.Push("OLED Engine " APP_VERSION)

    pausedTxt := "active"
    if isAutomationPaused {
        pausedTxt := "paused"
        if (pauseResumeAtTick > 0) {
            pausedTxt .= " (resumes in " Max(1, Ceil((pauseResumeAtTick - A_TickCount) / 60000)) " min)"
        }
    }
    lines.Push("Dimming: " pausedTxt)

    presetTxt := "none"
    try {
        idx := GetActivePresetIdx()
        if (idx > 0 && IsObject(Presets) && idx <= Presets.Length) {
            presetTxt := Presets[idx].name (IsObject(presetPinned) ? " (pinned)" : " (automatic)")
        } else if IsObject(presetPinned) {
            presetTxt := "pinned preset is not active"
        } else {
            presetTxt := "none active (automatic)"
        }
    }
    lines.Push("Preset: " presetTxt)

    count := GetDetectedMonitorCount()
    pri := MonitorGetPrimary()
    Loop count {
        idx := A_Index
        name := ""
        try name := MonitorGetName(idx)
        dimTxt := "?"
        try dimTxt := IsMonitorDimmedNow(idx) ? "dimmed" : "awake"
        hdrTxt := "n/a"
        try {
            info := GetMonitorHdrInfo(idx)
            hdrTxt := info.supported ? (info.enabled ? "HDR" : "SDR") : "no HDR"
        }
        lines.Push("Monitor " idx (idx = pri ? " (primary)" : "") ": " dimTxt ", " hdrTxt "  " name)
    }
    try lines.Push("Active since pixel refresh: " FormatDuration(oledActiveMsSinceRefresh))
    return CliJoin(lines, "`n")
}

CliPresetListText() {
    global Presets, presetPinned
    if (!IsObject(Presets) || Presets.Length = 0) {
        return "There are no presets yet (create them in Settings)."
    }
    activeIdx := 0
    try activeIdx := GetActivePresetIdx()
    lines := []
    lines.Push("Presets (use --preset <name>, or --preset auto):")
    for i, p in Presets {
        tags := ""
        if (i = activeIdx) {
            tags .= " [active]"
        }
        if PresetIsPinned(p) {
            tags .= " [pinned]"
        }
        if !p.enabled {
            tags .= " [off]"
        }
        if p.timeOn {
            tags .= " [" PresetShowTime(p.timeFrom) " - " PresetShowTime(p.timeTo) (PresetInTimeWindow(p) ? "" : ", outside window") "]"
        }
        lines.Push("  #" i "  " p.name tags)
    }
    return CliJoin(lines, "`n")
}

CliMonitorListText() {
    count := GetDetectedMonitorCount()
    pri := MonitorGetPrimary()
    lines := []
    lines.Push("Monitors (use --monitor <number>):")
    Loop count {
        name := ""
        try name := MonitorGetName(A_Index)
        lines.Push("  " A_Index (A_Index = pri ? " (primary)" : "") "  " name)
    }
    return CliJoin(lines, "`n")
}

CliHelpText() {
    t := "OLED Engine - command line`n"
    t .= "`n"
    t .= "OLED_Engine.exe <command> [value] [--monitor N|all|primary|others] [--wait SEC] [--quiet]`n"
    t .= "`n"
    t .= "The commands go to the copy of OLED Engine that is already running, and do what the matching tray item or`n"
    t .= "hotkey does. Value words: on / off / toggle (1 and 0 also work).`n"
    t .= "`n"
    t .= "Dimming`n"
    t .= "  --blackout [on|off|toggle]   Full blackout (Monitor 1 always fully black; other monitors use their Dim Level)`n"
    t .= "  --dim [on|off|toggle]        Manual dim at each monitor's own Dim Level (same as the monitor hotkey)`n"
    t .= "  --toggle                     Same as --dim toggle`n"
    t .= "  --wake                       Undim everything, switch displays back on, restart the idle timers`n"
    t .= "  --pause [minutes|on|off]     Pause dimming (a number means minutes; 'on' pauses until --resume)`n"
    t .= "  --resume                     Resume dimming`n"
    t .= "  --auto-dim [on|off|toggle]   The tray's Auto Dim switch`n"
    t .= "  --display-off [--monitor]    Switch displays off (default: the monitors chosen under OLED Care)`n"
    t .= "  --display-on                 Switch them back on`n"
    t .= "  --monitor picks the monitors for the commands above (default: all). Examples: --monitor 2, --monitor others`n"
    t .= "`n"
    t .= "Profiles and display`n"
    t .= "  --preset <name>|auto         Pin a preset by name (or #number), or go back to automatic`n"
    t .= "  --hdr [on|off|toggle]        Windows HDR / SDR on --monitor (default: primary)`n"
    t .= "  --hdr-auto [on|off|toggle]   Separate HDR / SDR profiles on or off`n"
    t .= "  --hide-cursor [on|off|toggle]  Hide the cursor when idle`n"
    t .= "  --hide-icons [on|off|toggle]   Hide desktop icons when idle`n"
    t .= "`n"
    t .= "Care and tools`n"
    t .= "  --pixel-refreshed            Mark pixel refresh as done (resets the counter)`n"
    t .= "  --restore-cursor             Bring the cursor back`n"
    t .= "  --settings [tab]   --stats   --diagnostics   --reload   --exit`n"
    t .= "`n"
    t .= "Information (prints text)`n"
    t .= "  --status   --list-presets   --list-monitors   --version   --help`n"
    t .= "`n"
    t .= "Options`n"
    t .= "  --wait SEC    Wait up to SEC seconds for OLED Engine to start (useful right after logon)`n"
    t .= "  --quiet       Print nothing on success`n"
    t .= "`n"
    t .= "Exit codes: 0 done, 1 bad command or value, 2 the command failed, 3 OLED Engine is not running`n"
    t .= "From cmd use: start /wait OLED_Engine.exe --status   (PowerShell: Start-Process -Wait, or run it with | Out-String)"
    return t
}

; ==============================================================================
; IN-APP GUIDE  (Settings > Help / About > "Read the Guide")
; ==============================================================================

; The first part of every command: the program (and the script, when OLED Engine is not compiled), in quotes.
CliProgramStart() {
    if A_IsCompiled {
        return '"' A_ScriptFullPath '"'
    }
    return '"' A_AhkPath '" "' A_ScriptFullPath '"'
}

CliGuideText() {
    start := CliProgramStart()
    t := ""
    t .= "OLED ENGINE  -  COMMAND LINE GUIDE`n"
    t .= "==========================================================`n"
    t .= "Control OLED Engine without opening its window.`n"
    t .= "Use a Stream Deck button, Task Scheduler, or a shortcut to`n"
    t .= "black out, dim, wake, switch presets, and more.`n"
    t .= "`n"
    t .= "HOW IT WORKS`n"
    t .= "----------------------------------------------------------`n"
    t .= "Run OLED Engine followed by a command:`n"
    t .= "`n"
    t .= "    OLED_Engine.exe --blackout on`n"
    t .= "`n"
    t .= "  * Does NOT open a second copy of OLED Engine.`n"
    t .= "  * Sends the command to the running copy, then closes.`n"
    t .= "  * OLED Engine must already be running.`n"
    t .= "`n"
    t .= "`n"
    t .= "YOUR START LINE`n"
    t .= "----------------------------------------------------------`n"
    t .= "Click 'Copy start line' below, paste it where your app asks`n"
    t .= "for the program, then add a space and your command.`n"
    t .= "`n"
    t .= "Start line:`n"
    t .= "    " start "`n"
    t .= "`n"
    t .= "Full example:`n"
    t .= "    " start " --blackout on`n"
    t .= "`n"
    t .= "`n"
    t .= "MOST USED COMMANDS`n"
    t .= "----------------------------------------------------------`n"
    t .= "  --blackout on / off    Screens go fully black / wake up`n"
    t .= "  --dim toggle           Dim or wake (like your hotkey)`n"
    t .= "  --wake                 Wake everything right now`n"
    t .= "  --pause 30             Pause dimming for 30 minutes`n"
    t .= "  --resume               Resume dimming immediately`n"
    t .= "  --preset Gaming        Switch to the 'Gaming' preset`n"
    t .= "  --preset auto          Return to automatic presets`n"
    t .= "  --hdr off / on         Turn HDR off or back on`n"
    t .= "  --display-off / -on    Turn displays off or back on`n"
    t .= "  --status               Show what OLED Engine is doing`n"
    t .= "`n"
    t .= "`n"
    t .= "PICK A SPECIFIC SCREEN`n"
    t .= "----------------------------------------------------------`n"
    t .= "By default, commands affect all screens. Add --monitor to`n"
    t .= "target a specific one:`n"
    t .= "`n"
    t .= "    --blackout on --monitor 2`n"
    t .= "`n"
    t .= "Options: a number (1, 2, ...), primary, others, or all.`n"
    t .= "`n"
    t .= "`n"
    t .= "STREAM DECK SETUP`n"
    t .= "----------------------------------------------------------`n"
    t .= "  1. Add an Open action (System > Open).`n"
    t .= "  2. In 'App / File', paste your start line, a space, and`n"
    t .= "     the command.`n"
    t .= "  3. Press the button.`n"
    t .= "`n"
    t .= "`n"
    t .= "TASK SCHEDULER SETUP`n"
    t .= "----------------------------------------------------------`n"
    t .= "  1. Click 'Create Basic Task' and pick a schedule.`n"
    t .= "  2. Action: Start a program.`n"
    t .= "  3. Program/script: the first quoted path in your start line.`n"
    t .= "  4. Add arguments: anything left in your start line, then`n"
    t .= "     the command (example: --preset Night).`n"
    t .= "`n"
    t .= "`n"
    t .= "TROUBLESHOOTING`n"
    t .= "----------------------------------------------------------`n"
    t .= "  * 'OLED Engine is not running'`n"
    t .= "    Start OLED Engine first. For logon tasks, add --wait 30`n"
    t .= "    so the command waits for it to finish starting.`n"
    t .= "`n"
    t .= "  * Check if it is running`n"
    t .= "    Click 'Show status' below.`n"
    t .= "`n"
    t .= "  * See every command`n"
    t .= "    Run:  OLED_Engine.exe --help`n"
    return t
}

OpenCliGuideWindow(*) {
    global UI_Dark_Mode, ThemeTextRgb, ThemeSurfaceRgb
    static guide := ""
    static builtDark := -1
    if IsObject(guide) {    ; closing only hides the window, so reopening is instant (rebuilt when the theme changed)
        if (builtDark = !!UI_Dark_Mode) {
            try {
                guide.Show()
                return
            }
        }
        try guide.Destroy()
        guide := ""
    }
    builtDark := !!UI_Dark_Mode
    g := Gui("+Resize +MinSize480x360 +DPIScale", "OLED Engine - Command Line Guide")
    ApplyGuiTheme(g, UI_Dark_Mode)
    g.MarginX := 0
    g.MarginY := 0
    g.AddButton("x-60 y-60 w1 h1", "")    ; invisible focus holder, so Windows does not select all the text
    ; The text box gets its colours here (this window is not one OnCtlColor paints), otherwise it stays white with light text
    txtHex := Format("{:06X}", ThemeTextRgb)
    surfHex := Format("{:06X}", (ThemeSurfaceRgb = 0x000000) ? 0x121212 : ThemeSurfaceRgb)
    g.SetFont("s10 c" txtHex, "Segoe UI")
    edt := g.AddEdit("x12 y12 w596 h432 ReadOnly Multi -WantReturn VScroll c" txtHex " Background" surfHex, CliGuideText())
    StyleControlTheme(edt, UI_Dark_Mode)
    g.SetFont("s9.5 c" txtHex, "Segoe UI")
    btnCopy := g.AddButton("x12 y456 w150 h30", "Copy start line")
    btnTest := g.AddButton("x170 y456 w130 h30", "Show status")
    btnClose := g.AddButton("x508 y456 w100 h30 Default", "Close")
    StyleControlTheme(btnCopy, UI_Dark_Mode)
    StyleControlTheme(btnTest, UI_Dark_Mode)
    StyleControlTheme(btnClose, UI_Dark_Mode)
    ResetCopyText(*) {
        try btnCopy.Text := "Copy start line"
    }
    CopyStart(*) {
        A_Clipboard := CliProgramStart()
        btnCopy.Text := "Copied!"
        SetTimer(ResetCopyText, -1500)
    }
    ShowStatus(*) {
        try MsgBox(CliStatusText(), "OLED Engine status")
    }
    HideGuide(*) {
        try g.Hide()
    }
    ; the text box grows with the window; the buttons stay on the bottom edge
    OnGuideSize(gObj, minMax, w, h) {
        if (minMax = -1) {
            return
        }
        edt.Move(12, 12, w - 24, h - 70)
        btnCopy.Move(12, h - 46)
        btnTest.Move(170, h - 46)
        btnClose.Move(w - 112, h - 46)
    }
    btnCopy.OnEvent("Click", CopyStart)
    btnTest.OnEvent("Click", ShowStatus)
    btnClose.OnEvent("Click", HideGuide)
    g.OnEvent("Size", OnGuideSize)
    g.OnEvent("Close", HideGuide)
    g.OnEvent("Escape", HideGuide)
    guide := g
    g.Show("w620 h500 Center")
    try DllCall("SendMessageW", "Ptr", edt.Hwnd, "UInt", 0xB1, "Ptr", 0, "Ptr", 0)    ; EM_SETSEL 0,0: nothing selected
}

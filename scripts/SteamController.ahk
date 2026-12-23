#Requires AutoHotkey v2.0
; ==============================================================================
; STEAM CONTROLLER (2026) INPUT DETECTION   [steam-controller]
;   The Steam Controller's wireless puck (USB VID_28DE, PID_1304) is a plain HID device and does not show up as an XInput pad, so
;   IsGamepadDeliberate (IdleEngine.ahk, XInput only) never saw it and the screens dimmed during controller-only play.
;   This module listens to the puck's HID reports through Windows "Raw Input" (works while another program is in front) and
;   publishes "something was pressed / moved" through IsSteamControllerActive(), which CheckIdleActivity asks next to the XInput check.
;   Any Valve device (VID_28DE) is covered: the puck, a USB-tethered controller, Steam Deck pads.
;
;   Noise handling: a resting controller still sends reports (gyro, counters, timestamps). Each byte of a report gets a "how often does
;   this byte change" score. A byte that rarely changes (buttons, a resting stick) counts on ANY change. A byte that changes all the
;   time (gyro, counters) only counts on a big jump. So a controller lying on the desk does not keep the screens awake.
;
;   Switch off with   [General] SteamControllerDetect=0   in config\settings.ini.
;   Functions: SteamCtrlInit, SteamCtrlRefreshDevices, SteamCtrlOnRawInput, SteamCtrlAnalyze, IsSteamControllerActive
; ==============================================================================

global Steam_Controller_Detect := true
global steamCtrlLastActiveTick := 0
global steamCtrlDevices := Map()        ; raw-input device handle -> true if it is a Valve (VID_28DE) HID device
global steamCtrlState := Map()          ; "handle|reportId|length" -> {prev, len, chg, born}
global steamCtrlReports := 0            ; reports seen since the last debug line
global steamCtrlActives := 0            ; of those, how many counted as input

SteamCtrlInit() {
    global Steam_Controller_Detect, IniPath
    try Steam_Controller_Detect := (IniRead(IniPath, "General", "SteamControllerDetect", "1") != "0")
    if !Steam_Controller_Detect {
        return
    }
    OnMessage(0x00FF, SteamCtrlOnRawInput)      ; WM_INPUT
    OnMessage(0x00FE, SteamCtrlOnDeviceChange)  ; WM_INPUT_DEVICE_CHANGE (puck plugged in / removed)
    SteamCtrlRefreshDevices()
    SetTimer(SteamCtrlRefreshDevices, 15000)    ; safety net in case a change message is missed
    SetTimer(SteamCtrlDebugTick, 10000)
}

SteamCtrlOnDeviceChange(*) {
    SetTimer(SteamCtrlRefreshDevices, -500)
}

; Reads vendor / product / usage of one raw-input device. Returns 0 when it is not a HID device.
SteamCtrlDeviceInfo(hDev) {
    buf := Buffer(32, 0)
    sz := 32
    NumPut("UInt", 32, buf, 0)
    r := DllCall("GetRawInputDeviceInfoW", "Ptr", hDev, "UInt", 0x2000000B, "Ptr", buf, "UInt*", &sz, "UInt")
    if (r = 0xFFFFFFFF || r = 0 || NumGet(buf, 4, "UInt") != 2) {
        return 0
    }
    return {vid: NumGet(buf, 8, "UInt"), pid: NumGet(buf, 12, "UInt"), page: NumGet(buf, 20, "UShort"), usage: NumGet(buf, 22, "UShort")}
}

; Finds every Valve HID collection and asks Windows to send its reports to this script (also while another window is active).
SteamCtrlRefreshDevices(*) {
    global steamCtrlDevices
    static busy := false
    if busy {
        return
    }
    busy := true
    try {
        entry := A_PtrSize * 2
        n := 0
        r := DllCall("GetRawInputDeviceList", "Ptr", 0, "UInt*", &n, "UInt", entry, "UInt")
        if (r = 0xFFFFFFFF || n = 0) {
            return
        }
        list := Buffer(n * entry, 0)
        got := DllCall("GetRawInputDeviceList", "Ptr", list, "UInt*", &n, "UInt", entry, "UInt")
        if (got = 0xFFFFFFFF) {
            return
        }
        devices := Map()
        usages := Map()
        Loop got {
            off := (A_Index - 1) * entry
            hDev := NumGet(list, off, "Ptr")
            if (NumGet(list, off + A_PtrSize, "UInt") != 2) {    ; RIM_TYPEHID only
                continue
            }
            info := SteamCtrlDeviceInfo(hDev)
            isValve := !!(info && info.vid = 0x28DE)
            devices[hDev] := isValve ? info.pid : 0
            if isValve {
                usages[info.page "|" info.usage] := [info.page, info.usage]
            }
        }
        steamCtrlDevices := devices
        if (usages.Count = 0) {
            return
        }
        rSz := 8 + A_PtrSize
        rids := Buffer(usages.Count * rSz, 0)
        i := 0
        for , pu in usages {
            ; RIDEV_INPUTSINK (0x100) = deliver even when the game is in front, RIDEV_DEVNOTIFY (0x2000) = tell us about plug / unplug
            NumPut("UShort", pu[1], "UShort", pu[2], "UInt", 0x100 | 0x2000, "Ptr", A_ScriptHwnd, rids, i * rSz)
            i += 1
        }
        ok := DllCall("RegisterRawInputDevices", "Ptr", rids, "UInt", usages.Count, "UInt", rSz, "Int")
        try DebugLogEvent("Steam Controller / Valve HID: " usages.Count " input collection(s) found, raw input " (ok ? "registered" : "FAILED (error " A_LastError ")"))
    } finally {
        busy := false
    }
}

SteamCtrlOnRawInput(wParam, lParam, msg, hwnd) {
    global steamCtrlDevices
    static buf := Buffer(4096, 0)
    hdr := 8 + 2 * A_PtrSize
    sz := 4096
    r := DllCall("GetRawInputData", "Ptr", lParam, "UInt", 0x10000003, "Ptr", buf, "UInt*", &sz, "UInt", hdr, "UInt")
    if (r = 0xFFFFFFFF || r < hdr + 8 || NumGet(buf, 0, "UInt") != 2) {
        return
    }
    hDev := NumGet(buf, 8, "Ptr")
    if !steamCtrlDevices.Has(hDev) {
        info := SteamCtrlDeviceInfo(hDev)
        steamCtrlDevices[hDev] := (info && info.vid = 0x28DE) ? info.pid : 0
    }
    if !steamCtrlDevices[hDev] {
        return
    }
    sizeHid := NumGet(buf, hdr, "UInt")
    count := Max(1, NumGet(buf, hdr + 4, "UInt"))    ; Windows can hand over several reports in one message
    if (sizeHid < 2 || sizeHid > 512 || hdr + 8 + sizeHid > r) {
        return
    }
    count := Min(count, (r - hdr - 8) // sizeHid)
    Loop count {
        SteamCtrlAnalyze(hDev, buf.Ptr + hdr + 8 + (A_Index - 1) * sizeHid, sizeHid)
    }
}

SteamCtrlAnalyze(hDev, p, len) {
    global steamCtrlState, steamCtrlLastActiveTick, steamCtrlReports, steamCtrlActives, steamCtrlDevices
    now := A_TickCount
    key := hDev "|" NumGet(p, 0, "UChar") "|" len
    steamCtrlReports += 1
    ; [deadzone] Steam Controller (2026) and its puck: the layout is known, so only buttons, triggers and sticks count
    pid := steamCtrlDevices.Get(hDev, 0)
    if (pid >= 0x1302 && pid <= 0x1305) {
        if SteamCtrlTritonInput(hDev, p, len) {
            steamCtrlLastActiveTick := now
            steamCtrlActives += 1
        }
        return
    }
    if !steamCtrlState.Has(key) {
        if (steamCtrlState.Count >= 32) {
            steamCtrlState.Clear()
        }
        st := {prev: Buffer(len, 0), len: len, chg: [], born: now, last: now}
        DllCall("RtlMoveMemory", "Ptr", st.prev.Ptr, "Ptr", p, "UPtr", len)
        Loop len {
            st.chg.Push(0.0)
        }
        steamCtrlState[key] := st
        return
    }
    st := steamCtrlState[key]
    if ((now - st.last) < 30) {    ; the puck sends hundreds of reports a second: looking at ~30 a second is plenty (a pressed button stays pressed) and keeps the CPU use near zero
        return
    }
    st.last := now
    prevPtr := st.prev.Ptr
    active := false
    Loop len {
        i := A_Index - 1
        c := NumGet(p, i, "UChar")
        o := NumGet(prevPtr, i, "UChar")
        score := st.chg[i + 1]
        if (c != o) {
            d := Abs(c - o)
            d := Min(d, 256 - d)    ; a counter byte wrapping 255 -> 0 is a step of 1, not 255
            if (score < 8 || d > 24) {    ; a quiet byte: any change counts; a byte that always changes (gyro, counter): only a big jump
                active := true
            }
            NumPut("UChar", c, prevPtr, i)
            score := score * 0.98 + 1
        } else {
            score := score * 0.98
        }
        st.chg[i + 1] := score
    }
    if (active && (now - st.born) > 2000) {    ; the first 2 s of a stream only teach which bytes are noisy
        steamCtrlLastActiveTick := now
        steamCtrlActives += 1
    }
}

; [deadzone] State report: byte 0 = report id, 1 = counter, 2..5 = buttons / touch bits, 6..9 = triggers, 10..17 = sticks (signed 16 bit).
; Counts: a button or touch changing, a trigger pulled or a stick pushed past the deadzone. Stick jitter, gyro, battery and
; wireless status reports are ignored.
SteamCtrlTritonInput(hDev, p, len) {
    static STICK_DEADZONE := 12000, TRIGGER_DEADZONE := 5000    ; same size as the XInput check (range 32767)
    static lastButtons := Map()
    id := NumGet(p, 0, "UChar")
    if (len < 18 || (id != 0x42 && id != 0x45 && id != 0x47)) {
        return false
    }
    buttons := NumGet(p, 2, "UInt")
    changed := lastButtons.Has(hDev) && lastButtons[hDev] != buttons
    lastButtons[hDev] := buttons
    if (changed || NumGet(p, 6, "Short") > TRIGGER_DEADZONE || NumGet(p, 8, "Short") > TRIGGER_DEADZONE) {
        return true
    }
    for off in [10, 12, 14, 16] {
        if (Abs(NumGet(p, off, "Short")) > STICK_DEADZONE) {
            return true
        }
    }
    return false
}

; True once for every new burst of controller input (same "consume" style as the other activity checks).
IsSteamControllerActive() {
    global steamCtrlLastActiveTick
    static seen := 0
    if (steamCtrlLastActiveTick != seen) {
        seen := steamCtrlLastActiveTick
        return true
    }
    return false
}

SteamCtrlDebugTick() {
    global steamCtrlReports, steamCtrlActives, Debug_Log_Enabled
    if (steamCtrlReports > 0 && Debug_Log_Enabled) {
        try DebugLogEvent("Steam Controller: " steamCtrlReports " HID reports in 10 s, " steamCtrlActives " counted as input")
    }
    steamCtrlReports := 0
    steamCtrlActives := 0
}

SteamCtrlInit()

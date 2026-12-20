#Requires AutoHotkey v2.0
; ==============================================================================
; Controllers.ahk  -  Unified controller activity detection
;   Covers:
;     1) XInput pads (Xbox / standard PC controllers, slots 0..3)
;     2) Valve / Steam Controller native HID (VID_28DE, incl. PID_1304 puck)
;     3) Generic HID Joysticks / Gamepads (Usage Page 0x01, Usage 0x04 / 0x05)
;
;   Switch off HID detection with:  [General] ControllerHidDetect=0  in settings.ini
;   Public function:  IsAnyControllerActive(&lastPackets)
; ==============================================================================

global Controller_Hid_Detect := true
global ctrlLastHidActiveTick := 0
global ctrlHidDevices := Map()     ; hDevice -> {isValve, isPad}
global ctrlHidState := Map()       ; "hDev|reportId|len" -> {prev, len, chg, born, last}
global ctrlHidReports := 0
global ctrlHidActives := 0

ControllersInit() {
    global Controller_Hid_Detect, IniPath
    try Controller_Hid_Detect := (IniRead(IniPath, "General", "ControllerHidDetect", "1") != "0")
    if !Controller_Hid_Detect
        return

    OnMessage(0x00FF, CtrlOnRawInput)       ; WM_INPUT
    OnMessage(0x00FE, CtrlOnDeviceChange)   ; WM_INPUT_DEVICE_CHANGE
    CtrlRefreshHidDevices()
    SetTimer(CtrlRefreshHidDevices, 15000)
    SetTimer(CtrlDebugTick, 10000)
}

CtrlOnDeviceChange(*) {
    SetTimer(CtrlRefreshHidDevices, -500)
}

CtrlGetDeviceInfo(hDev) {
    buf := Buffer(32, 0)
    sz := 32
    NumPut("UInt", 32, buf, 0)
    r := DllCall("GetRawInputDeviceInfoW", "Ptr", hDev, "UInt", 0x2000000B, "Ptr", buf, "UInt*", &sz, "UInt")
    if (r = 0xFFFFFFFF || r = 0 || NumGet(buf, 4, "UInt") != 2)
        return 0
    return {
        vid:   NumGet(buf, 8, "UInt"),
        pid:   NumGet(buf, 12, "UInt"),
        page:  NumGet(buf, 20, "UShort"),
        usage: NumGet(buf, 22, "UShort")
    }
}

CtrlIsSupportedHid(info) {
    if !info
        return false
    isValve := (info.vid = 0x28DE)
    isGenericPad := (info.page = 0x01 && (info.usage = 0x04 || info.usage = 0x05))
    return isValve || isGenericPad
}

CtrlRefreshHidDevices(*) {
    global ctrlHidDevices
    static busy := false
    if busy
        return
    busy := true
    try {
        entry := A_PtrSize * 2
        n := 0
        if (DllCall("GetRawInputDeviceList", "Ptr", 0, "UInt*", &n, "UInt", entry, "UInt") = 0xFFFFFFFF || n = 0)
            return

        list := Buffer(n * entry, 0)
        got := DllCall("GetRawInputDeviceList", "Ptr", list, "UInt*", &n, "UInt", entry, "UInt")
        if (got = 0xFFFFFFFF)
            return

        devices := Map()
        usages := Map()
        Loop got {
            off := (A_Index - 1) * entry
            hDev := NumGet(list, off, "Ptr")
            if (NumGet(list, off + A_PtrSize, "UInt") != 2)  ; RIM_TYPEHID only
                continue
            info := CtrlGetDeviceInfo(hDev)
            supported := CtrlIsSupportedHid(info)
            devices[hDev] := supported
            if supported
                usages[info.page "|" info.usage] := [info.page, info.usage]
        }

        ctrlHidDevices := devices
        if (usages.Count = 0)
            return

        rSz := 8 + A_PtrSize
        rids := Buffer(usages.Count * rSz, 0)
        i := 0
        for , pu in usages {
            ; RIDEV_INPUTSINK (0x100) | RIDEV_DEVNOTIFY (0x2000)
            NumPut("UShort", pu[1], "UShort", pu[2], "UInt", 0x100 | 0x2000, "Ptr", A_ScriptHwnd, rids, i * rSz)
            i += 1
        }
        ok := DllCall("RegisterRawInputDevices", "Ptr", rids, "UInt", usages.Count, "UInt", rSz, "Int")
        try DebugLogEvent("Controllers HID: " usages.Count " collection(s), raw input " (ok ? "registered" : "FAILED (" A_LastError ")"))
    } finally {
        busy := false
    }
}

CtrlOnRawInput(wParam, lParam, msg, hwnd) {
    global ctrlHidDevices
    static buf := Buffer(4096, 0)
    hdr := 8 + 2 * A_PtrSize
    sz := 4096
    r := DllCall("GetRawInputData", "Ptr", lParam, "UInt", 0x10000003, "Ptr", buf, "UInt*", &sz, "UInt", hdr, "UInt")
    if (r = 0xFFFFFFFF || r < hdr + 8 || NumGet(buf, 0, "UInt") != 2)
        return

    hDev := NumGet(buf, 8, "Ptr")
    if !ctrlHidDevices.Has(hDev)
        ctrlHidDevices[hDev] := CtrlIsSupportedHid(CtrlGetDeviceInfo(hDev))
    if !ctrlHidDevices[hDev]
        return

    sizeHid := NumGet(buf, hdr, "UInt")
    count := Max(1, NumGet(buf, hdr + 4, "UInt"))
    if (sizeHid < 2 || sizeHid > 512 || hdr + 8 + sizeHid > r)
        return
    count := Min(count, (r - hdr - 8) // sizeHid)

    Loop count
        CtrlAnalyzeHidReport(hDev, buf.Ptr + hdr + 8 + (A_Index - 1) * sizeHid, sizeHid)
}

; Per-byte adaptive noise filter:
;   - Quiet bytes (buttons, resting sticks) trigger on any change.
;   - Always-changing bytes (gyro, timestamps, rolling counters) only trigger on jumps > 24.
;   - First 2 seconds after a report stream starts only calibrate noise scores.
CtrlAnalyzeHidReport(hDev, p, len, nowOverride := 0) {
    global ctrlHidState, ctrlLastHidActiveTick, ctrlHidReports, ctrlHidActives
    now := nowOverride ? nowOverride : A_TickCount
    key := hDev "|" NumGet(p, 0, "UChar") "|" len
    ctrlHidReports += 1

    if !ctrlHidState.Has(key) {
        if (ctrlHidState.Count >= 32)
            ctrlHidState.Clear()
        st := {prev: Buffer(len, 0), len: len, chg: [], born: now, last: now}
        DllCall("RtlMoveMemory", "Ptr", st.prev.Ptr, "Ptr", p, "UPtr", len)
        Loop len
            st.chg.Push(0.0)
        ctrlHidState[key] := st
        return false
    }

    st := ctrlHidState[key]
    if ((now - st.last) < 30)
        return false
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
            d := Min(d, 256 - d)  ; treat 255 -> 0 counter wrap as step 1
            if (score < 8 || d > 24)
                active := true
            NumPut("UChar", c, prevPtr, i)
            score := score * 0.98 + 1
        } else {
            score := score * 0.98
        }
        st.chg[i + 1] := score
    }

    if (active && (now - st.born) > 2000) {
        ctrlLastHidActiveTick := now
        ctrlHidActives += 1
        return true
    }
    return false
}

IsHidControllerActive() {
    global ctrlLastHidActiveTick
    static seen := 0
    if (ctrlLastHidActiveTick != seen) {
        seen := ctrlLastHidActiveTick
        return true
    }
    return false
}

; Call this from IdleEngine.ahk instead of separate XInput + Steam checks.
; Expects IsGamepadDeliberate(&lastPackets) from IdleEngine.ahk.
IsAnyControllerActive(&lastPackets) {
    if IsGamepadDeliberate(&lastPackets)
        return true
    return IsHidControllerActive()
}

CtrlDebugTick() {
    global ctrlHidReports, ctrlHidActives, Debug_Log_Enabled
    if (ctrlHidReports > 0 && Debug_Log_Enabled)
        try DebugLogEvent("Controllers HID: " ctrlHidReports " reports in 10 s, " ctrlHidActives " counted as input")
    ctrlHidReports := 0
    ctrlHidActives := 0
}

ControllersInit()
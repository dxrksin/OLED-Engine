#Requires AutoHotkey v2.0
; ==============================================================================
; Controllers.ahk  -  Unified controller activity detection
;   Covers:
;     1) XInput pads (Xbox / standard PC controllers, slots 0..3)
;     2) Valve / Steam Controller native HID (VID_28DE, incl. PID_1304 puck)
;     3) Generic HID Joysticks / Gamepads (Usage Page 0x01, Usage 0x04 / 0x05)
;     4) Sony PlayStation controllers (VID_054C, see CtrlSonyPids): games read these through SDL / libScePad, never XInput.
;        Matched by product ID so a pad whose HID collection is not a plain gamepad (adapter, Move wand) is still found, and the
;        known report layouts are trimmed to the buttons / sticks / triggers so rolling counters and timestamps cannot count as input.
;
;   Switch off HID detection with:  [General] ControllerHidDetect=0  in settings.ini
;   Public function:  IsAnyControllerActive(&lastPackets)
; ==============================================================================

global Controller_Hid_Detect := true
global ctrlLastHidActiveTick := 0
global ctrlHidDevices := Map()     ; hDevice -> false (ignored) / true (generic pad) / -1 (Valve) / Sony product ID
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

; [sony-pads] Product IDs of Sony pads that talk plain HID (VID_054C). Other VID_054C devices (headsets, cameras, ...) are NOT listed
; on purpose. Kind: "ds3" DualShock 3 / Sixaxis, "ds4" DualShock 4 (+ wireless adapter), "ds5" DualSense (+ Edge), "" no known layout.
CtrlSonyPids() {
    static m := Map(
        0x0268, "ds3",     ; DualShock 3 / Sixaxis
        0x05C4, "ds4",     ; DualShock 4 (first generation)
        0x09CC, "ds4",     ; DualShock 4 (second generation)
        0x0BA0, "ds4",     ; DualShock 4 USB wireless adapter
        0x0CE6, "ds5",     ; DualSense
        0x0DF2, "ds5",     ; DualSense Edge
        0x0CDA, "",        ; PlayStation Classic controller
        0x03D5, "",        ; PlayStation Move motion controller (ZCM1)
        0x0C5E, "",        ; PlayStation Move motion controller (ZCM2)
        0x042F, ""         ; PlayStation Move navigation controller
    )
    return m
}

CtrlIsSupportedHid(info) {
    if !info
        return false
    if (info.vid = 0x054C && CtrlSonyPids().Has(info.pid))
        return info.pid    ; a number: the analysis below looks up the report layout from it
    if (info.vid = 0x28DE)
        return -1          ; [steam-deadzone] Valve device: its reports are read by layout, see CtrlTritonDeliberate
    return (info.page = 0x01 && (info.usage = 0x04 || info.usage = 0x05))
}

; [steam-deadzone] 2026 Steam Controller / puck (report offsets follow SDL's TritonMTU* structs).
;   byte 0 report id | 1 sequence | 2-5 buttons | 6-9 triggers | 10-17 sticks | 18-29 trackpads | 30+ motion sensors
; Only deliberate input counts: a button, a trigger pulled, a stick held far out or moved a long way, a swipe on a touched
; trackpad. Motion sensors, sequence numbers and resting-stick jitter are never looked at.
; Returns true / false, or -1 for a report it does not know (the caller then uses the general noise filter).
CtrlTritonDeliberate(hDev, p, len) {
    static anchors := Map()
    static TOUCH := 0x33300000                  ; capacitive touch bits (sticks, trackpads, grips): touching alone is not input
    static STICK_HELD := 12000, STICK_MOVE := 4000, TRIG_HELD := 3000, PAD_MOVE := 1500
    rid := NumGet(p, 0, "UChar")
    if (rid = 0x43 || rid = 0x46 || rid = 0x79)    ; battery / wireless status
        return false
    if (rid != 0x42 && rid != 0x45 && rid != 0x47)
        return -1
    padAt := (rid = 0x47) ? 20 : 18             ; 0x47 has a 2-byte trackpad timestamp in front of the pads
    if (len < padAt + 12)
        return false
    raw := NumGet(p, 2, "UInt")
    btn := raw & ~TOUCH
    vals := []
    for off in [6, 8, 10, 12, 14, 16, padAt, padAt + 2, padAt + 6, padAt + 8]
        vals.Push(NumGet(p, off, "Short"))
    key := hDev "|" rid
    if !anchors.Has(key) {
        if (anchors.Count >= 32)
            anchors.Clear()
        anchors[key] := {v: vals, b: btn}
        return false
    }
    a := anchors[key]
    active := (btn != a.b) || (btn != 0)
    a.b := btn
    if (vals[1] > TRIG_HELD || vals[2] > TRIG_HELD)
        active := true
    Loop 4 {                                    ; sticks
        i := A_Index + 2
        if (Abs(vals[i]) > STICK_HELD || Abs(vals[i] - a.v[i]) > STICK_MOVE)
            active := true, a.v[i] := vals[i]
    }
    for i, bit in Map(7, 0x02000000, 8, 0x02000000, 9, 0x00200000, 10, 0x00200000) {    ; trackpads, only while touched
        if !(raw & bit)
            a.v[i] := vals[i]
        else if (Abs(vals[i] - a.v[i]) > PAD_MOVE)
            active := true, a.v[i] := vals[i]
    }
    return active
}

; [sony-pads] Which bytes of one input report carry buttons / sticks / triggers. Everything else (touchpad fingers, gyro, accelerometer,
; battery, rolling counters, timestamps) is left out, because a pad lying on the desk keeps changing those. Offsets follow the Linux
; hid-playstation / hid-sony drivers. from / to = first and last byte that count, masks = byte index -> bits that count (0 = none).
; Returns false for a report it does not know: the caller then falls back to the normal "learn which bytes are noisy" analysis.
CtrlSonyLayout(pid, rid, len, &from, &to, &masks) {
    kind := CtrlSonyPids()[pid]
    masks := Map()
    if (kind = "ds4") {
        if (rid = 0x01) {               ; USB and the short Bluetooth report: id, LX LY RX RY, 2 button bytes, PS / touchpad byte, L2 R2
            from := 1, to := 9
            masks[7] := 0x03            ; upper 6 bits of this byte are a frame counter
            return true
        }
        if (rid = 0x11 && len >= 14) {  ; full Bluetooth report: id, 2 header bytes, then the same block
            from := 3, to := 11
            masks[9] := 0x03
            return true
        }
    } else if (kind = "ds5") {
        if (rid = 0x01 && len > 10) {   ; USB: id, LX LY RX RY L2 R2, counter, 3 button bytes
            from := 1, to := 10
            masks[7] := 0
            return true
        }
        if (rid = 0x01) {               ; short Bluetooth report (same layout as DualShock 4)
            from := 1, to := 9
            masks[7] := 0x03
            return true
        }
        if (rid = 0x31 && len >= 12) {  ; full Bluetooth report: id, sequence byte, then the USB block
            from := 2, to := 11
            masks[8] := 0
            return true
        }
    } else if (kind = "ds3") {
        if (rid = 0x01 && len >= 42) {  ; id, buttons, sticks, pressure values; motion sensors start later
            from := 2, to := 40
            return true
        }
    }
    return false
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
            if (supported > 1)
                try DebugLogEvent("Controllers HID: Sony pad VID_054C PID_" Format("{:04X}", info.pid) ", usage page 0x" Format("{:X}", info.page) " usage 0x" Format("{:X}", info.usage))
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
        ctrlHidDevices[hDev] := CtrlIsSupportedHid(CtrlGetDeviceInfo(hDev))    ; false / true / -1 / Sony product ID
    if !ctrlHidDevices[hDev]
        return

    sizeHid := NumGet(buf, hdr, "UInt")
    count := Max(1, NumGet(buf, hdr + 4, "UInt"))
    if (sizeHid < 2 || sizeHid > 512 || hdr + 8 + sizeHid > r)
        return
    count := Min(count, (r - hdr - 8) // sizeHid)

    Loop count
        CtrlAnalyzeHidReport(hDev, buf.Ptr + hdr + 8 + (A_Index - 1) * sizeHid, sizeHid, 0, (ctrlHidDevices[hDev] > 1) ? ctrlHidDevices[hDev] : 0, ctrlHidDevices[hDev] = -1)
}

; Per-byte adaptive noise filter:
;   - Quiet bytes (buttons, resting sticks) trigger on any change.
;   - Always-changing bytes (gyro, timestamps, rolling counters) only trigger on jumps > 24.
;   - First 2 seconds after a report stream starts only calibrate noise scores.
CtrlAnalyzeHidReport(hDev, p, len, nowOverride := 0, sonyPid := 0, isValve := false) {
    global ctrlHidState, ctrlLastHidActiveTick, ctrlHidReports, ctrlHidActives
    now := nowOverride ? nowOverride : A_TickCount
    if isValve {    ; [steam-deadzone]
        hit := CtrlTritonDeliberate(hDev, p, len)
        if (hit != -1) {
            ctrlHidReports += 1
            if hit {
                ctrlLastHidActiveTick := now
                ctrlHidActives += 1
            }
            return hit
        }
    }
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

    ; [sony-pads] a known Sony report is trimmed to its button / stick / trigger bytes (everything else is ignored)
    from := 0, to := len - 1, masks := Map()
    if sonyPid
        CtrlSonyLayout(sonyPid, NumGet(p, 0, "UChar"), len, &from, &to, &masks)
    to := Min(to, len - 1)

    prevPtr := st.prev.Ptr
    active := false
    Loop len {
        i := A_Index - 1
        c := NumGet(p, i, "UChar")
        o := NumGet(prevPtr, i, "UChar")
        if (i < from || i > to) {
            NumPut("UChar", c, prevPtr, i)    ; keep the copy current, but never count it
            continue
        }
        if masks.Has(i) {
            c &= masks[i]
            o &= masks[i]
        }
        score := st.chg[i + 1]
        if (c != o) {
            d := Abs(c - o)
            d := Min(d, 256 - d)  ; treat 255 -> 0 counter wrap as step 1
            if (score < 8 || d > 24)
                active := true
            NumPut("UChar", NumGet(p, i, "UChar"), prevPtr, i)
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
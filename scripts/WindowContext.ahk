; ==============================================================================
; WindowContext.ahk  -  What is on each monitor right now: window classification, video / media / game detection, drag detection, exclusions
; ==============================================================================

IsExcludedProcessRunning() {
    global cachedExcludedRunning, lastExcludedCheckTick, Excluded_Processes, LiveStatusFast, Never_Dim_On_Share
    if PresetNeverDimActive() {
        return true
    }
    if (Excluded_Processes.Length = 0 && !Never_Dim_On_Share) {
        return false
    }

    if (A_TickCount - lastExcludedCheckTick < (LiveStatusFast ? 500 : 1000)) {
        return cachedExcludedRunning
    }
    if IsScriptWindowDrag() {
        return cachedExcludedRunning
    }
    lastExcludedCheckTick := A_TickCount

    cachedExcludedRunning := NeverDim.Evaluate() ? true : false
    return cachedExcludedRunning
}

IsInGameOrFullscreenSession() {
    ctx := GetPrimaryContext()
    if (ctx = "comp_game" || ctx = "normal_game" || IsCompGameRunning()) {
        return true
    }
    fgHwnd := DllCall("GetForegroundWindow", "Ptr")
    if (fgHwnd && fgHwnd != A_ScriptHwnd) {
        Loop GetDetectedMonitorCount() {
            if IsWindowFullscreenOnMonitor(fgHwnd, A_Index) {
                return true
            }
        }
    }
    return false
}

GetForegroundWindowSnapshot() {
    fgHwnd := DllCall("GetForegroundWindow", "Ptr")
    if !fgHwnd {
        return { hwnd: 0, class: "", exe: "", pid: 0, title: "", valid: false }
    }
    fgClass := ""
    fgExe   := ""
    fgPid   := 0
    fgTitle := ""
    try fgClass := WinGetClass("ahk_id " fgHwnd)
    try fgExe   := WinGetProcessName("ahk_id " fgHwnd)
    try fgPid   := WinGetPID("ahk_id " fgHwnd)
    try fgTitle := WinGetTitle("ahk_id " fgHwnd)

    if (fgClass = "" || fgClass = "Progman" || fgClass = "WorkerW" || fgClass = "Shell_TrayWnd" || fgClass = "Shell_SecondaryTrayWnd") {
        return { hwnd: fgHwnd, class: fgClass, exe: fgExe, pid: fgPid, title: fgTitle, valid: false }
    }
    return { hwnd: fgHwnd, class: fgClass, exe: fgExe, pid: fgPid, title: fgTitle, valid: true }
}

IsShellWindowClass(cls) {
    return (cls = "" || cls = "Progman" || cls = "WorkerW" || cls = "Shell_TrayWnd" || cls = "Shell_SecondaryTrayWnd")
}

IsWindowBigOnMonitor(hwnd, monIdx) {
    try {
        MonitorGet(monIdx, &ml, &mt, &mr, &mb)
        WinGetPos(&wx, &wy, &ww, &wh, "ahk_id " hwnd)
        return (ww * wh) >= ((mr - ml) * (mb - mt) * 0.02)
    }
    return false
}

GetMonitorOwnerWindows(fgSnap, monCount) {
    stacks := Map()
    done   := Map()
    seen   := Map()
    ownPid := DllCall("GetCurrentProcessId", "UInt")

    AddWin(mi, w) {
        if !stacks.Has(mi) {
            stacks[mi] := []
        }
        stacks[mi].Push(w)
        seen[w.hwnd] := true
        try {
            if (WinGetMinMax("ahk_id " w.hwnd) = 1 || IsWindowFullscreenOnMonitor(w.hwnd, mi)) {
                done[mi] := true
            }
        }
    }

    if (IsObject(fgSnap) && fgSnap.valid && fgSnap.pid != ownPid) {
        fm := GetWindowMonitorIndex(fgSnap.hwnd)
        if (fm > 0) {
            AddWin(fm, { hwnd: fgSnap.hwnd, class: fgSnap.class, exe: fgSnap.exe, pid: fgSnap.pid, title: fgSnap.title, valid: true, isFg: true })
        }
    }

    hwnd  := DllCall("GetTopWindow", "Ptr", 0, "Ptr")
    steps := 0
    while (hwnd && done.Count < monCount && steps < 300) {
        steps += 1
        try {
            if (!seen.Has(hwnd) && DllCall("IsWindowVisible", "Ptr", hwnd, "Int") && !DllCall("IsIconic", "Ptr", hwnd, "Int")) {
                cloaked := 0
                DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hwnd, "UInt", 14, "UInt*", &cloaked, "UInt", 4)
                exStyle := DllCall("GetWindowLongW", "Ptr", hwnd, "Int", -20, "UInt")
                exe := ""
                try exe := WinGetProcessName("ahk_id " hwnd)
                isDiscord := (StrLower(exe) = "discord.exe" || StrLower(exe) = "discordptb.exe" || StrLower(exe) = "discordcanary.exe")
                if (!cloaked && (!(exStyle & 0x80) || isDiscord) && !(exStyle & 0x20) && !(exStyle & 0x08000000)) {
                    mi := GetWindowMonitorIndex(hwnd)
                    if (mi > 0 && !done.Has(mi) && (!stacks.Has(mi) || stacks[mi].Length < 6)) {
                        pid := WinGetPID("ahk_id " hwnd)
                        cls := WinGetClass("ahk_id " hwnd)
                        if (pid != ownPid && !IsShellWindowClass(cls) && IsWindowBigOnMonitor(hwnd, mi)) {
                            AddWin(mi, { hwnd: hwnd, class: cls, exe: exe, pid: pid, title: WinGetTitle("ahk_id " hwnd), valid: true, isFg: false })
                        }
                    }
                }
            }
        }
        hwnd := DllCall("GetWindow", "Ptr", hwnd, "UInt", 2, "Ptr")
    }
    return stacks
}

CtxPriority(ctx) {
    switch ctx {
        case "comp_game":     return 6
        case "live_stream":   return 5
        case "movie_playing": return 4
        case "normal_game":   return 3
        case "movie_paused":  return 2
        default:              return 1
    }
}

IsBrowserMediaOwner(snap, isFs) {
    return GetBrowserOwnerInfo(snap.exe).owners.Has(snap.hwnd)
}


GetBrowserOwnerInfo(exe) {
    static cache := Map(), lastOwner := Map()
    exeLow := StrLower(exe)
    now := A_TickCount
    if (cache.Has(exeLow) && (now - cache[exeLow].tick) <= 500) {
        return cache[exeLow]
    }
    owners := Map()
    topHwnd := 0
    hasExplicit := false
    minimizedVideoTab := false
    for hwnd in WinGetList("ahk_exe " exe) {
        try {
            if !DllCall("IsWindowVisible", "Ptr", hwnd, "Int") {
                continue
            }
            if (WinGetMinMax("ahk_id " hwnd) = -1) {
                if IsKnownVideoTabTitle(WinGetTitle("ahk_id " hwnd)) {
                    minimizedVideoTab := true
                }
                continue
            }
            cloaked := 0
            DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hwnd, "UInt", 14, "UInt*", &cloaked, "UInt", 4)
            if cloaked {
                continue
            }
            WinGetPos(, , &ww, &wh, "ahk_id " hwnd)
            if (ww < 200 || wh < 150) {
                continue
            }
            mi := GetWindowMonitorIndex(hwnd)
            if (mi <= 0) {
                continue
            }
            if !topHwnd {
                topHwnd := hwnd
            }
            if (IsWindowFullscreenOnMonitor(hwnd, mi) || IsKnownVideoTabTitle(WinGetTitle("ahk_id " hwnd))) {
                owners[hwnd] := true
                hasExplicit := true
            }
        }
    }
    hidden := false
    if (QueryGsmtcPlaybackState(exe) != 0) {
        if minimizedVideoTab {
            hidden := true
        } else if (!hasExplicit && lastOwner.Has(exeLow)) {
            lo := lastOwner[exeLow]
            try {
                if ((now - lo.tick) < 1800000 && WinExist("ahk_id " lo.hwnd) && WinGetMinMax("ahk_id " lo.hwnd) = -1) {
                    hidden := true
                }
            }
        }
    }
    if (!hidden && !hasExplicit && topHwnd) {
        owners[topHwnd] := true
    }
    if (!hidden) {
        for h, _ in owners {
            lastOwner[exeLow] := { hwnd: h, tick: now }
            break
        }
    }
    info := { tick: now, owners: owners, hidden: hidden }
    cache[exeLow] := info
    return info
}

ClassifyBrowserContext(snap, monIdx, isFs, isMax) {
    static lastMediaSeen := Map(), lastMediaTitle := Map()
    key  := snap.hwnd
    now  := A_TickCount
    pb   := QueryGsmtcPlaybackState(snap.exe)
    full := (isFs || isMax)

    hasAudio := false
    try hasAudio := HasActiveAudioSession(snap.pid, snap.exe, 200)
    isVideoTab := IsKnownVideoTabTitle(snap.title)

    playing := false
    if (isFs && (pb = 4 || hasAudio)) {
        playing := true
    } else if (isVideoTab && hasAudio && (pb = 4 || pb = 0)) {
        playing := true
    }

    if playing {
        lastMediaSeen[key] := now, lastMediaTitle[key] := snap.title
        if (full && IsWindowCoveredOnMonitor(snap.hwnd, monIdx)) {
            return "desktop"
        }
        return "movie_playing"
    }

    if !full {
        if ((pb = 5 || pb = 3) && isVideoTab) {
            lastMediaSeen[key] := now, lastMediaTitle[key] := snap.title
            return "movie_paused"
        }
        return ""
    }

    if ((pb = 5 || pb = 3) && (isFs || isVideoTab)) {
        lastMediaSeen[key] := now, lastMediaTitle[key] := snap.title
        return "movie_paused"
    }

    if isFs {
        return "movie_paused"
    }
    if (lastMediaSeen.Has(key) && (now - lastMediaSeen[key]) < 1800000 && lastMediaTitle.Has(key) && snap.title = lastMediaTitle[key]) {
        return "movie_paused"
    }
    if isVideoTab {
        return "movie_paused"
    }
    return ""
}


ClassifyWindowContext(snap, monIdx) {
    global Comp_Game_Processes, Media_Player_Processes, Browser_Processes, Never_Dim_On_Share

    exeLow := StrLower(snap.exe)
    isFg   := (snap.HasProp("isFg") && snap.isFg)

    for proc in Comp_Game_Processes {
        if (exeLow = StrLower(proc)) {
            return "comp_game"
        }
    }

    if Never_Dim_On_Share {
        try {
            shareExes := NeverDim.GetActiveShareExes()
            if (shareExes.Has(exeLow) || (exeLow = "applicationframehost.exe" && shareExes.Count > 0)) {
                return "live_stream"
            }
        }
    }

    isMediaApp := false
    for proc in Media_Player_Processes {
        if (exeLow = StrLower(proc)) {
            isMediaApp := true
            break
        }
    }
    isBrowser := false
    for proc in Browser_Processes {
        if (exeLow = StrLower(proc)) {
            isBrowser := true
            break
        }
    }

    isFs  := IsWindowFullscreenOnMonitor(snap.hwnd, monIdx)
    isMax := IsWindowMaximizedOnMonitor(snap.hwnd, monIdx)

    if isBrowser {
        if !IsBrowserMediaOwner(snap, isFs) {
            return "desktop"
        }
        r := ClassifyBrowserContext(snap, monIdx, isFs, isMax)
        if (r != "") {
            return r
        }
        return "desktop"
    }

    if isMediaApp {
        if (!isFs && (snap.title = "Media Player Classic Home Cinema" || snap.title = "MPC-BE")) {
            return "desktop"
        }
        if (exeLow != "applicationframehost.exe" && isFs && !IsWindowExplicitlyPaused(snap.hwnd, snap.exe, snap.title)) {
            return "movie_playing"
        }
        if IsMediaActivelyPlaying(snap.hwnd, snap.pid, snap.exe, snap.title) {
            return "movie_playing"
        }
        if (IsDisplayRequestedByApp() && !IsWindowExplicitlyPaused(snap.hwnd, snap.exe, snap.title)) {
            return "movie_playing"
        }
        if (!isFg && IsWindowCoveredOnMonitor(snap.hwnd, monIdx)) {
            return "desktop"
        }
        return "movie_paused"
    }

    if (isFs && !isBrowser) {
        return "normal_game"
    }
    ; exclusive-fullscreen Direct3D games do not always report a monitor-sized window
    if (isFg && !isBrowser) {
        quns := 0
        if (DllCall("shell32\SHQueryUserNotificationState", "Int*", &quns, "Int") = 0 && quns = 3) {
            return "normal_game"
        }
    }
    return "desktop"
}

GetAllMonitorContexts(fgSnap := "") {
    global Extra_Game_Carryover_Enabled
    static cache := Map(), cacheTick := 0
    if (cache.Count > 0 && (A_TickCount - cacheTick) < 150) {
        return cache
    }

    monCount := GetDetectedMonitorCount()
    priIdx   := MonitorGetPrimary()
    if !IsObject(fgSnap) {
        fgSnap := GetForegroundWindowSnapshot()
    }
    stacks := GetMonitorOwnerWindows(fgSnap, monCount)

    result := Map()
    Loop monCount {
        m := A_Index
        ctx  := "desktop"
        snap := ""
        why  := ""
        if stacks.Has(m) {
            for w in stacks[m] {
                wCtx := "desktop"
                try wCtx := ClassifyWindowContext(w, m)
                catch as err {
                    wCtx := "desktop"
                    why .= "ERR(" w.exe ": " err.Message ") "
                }
                why .= w.exe "=" wCtx " "
                if (CtxPriority(wCtx) > CtxPriority(ctx) || (!IsObject(snap) && wCtx = ctx)) {
                    ctx  := wCtx
                    snap := w
                }
            }
        }
        result[m] := { ctx: ctx, snap: snap, carried: 0, why: Trim(why) }
    }

    if Extra_Game_Carryover_Enabled {
        Loop monCount {
            m := A_Index
            if (m = priIdx || result[m].ctx != "desktop") {
                continue
            }
            src := 0
            for om, info in result {
                if (om != m && info.ctx = "comp_game") {
                    src := om
                    break
                }
            }
            if (src > 0) {
                result[m].ctx := "comp_game"
                result[m].carried := src
                continue
            }
            if IsCompGameRunning() {
                result[m].ctx := "comp_game"
                result[m].carried := -1
                continue
            }
            for om, info in result {
                if (om != m && info.ctx = "normal_game") {
                    src := om
                    break
                }
            }
            if (src > 0) {
                result[m].ctx := "normal_game"
                result[m].carried := src
            }
        }
    }

    cache := result
    cacheTick := A_TickCount
    return cache
}

GetMonitorContextInfo(monIdx, fgSnap := "") {
    all := GetAllMonitorContexts(fgSnap)
    if all.Has(monIdx) {
        return all[monIdx]
    }
    return { ctx: "desktop", snap: "", carried: 0, why: "" }
}

GetMonitorContext(monIdx, fgSnap := "") {
    return GetMonitorContextInfo(monIdx, fgSnap).ctx
}

GetPrimaryContext(snap := "") {
    return GetMonitorContext(MonitorGetPrimary(), snap)
}

GetExtraContext(snap := "") {
    priIdx := MonitorGetPrimary()
    Loop GetDetectedMonitorCount() {
        if (A_Index != priIdx) {
            return GetMonitorContext(A_Index, snap)
        }
    }
    return "desktop"
}

MonCtxSummary() {
    priIdx := MonitorGetPrimary()
    parts := []
    for m, info in GetAllMonitorContexts() {
        if (m != priIdx) {
            parts.Push("M" m ": " FriendlyCtx(info.ctx) (info.why != "" ? " [" info.why "]" : ""))
        }
    }
    out := ""
    for t in parts {
        out .= (out = "" ? "" : ", ") t
    }
    return out = "" ? "none" : out
}

IsMediaActivelyPlaying(hwnd, pid, exeName, cachedTitle := "") {
    static lastPlayingTick := Map()
    key := StrLower(exeName) "_" hwnd
    if IsMediaActivelyPlayingRaw(hwnd, pid, exeName, cachedTitle) {
        lastPlayingTick[key] := A_TickCount
        return true
    }
    if IsWindowExplicitlyPaused(hwnd, exeName, cachedTitle) {
        if lastPlayingTick.Has(key) {
            lastPlayingTick.Delete(key)
        }
        return false
    }
    return lastPlayingTick.Has(key) && (A_TickCount - lastPlayingTick[key]) < 2000
}

IsDisplayRequestedByApp() {
    static lastPollTick := 0, lastTrueTick := 0, lastRaw := false, lastLogged := false
    now := A_TickCount
    if (now - lastPollTick >= 400) {
        lastPollTick := now
        raw := false
        try {
            esState := Buffer(4, 0)
            status := DllCall("powrprof\CallNtPowerInformation", "Int", 16, "Ptr", 0, "UInt", 0, "Ptr", esState.Ptr, "UInt", 4, "Int")
            raw := (status = 0) && ((NumGet(esState, 0, "UInt") & 0x2) != 0)
        }
        lastRaw := raw
        if raw {
            lastTrueTick := now
        }
        held := raw || (now - lastTrueTick) < 2500
        if (held != lastLogged) {
            lastLogged := held
            try DebugLogEvent("Display kept on by an app (ES_DISPLAY_REQUIRED): " (held ? "yes - windowed video counts as playing" : "no"))
        }
    }
    return lastRaw || (now - lastTrueTick) < 2500
}

IsScriptWindowDrag() {
    static gti := Buffer(A_PtrSize = 8 ? 72 : 48, 0)
    NumPut("UInt", gti.Size, gti, 0)
    if !DllCall("GetGUIThreadInfo", "UInt", DllCall("GetCurrentThreadId", "UInt"), "Ptr", gti.Ptr, "Int") {
        return false
    }
    return (NumGet(gti, 4, "UInt") & 0x2) != 0
}

IsWindowDragActive() {
    static gti := Buffer(A_PtrSize = 8 ? 72 : 48, 0)
    NumPut("UInt", gti.Size, gti, 0)
    if !DllCall("GetGUIThreadInfo", "UInt", 0, "Ptr", gti.Ptr, "Int") {
        return false
    }
    return (NumGet(gti, 4, "UInt") & 0x2) != 0
}

GetMoviePlayingMonitorsCached() {
    global LiveStatusFast
    static cachedMons := Map(), lastScanTick := 0
    if (A_TickCount - lastScanTick < (LiveStatusFast ? 500 : 1500)) {
        return cachedMons
    }
    if IsWindowDragActive() {
        return cachedMons
    }
    lastScanTick := A_TickCount
    cachedMons := GetMoviePlayingMonitors()
    return cachedMons
}

GetLiveStreamMonitors() {
    global Never_Dim_On_Share
    streamMons := Map()
    if !Never_Dim_On_Share {
        return streamMons
    }
    shareExes := Map()
    try shareExes := NeverDim.GetActiveShareExes()
    if (shareExes.Count = 0) {
        return streamMons
    }
    for hwnd in WinGetList() {
        try {
            if !DllCall("IsWindowVisible", "Ptr", hwnd, "Int") {
                continue
            }
            cloaked := 0
            DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hwnd, "UInt", 14, "UInt*", &cloaked, "UInt", 4)
            if (cloaked != 0 || WinGetMinMax("ahk_id " hwnd) = -1) {
                continue
            }
            exeLow := StrLower(WinGetProcessName("ahk_id " hwnd))
            if (shareExes.Has(exeLow) || (exeLow = "applicationframehost.exe" && shareExes.Count > 0)) {
                monIdx := GetWindowMonitorIndex(hwnd)
                if (monIdx > 0) {
                    streamMons[monIdx] := true
                }
            }
        }
    }
    return streamMons
}

IsMediaActivelyPlayingRaw(hwnd, pid, exeName, cachedTitle := "") {
    title := ""
    try {
        title := (cachedTitle != "") ? cachedTitle : WinGetTitle("ahk_id " hwnd)
        if (InStr(title, "Paused") || InStr(title, "Stopped")) {
            return false
        }
    }
    st := GetPlayerStatusText(hwnd)
    if (st = "paused" || st = "stopped") {
        return false
    }
    if (st = "playing") {
        return true
    }
    exeLowR := StrLower(exeName)
    if (InStr(exeLowR, "mpc-hc") || InStr(exeLowR, "mpc-be")) {
        return !IsWindowExplicitlyPaused(hwnd, exeName, title)
    }

    gsmtcState := QueryGsmtcPlaybackState(exeName)
    if (gsmtcState = 4) {
        return true
    }
    if (gsmtcState = 5 || gsmtcState = 3) {
        return false
    }

    if IsSilentMediaPlayerActive(hwnd, exeName, title) {
        return true
    }

    return HasActiveAudioSession(pid, exeName)
}

QueryGsmtcPlaybackState(targetExe) {
    return MediaSessionMonitor.PlaybackState(targetExe)
}

class MediaSessionMonitor {
    static Manager := 0
    static Operation := 0
    static AsyncInfo := 0
    static RequestStarted := 0
    static CancelRequested := false
    static Busy := false
    static NextCheck := 0
    static Snapshot := Map()

    static PlaybackState(targetExe) {
        global LiveStatusFast
        now := A_TickCount
        if (!this.Busy && now >= this.NextCheck) {
            this.Busy := true
            try {
                this.Refresh(now, LiveStatusFast ? 300 : 700)
            } catch {
                this.Snapshot := Map()
                this.NextCheck := A_TickCount + 10000
                this.Manager := 0
                this.Operation := 0
                this.AsyncInfo := 0
            } finally {
                this.Busy := false
            }
        }

        target := StrLower(targetExe)
        base := RegExReplace(target, "\.exe$")
        if (target = "") {
            return 0
        }

        state := 0
        for appId, playback in this.Snapshot {
            if (InStr(appId, target)
                || (base != "" && RegExMatch(appId, "(^|[^a-z0-9])\Q" base "\E([^a-z0-9]|$)"))
                || (base = "msedge" && RegExMatch(appId, "(^|[^a-z0-9])edge([^a-z0-9]|$)"))
                || (base = "stremio" && InStr(appId, "stremio"))) {
                if (playback = 4) {
                    return 4
                }
                state := playback
            }
        }
        return state
    }

    static Refresh(now, interval) {
        this.NextCheck := now + interval
        if this.Manager {
            this.Snapshot := this.ReadSessions()
            return
        }

        if !this.Operation {
            this.StartRequest(now)
            return
        }

        status := 0
        ComCall(7, this.AsyncInfo, "Int*", &status)
        if (status = 0) {
            if (!this.CancelRequested && now - this.RequestStarted >= 15000) {
                this.CancelRequested := true
                try ComCall(9, this.AsyncInfo)
            }
            return
        }

        try {
            if (status = 1) {
                ComCall(8, this.Operation, "Ptr*", &manager := 0)
                this.Manager := ComValue(13, manager, 1)
            }
        } finally {
            try ComCall(10, this.AsyncInfo)
            this.AsyncInfo := 0
            this.Operation := 0
        }

        if this.Manager {
            this.Snapshot := this.ReadSessions()
        } else {
            this.NextCheck := now + 10000
        }
    }

    static StartRequest(now) {
        className := "Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager"
        factoryId := Buffer(16)
        asyncInfoId := Buffer(16)
        DllCall("ole32\CLSIDFromString", "WStr", "{2050c4ee-11a0-57de-aed7-c97c70338245}", "Ptr", factoryId, "HRESULT")
        DllCall("ole32\CLSIDFromString", "WStr", "{00000036-0000-0000-C000-000000000046}", "Ptr", asyncInfoId, "HRESULT")
        DllCall("combase\WindowsCreateString", "WStr", className, "UInt", StrLen(className), "Ptr*", &hClass := 0, "HRESULT")
        try {
            DllCall("combase\RoGetActivationFactory", "Ptr", hClass, "Ptr", factoryId, "Ptr*", &pFactory := 0, "HRESULT")
            factory := ComValue(13, pFactory, 1)
            ComCall(6, factory, "Ptr*", &pOperation := 0)
            if !pOperation {
                throw Error("No media session request")
            }
            this.Operation := ComValue(13, pOperation, 1)
            this.RequestStarted := now
            this.CancelRequested := false
            try {
                ComCall(0, this.Operation, "Ptr", asyncInfoId, "Ptr*", &pAsyncInfo := 0)
                this.AsyncInfo := ComValue(13, pAsyncInfo, 1)
            } catch {
                this.Operation := 0
                this.AsyncInfo := 0
                this.NextCheck := now + 60000    ; try again later instead of giving up for good
            }
        } finally {
            DllCall("combase\WindowsDeleteString", "Ptr", hClass)
        }
    }

    static ReadSessions() {
        result := Map()
        ComCall(7, this.Manager, "Ptr*", &pSessions := 0)
        if !pSessions {
            return result
        }
        sessions := ComValue(13, pSessions, 1)
        ComCall(7, sessions, "UInt*", &count := 0)
        Loop count {
            try {
                ComCall(6, sessions, "UInt", A_Index - 1, "Ptr*", &pSession := 0)
                if !pSession {
                    continue
                }
                session := ComValue(13, pSession, 1)
                ComCall(6, session, "Ptr*", &hAppId := 0)
                if !hAppId {
                    continue
                }
                try {
                    raw := DllCall("combase\WindowsGetStringRawBuffer", "Ptr", hAppId, "UInt*", &length := 0, "Ptr")
                    appId := raw && length ? StrLower(StrGet(raw, length, "UTF-16")) : ""
                } finally {
                    DllCall("combase\WindowsDeleteString", "Ptr", hAppId)
                }
                if (appId = "" || result.Get(appId, 0) = 4) {
                    continue
                }
                ComCall(9, session, "Ptr*", &pInfo := 0)
                if !pInfo {
                    continue
                }
                info := ComValue(13, pInfo, 1)
                ComCall(7, info, "Int*", &status := 0)
                if (status = 4 || status = 5 || status = 3) {
                    result[appId] := status
                }
            }
        }
        return result
    }

    static Shutdown() {
        this.NextCheck := 0x7FFFFFFFFFFFFFFF
        this.Snapshot := Map()
        if this.AsyncInfo {
            try {
                ComCall(7, this.AsyncInfo, "Int*", &status := 0)
                if (status = 0) {
                    ComCall(9, this.AsyncInfo)
                } else {
                    ComCall(10, this.AsyncInfo)
                }
            }
        }
        this.AsyncInfo := 0
        this.Operation := 0
        this.Manager := 0
    }
}

IsSilentMediaPlayerActive(hwnd, exeName, title) {
    exeLow := StrLower(exeName)
    if (InStr(exeLow, "mpc-hc") || InStr(exeLow, "mpc-be")) {
        try {
            for ctrl in WinGetControls("ahk_id " hwnd) {
                if InStr(ctrl, "Static") {
                    txt := ControlGetText(ctrl, "ahk_id " hwnd)
                    if (txt = "Playing" || InStr(txt, "Playing")) {
                        return true
                    }
                }
            }
        }
        return (title != "" && title != "Media Player Classic Home Cinema" && title != "MPC-BE")
    }
    if (exeLow = "vlc.exe") {
        return (InStr(title, " - VLC media player") && title != "VLC media player")
    }
    if (exeLow = "mpv.exe") {
        return (InStr(title, " - mpv") && title != "mpv")
    }
    return false
}

HasActiveAudioSession(targetPid, targetExe, maxAgeMs := 800) {
    static audioCache := Map(), enumerator := 0
    cacheKey := targetPid "_" StrLower(targetExe)
    now := A_TickCount
    if (audioCache.Has(cacheKey) && (now - audioCache[cacheKey].tick) < maxAgeMs) {
        return audioCache[cacheKey].active
    }
    isActive := false

    try {
        if !enumerator {
            enumerator := ComObject("{BCDE0395-E52F-467C-8E3D-C4579291692E}", "{A95664D2-9614-4F35-A746-DE8DB63617E6}")
        }
        devices := ComValue(13, 0)
        ComCall(3, enumerator, "UInt", 0, "UInt", 1, "Ptr*", devices)
        count := 0
        ComCall(3, devices, "UInt*", &count)
        targetExeLow := StrLower(targetExe)
        Loop count {
            try {
                device := ComValue(13, 0)
                ComCall(4, devices, "UInt", A_Index - 1, "Ptr*", device)
                if HasActiveAudioSessionOnDevice(device, targetPid, targetExeLow) {
                    isActive := true
                    break
                }
            }
        }
    } catch {
        enumerator := 0
    }
    if (audioCache.Count >= 128 && !audioCache.Has(cacheKey)) {
        audioCache.Clear()
    }
    audioCache[cacheKey] := { tick: now, active: isActive }
    return isActive
}

HasActiveAudioSessionOnDevice(device, targetPid, targetExeLow) {
    iidMgr2 := Buffer(16, 0)
    DllCall("ole32\CLSIDFromString", "Str", "{77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F}", "Ptr", iidMgr2.Ptr)
    manager := ComValue(13, 0)
    ComCall(3, device, "Ptr", iidMgr2.Ptr, "UInt", 23, "Ptr", 0, "Ptr*", manager)

    sessions := ComValue(13, 0)
    ComCall(5, manager, "Ptr*", sessions)
    count := 0
    ComCall(3, sessions, "Int*", &count)
    Loop count {
        try {
            session := ComValue(13, 0)
            ComCall(4, sessions, "Int", A_Index - 1, "Ptr*", session)
            state := 0
            ComCall(3, session, "Int*", &state)
            if (state != 1) {
                continue
            }

            session2 := ComObjQuery(session, "{BFB7FF88-7239-4FC9-8FA2-07C950BE9C6D}")
            pid := 0
            ComCall(14, session2, "UInt*", &pid)
            if (pid = 0 || pid != targetPid) {
                exe := ""
                if (pid > 0) {
                    try exe := StrLower(ProcessGetName(pid))
                }
                if (exe = "" || (exe != targetExeLow && !(targetExeLow = "stremio.exe" && exe = "stremio-runtime.exe"))) {
                    continue
                }
            }

            try meter := ComObjQuery(session, "{C02216F6-8C67-4B5B-9D00-D008E73E0064}")
            catch {
                return true
            }
            peak := 0.0
            ComCall(3, meter, "Float*", &peak)
            if (peak > 0.0001) {
                return true
            }
        }
    }
    return false
}

IsWindowFullscreenOnMonitor(hwnd, monIndex) {
    if !hwnd || !WinExist("ahk_id " hwnd)
        return false

    try {
        if (WinGetMinMax(hwnd) = -1)
            return false

        MonitorGet(monIndex, &mLeft, &mTop, &mRight, &mBottom)
        monW := mRight - mLeft
        monH := mBottom - mTop

        WinGetPos(&wX, &wY, &wW, &wH, hwnd)

        cX := wX + (wW // 2)
        cY := wY + (wH // 2)
        if (cX < mLeft || cX >= mRight || cY < mTop || cY >= mBottom)
            return false

        return (Abs(wW - monW) <= 2 && Abs(wH - monH) <= 2)
    } catch {
        return false
    }
}

IsWindowMaximizedOnMonitor(hwnd, monIdx) {
    try {
        if (WinGetMinMax("ahk_id " hwnd) != 1) {
            return false
        }
        MonitorGetWorkArea(monIdx, &mLeft, &mTop, &mRight, &mBottom)
        WinGetPos(&wx, &wy, &ww, &wh, "ahk_id " hwnd)
        cx := wx + (ww // 2)
        cy := wy + (wh // 2)
        return (cx >= mLeft && cx < mRight && cy >= mTop && cy < mBottom)
    }
    return false
}

GetPlayerStatusText(hwnd, onlyVisible := true) {
    try {
        for ctrl in WinGetControls("ahk_id " hwnd) {
            if InStr(ctrl, "Static") {
                try {
                    if (onlyVisible && !DllCall("IsWindowVisible", "Ptr", ControlGetHwnd(ctrl, "ahk_id " hwnd), "Int")) {
                        continue
                    }
                }
                txt := ControlGetText(ctrl, "ahk_id " hwnd)
                if (txt = "Paused" || InStr(txt, "Paused")) {
                    return "paused"
                }
                if (txt = "Stopped") {
                    return "stopped"
                }
                if (txt = "Playing" || InStr(txt, "Playing")) {
                    return "playing"
                }
            }
        }
    }
    return ""
}

IsWindowExplicitlyPaused(hwnd, exeName, cachedTitle := "") {
    title := ""
    try title := (cachedTitle != "") ? cachedTitle : WinGetTitle("ahk_id " hwnd)
    if (InStr(title, "Paused") || InStr(title, "Stopped")) {
        return true
    }
    st := GetPlayerStatusText(hwnd)
    if (st = "paused" || st = "stopped") {
        return true
    }
    if (st = "playing") {
        return false
    }
    gsmtc := QueryGsmtcPlaybackState(exeName)
    exeLow := StrLower(exeName)
    if (InStr(exeLow, "mpc-hc") || InStr(exeLow, "mpc-be")) {
        static lastSignalTick := Map()
        key := hwnd
        audioOn := false
        try audioOn := HasActiveAudioSession(WinGetPID("ahk_id " hwnd), exeName, 150)
        hiddenSt := ""
        try hiddenSt := GetPlayerStatusText(hwnd, false)
        labelPaused := ((hiddenSt = "paused" || hiddenSt = "stopped") && gsmtc != 4 && !audioOn)
        if (gsmtc = 4 || audioOn) {
            lastSignalTick[key] := A_TickCount
        } else if ((gsmtc = 5 || labelPaused) && lastSignalTick.Has(key)) {
            lastSignalTick.Delete(key)
        }
        held := lastSignalTick.Has(key) && (A_TickCount - lastSignalTick[key]) < 1500
        paused := (gsmtc = 5) || labelPaused || !(gsmtc = 4 || audioOn || held)
        try MpcDebugLog(hwnd, title, st, gsmtc, audioOn, held, paused)
        return paused
    }
    return (gsmtc = 5 || gsmtc = 3)
}

MpcDebugLog(hwnd, title, st, gsmtc, audioOn, held, paused) {
    static lastSig := "", lastTick := 0
    labels := ""
    try {
        for ctrl in WinGetControls("ahk_id " hwnd) {
            if InStr(ctrl, "Static") {
                vis := 0
                try vis := DllCall("IsWindowVisible", "Ptr", ControlGetHwnd(ctrl, "ahk_id " hwnd), "Int")
                txt := ""
                try txt := ControlGetText(ctrl, "ahk_id " hwnd)
                txt := SubStr(StrReplace(StrReplace(txt, "`r"), "`n", " "), 1, 30)
                if (txt != "") {
                    labels .= ctrl (vis ? "[shown]" : "[hidden]") "='" txt "' "
                }
            }
        }
    }
    sig := (paused ? "PAUSED" : "PLAYING") "|st=" st "|gsmtc=" gsmtc "|audio=" audioOn "|held=" held "|" labels
    if (sig = lastSig || (A_TickCount - lastTick) < 500) {
        return
    }
    lastSig := sig
    lastTick := A_TickCount
    try DebugLogEvent("MPC signals: result=" (paused ? "PAUSED" : "PLAYING") " | statusLabel=" (st = "" ? "none" : st) " | mediaSession=" gsmtc " (4=playing 5=paused 3=stopped 0=unknown) | audibleAudio=" (audioOn ? "yes" : "no") " | 4sHold=" (held ? "yes" : "no") " | displayRequested=" (IsDisplayRequestedByApp() ? "yes" : "no"))
}

GetWindowMonitorIndex(hwnd) {
    try {
        WinGetPos(&wx, &wy, &ww, &wh, "ahk_id " hwnd)
        if (ww <= 0 || wh <= 0) {
            return 0
        }
        cx := wx + (ww // 2)
        cy := wy + (wh // 2)
        monCount := GetDetectedMonitorCount()
        Loop monCount {
            MonitorGet(A_Index, &mL, &mT, &mR, &mB)
            if (cx >= mL && cx < mR && cy >= mT && cy < mB) {
                return A_Index
            }
        }
        bestMon := 0
        bestArea := 0
        Loop monCount {
            MonitorGet(A_Index, &mL, &mT, &mR, &mB)
            ix1 := Max(wx, mL)
            iy1 := Max(wy, mT)
            ix2 := Min(wx + ww, mR)
            iy2 := Min(wy + wh, mB)
            if (ix2 > ix1 && iy2 > iy1) {
                area := (ix2 - ix1) * (iy2 - iy1)
                if (area > bestArea) {
                    bestArea := area
                    bestMon := A_Index
                }
            }
        }
        return bestMon
    }
    return 0
}

IsKnownVideoTabTitle(title) {
    static sites := "YouTube|Twitch|Netflix|Prime Video|Disney\+|Crunchyroll|Plex|Jellyfin|Emby|Vimeo|Bilibili|Dailymotion|Hulu"
    static pat := "i)(?<![a-z0-9])(" sites ")(?![a-z0-9])"
    static onlySite := "i)^\s*(" sites ")\s*$"
    static browserTail := "i)\s+[-\x{2013}\x{2014}]\s+(Brave|Google Chrome|Chromium|Microsoft Edge|Mozilla Firefox|Firefox|Opera GX|Opera|Vivaldi|Arc|Zen)\s*$"
    t := RegExReplace(title, browserTail)
    ; "Max" and "Kick" are ordinary words: only accept them as the site suffix of a title
    if (!RegExMatch(t, pat) && !RegExMatch(t, "i)(?:\s[-|\x{2022}\x{00B7}\x{2013}\x{2014}]|\son)\s+(Max|Kick)\s*$")) {
        return false
    }
    t := RegExReplace(t, "^\(\d+\)\s*")
    if RegExMatch(t, onlySite) {
        return false
    }
    return true
}

IsWindowCoveredOnMonitor(targetHwnd, monIdx) {
    if (!targetHwnd || !WinExist("ahk_id " targetHwnd)) {
        return false
    }

    tX := 0, tY := 0, tW := 0, tH := 0
    try {
        WinGetPos(&tX, &tY, &tW, &tH, "ahk_id " targetHwnd)
    } catch {
        return false
    }
    if (tW <= 0 || tH <= 0) {
        return false
    }

    tRight  := tX + tW
    tBottom := tY + tH
    tArea   := tW * tH
    ownPid  := DllCall("GetCurrentProcessId", "UInt")

    hCur := DllCall("GetTopWindow", "Ptr", 0, "Ptr")
    while (hCur && hCur != targetHwnd) {
        if (hCur != A_ScriptHwnd && DllCall("IsWindowVisible", "Ptr", hCur, "Int")) {
            cloaked := 0
            DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hCur, "UInt", 14, "Int*", &cloaked, "UInt", 4)
            minMax := 0
            try minMax := WinGetMinMax("ahk_id " hCur)
            catch {
                minMax := -1
            }
            if (cloaked = 0 && minMax != -1) {
                exStyle := DllCall("GetWindowLongW", "Ptr", hCur, "Int", -20, "UInt")
                if !(exStyle & 0x20) && !(exStyle & 0x80) {
                    cCls := ""
                    try cCls := WinGetClass("ahk_id " hCur)
                    cPid := 0
                    DllCall("GetWindowThreadProcessId", "Ptr", hCur, "UInt*", &cPid, "UInt")
                    if (cPid != ownPid && !IsShellWindowClass(cCls)) {
                        oX := 0, oY := 0, oW := 0, oH := 0
                        try {
                            WinGetPos(&oX, &oY, &oW, &oH, "ahk_id " hCur)
                        } catch {
                            oW := 0
                            oH := 0
                        }
                        if (oW > 0 && oH > 0) {
                            oRight  := oX + oW
                            oBottom := oY + oH
                            ovLeft   := Max(tX, oX)
                            ovTop    := Max(tY, oY)
                            ovRight  := Min(tRight, oRight)
                            ovBottom := Min(tBottom, oBottom)
                            if (ovRight > ovLeft && ovBottom > ovTop && ((ovRight - ovLeft) * (ovBottom - ovTop)) * 2 >= tArea) {
                                return true
                            }
                        }
                    }
                }
            }
        }
        hCur := DllCall("GetWindow", "Ptr", hCur, "UInt", 2, "Ptr")
    }
    return false
}

GetMoviePlayingMonitors() {
    global Media_Player_Processes, Browser_Processes
    activeMons := Map()
    monCount := GetDetectedMonitorCount()
    gsmtcCache := Map()
    browserWindows := Map()

    checkGsmtc := (exe) => (
        gsmtcCache.Has(exe)
            ? gsmtcCache[exe]
            : (gsmtcCache[exe] := QueryGsmtcPlaybackState(exe))
    )

    for hwnd in WinGetList() {
        try {
            if !DllCall("IsWindowVisible", "Ptr", hwnd, "Int") {
                continue
            }
            cloaked := 0
            DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hwnd, "UInt", 14, "UInt*", &cloaked, "UInt", 4)
            if (cloaked != 0) {
                continue
            }
            if (WinGetMinMax("ahk_id " hwnd) = -1) {
                continue
            }
            exe := WinGetProcessName("ahk_id " hwnd)
            if (exe = "") {
                continue
            }
            exeLow := StrLower(exe)

            isMedia := false
            for proc in Media_Player_Processes {
                if (exeLow = StrLower(proc)) {
                    isMedia := true
                    break
                }
            }

            if isMedia {
                if (exeLow = "applicationframehost.exe") {
                    pid := WinGetPID("ahk_id " hwnd)
                    if (checkGsmtc(exe) = 4 || HasActiveAudioSession(pid, exe)) {
                        monIdx := GetWindowMonitorIndex(hwnd)
                        if (monIdx > 0) {
                            activeMons[monIdx] := true
                        }
                    }
                    continue
                }
                title := WinGetTitle("ahk_id " hwnd)
                if (title = "" || title = "Media Player Classic Home Cinema" || title = "MPC-BE" || title = "VLC media player" || title = "mpv") {
                    continue
                }
                if IsWindowExplicitlyPaused(hwnd, exe, title) {
                    continue
                }
                fsMon := 0
                Loop monCount {
                    if IsWindowFullscreenOnMonitor(hwnd, A_Index) {
                        fsMon := A_Index
                        break
                    }
                }
                if (fsMon > 0) {
                    activeMons[fsMon] := true
                    continue
                }
                pid := WinGetPID("ahk_id " hwnd)
                if IsMediaActivelyPlaying(hwnd, pid, exe, title) {
                    monIdx := GetWindowMonitorIndex(hwnd)
                    if (monIdx > 0) {
                        activeMons[monIdx] := true
                    }
                }
                continue
            }

            isBrowser := false
            for proc in Browser_Processes {
                if (exeLow = StrLower(proc)) {
                    isBrowser := true
                    break
                }
            }

            if isBrowser {
                if !browserWindows.Has(exeLow) {
                    browserWindows[exeLow] := []
                }
                fsMon := 0
                Loop monCount {
                    if IsWindowFullscreenOnMonitor(hwnd, A_Index) {
                        fsMon := A_Index
                        break
                    }
                }
                browserWindows[exeLow].Push({
                    hwnd: hwnd,
                    exe: exe,
                    title: WinGetTitle("ahk_id " hwnd),
                    fsMon: fsMon,
                    monIdx: (fsMon > 0) ? fsMon : GetWindowMonitorIndex(hwnd)
                })
            }
        }
    }

    for exeLow, winList in browserWindows {
        if (winList.Length = 0) {
            continue
        }
        repExe := winList[1].exe
        pb := checkGsmtc(repExe)

        isMediaExe := false
        for mProc in Media_Player_Processes {
            if (StrLower(repExe) = StrLower(mProc)) {
                isMediaExe := true
                break
            }
        }

        if isMediaExe {
            for w in winList {
                if (w.monIdx > 0 && WinGetMinMax("ahk_id " w.hwnd) = 0 && !IsWindowFullscreenOnMonitor(w.hwnd, w.monIdx)) {
                    wPid := 0
                    try wPid := WinGetPID("ahk_id " w.hwnd)
                    if (pb = 4 || (wPid > 0 && HasActiveAudioSession(wPid, w.exe))) {
                        activeMons[w.monIdx] := true
                    }
                }
            }
            continue
        }

        playing := false
        for w in winList {
            if (w.monIdx > 0 && WinExist("ahk_id " w.hwnd)) {
                try {
                    wPid := WinGetPID("ahk_id " w.hwnd)
                    hasAud := (wPid > 0 && HasActiveAudioSession(wPid, w.exe, 200))
                    if (w.fsMon > 0 && (pb = 4 || hasAud)) {
                        playing := true
                        break
                    }
                    if (IsKnownVideoTabTitle(w.title) && hasAud && (pb = 4 || pb = 0)) {
                        playing := true
                        break
                    }
                }
            }
        }
        if playing {
            for w in winList {
                if (w.monIdx > 0 && (w.fsMon > 0 || IsKnownVideoTabTitle(w.title)) && WinExist("ahk_id " w.hwnd)) {
                    try {
                        isMaxOrFs := (WinGetMinMax("ahk_id " w.hwnd) = 1 || IsWindowFullscreenOnMonitor(w.hwnd, w.monIdx))
                        if (!isMaxOrFs || !IsWindowCoveredOnMonitor(w.hwnd, w.monIdx)) {
                            activeMons[w.monIdx] := true
                        }
                    }
                }
            }
        }
    }

    return activeMons
}

IsCompGameRunning() {
    global cachedCompRunning, lastCompCheckTick, Comp_Game_Processes
    if (A_TickCount - lastCompCheckTick < 1000) {
        return cachedCompRunning
    }
    lastCompCheckTick := A_TickCount

    for proc in Comp_Game_Processes {
        if ProcessExist(proc) {
            cachedCompRunning := true
            return true
        }
    }
    cachedCompRunning := false
    return false
}

IsCompGameOnMonitor(mon) {
    if !IsCompGameRunning() {
        return false
    }
    try {
        info := GetMonitorContextInfo(mon)
        return (info.ctx = "comp_game" && info.carried = 0)
    }
    return false
}
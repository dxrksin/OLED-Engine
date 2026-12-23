; ==============================================================================
; Apps.ahk - The Apps tab of the Settings window: every .exe list in one place
; ==============================================================================

BuildAppsTab(g, tabs, lay, appsTabIdx) {
    global UI_Dark_Mode, Comp_Game_Auto_SDR_Enabled, Comp_Games_List, Excluded_Processes_List, Never_Dim_On_Share
    tabs.UseTab(appsTabIdx)
    trayBtnX := lay.ix                  ; left column: labels and buttons
    listX := lay.ix + 110 + 10          ; wide column: the text boxes
    leftW := lay.ir - listX

   boxCompGames := AddSectionBox(g, lay.bx, 148, lay.bw, 144, "Competitive Games (.exe)", UI_Dark_Mode)
    tipCompGames := "Executable names treated as Competitive Games for longer idle delays, automatic SDR switching, and automatically disabling debug logging at startup (if you re-enable debug logging manually, it stays on for that session)."
    RegisterGroupTitleTip(boxCompGames, 180, tipCompGames)
    edtCompGames := g.AddEdit("x" listX " y170 w" leftW " h66 Multi", Comp_Games_List)
    tCompLbl := g.AddText("x" trayBtnX " y170 w110 h18 +0x200", "Games")
    btnPickComp := g.AddButton("x" trayBtnX " y192 w110 h25", "+ Add running")
    StyleControlTheme(tCompLbl, UI_Dark_Mode)
    StyleControlTheme(btnPickComp, UI_Dark_Mode)
    RegisterTip(btnPickComp, "Pick a running app and add it to the Competitive Games list (the same running-process list as in App Automation).")
    btnPickComp.OnEvent("Click", (*) => OpenProcessPicker("GeneralCompGames", (exe) => GeneralAppendExe(edtCompGames, exe)))
    StyleControlTheme(edtCompGames, UI_Dark_Mode)
    RegisterTip(edtCompGames, "Comma-separated .exe names treated as Competitive Games for longer idle timers, automatic SDR switching, and automatically disabling debug logging at startup.")
    edtCompGames.OnEvent("Change", MarkSettingsDirty)

    AddSectionBox(g, lay.bx, 522, lay.bw, 142, "Never Dim Apps (.exe)", UI_Dark_Mode)
    edtExcludedProcs := g.AddEdit("x" listX " y544 w" leftW " h58 Multi", Excluded_Processes_List)
    StyleControlTheme(edtExcludedProcs, UI_Dark_Mode)
    RegisterTip(edtExcludedProcs, "Comma-separated .exe names (e.g. obs64.exe, Zoom.exe). Add :F :M :W :B :N after a name to limit when it counts (F=Fullscreen, M=Maximized, W=Windowed, B=Background, N=Minimized/tray), e.g. game.exe:F. Use :- to switch a rule off. Use the Choose button for a visual picker.")
    edtExcludedProcs.OnEvent("Change", MarkSettingsDirty)
    btnNeverDimPick := g.AddButton("x" trayBtnX " y544 w110 h25", "Choose")
    StyleControlTheme(btnNeverDimPick, UI_Dark_Mode)
    RegisterTip(btnNeverDimPick, "Pick running apps and choose when each one keeps the screen from dimming.")
    btnNeverDimPick.OnEvent("Click", (*) => NeverDim.Open(edtExcludedProcs))
    btnNeverDimReset := g.AddButton("x" trayBtnX " y574 w110 h25", "Reset")
    StyleControlTheme(btnNeverDimReset, UI_Dark_Mode)
    RegisterTip(btnNeverDimReset, "Clears the whole Never Dim Apps list. Nothing is saved until you press Apply / Save.")
    btnNeverDimReset.OnEvent("Click", (*) => (edtExcludedProcs.Value := "", MarkSettingsDirty()))
    chkShareNever := g.AddCheckbox("x" listX " y632 w" leftW " h24 Checked" Never_Dim_On_Share, "Never dim during screen share / live stream")
    StyleControlTheme(chkShareNever, UI_Dark_Mode)
    RegisterTip(chkShareNever, "When a call app (Discord, Root, Teams, Zoom, ...) goes fullscreen, or any app is sharing your screen or live streaming, the screens stay awake so the share never goes black. Live Status shows which app. Takes effect with Apply.")
    chkShareNever.OnEvent("Click", MarkSettingsDirty)

    boxMediaBrowsers := AddSectionBox(g, lay.bx, 300, lay.bw, 214, "Video Players && Browsers (.exe)", UI_Dark_Mode)
    tipMediaBrowsers := "Tells OLED Engine which apps count as 'watching a video', so the screen isn't dimmed while you watch.`n`n"
        . "Players: when one of these is the active window, OLED Engine checks whether it is playing. Playing = no dimming; paused = your 'Paused' idle delay is used.`n"
        . "Browsers: for streaming in a tab (YouTube, Netflix...). Playing media counts as a movie; paused while fullscreen or maximized uses the 'Paused' delay.`n`n"
        . "Add the .exe name of any player or browser that is missing. Leave a box blank to use the built-in list."
    RegisterGroupTitleTip(boxMediaBrowsers, 250, tipMediaBrowsers)
    edtMediaPlayers := g.AddEdit("x" listX " y322 w" leftW " h66 Multi", GetMediaPlayersListText())
    tMediaLbl := g.AddText("x" trayBtnX " y322 w110 h18 +0x200", "Players")
    btnPickPlayer := g.AddButton("x" trayBtnX " y342 w110 h24", "+ Add running")
    StyleControlTheme(btnPickPlayer, UI_Dark_Mode)
    RegisterTip(btnPickPlayer, "Pick a running app and add it to the Players list (the same running-process list as in App Automation).")
    btnPickPlayer.OnEvent("Click", (*) => OpenProcessPicker("GeneralPlayers", (exe) => GeneralAppendExe(edtMediaPlayers, exe)))
    edtBrowsers := g.AddEdit("x" listX " y416 w" leftW " h66 Multi", GetBrowsersListText())
    tBrowserLbl := g.AddText("x" trayBtnX " y416 w110 h18 +0x200", "Browsers")
    btnPickBrowser := g.AddButton("x" trayBtnX " y436 w110 h24", "+ Add running")
    StyleControlTheme(btnPickBrowser, UI_Dark_Mode)
    RegisterTip(btnPickBrowser, "Pick a running app and add it to the Browsers list (the same running-process list as in App Automation).")
    btnPickBrowser.OnEvent("Click", (*) => OpenProcessPicker("GeneralBrowsers", (exe) => GeneralAppendExe(edtBrowsers, exe)))
    for c in [tMediaLbl, edtMediaPlayers, tBrowserLbl, edtBrowsers] {
        StyleControlTheme(c, UI_Dark_Mode)
    }
    RegisterTip(edtMediaPlayers, "Comma-separated .exe names recognized as video players (used for the paused-movie timer). Leave blank to use the built-in list.")
    RegisterTip(edtBrowsers, "Comma-separated .exe names recognized as browsers (used for fullscreen video detection). Leave blank to use the built-in list.")
    edtMediaPlayers.OnEvent("Change", MarkSettingsDirty)
    edtBrowsers.OnEvent("Change", MarkSettingsDirty)

    ; Auto-SDR: one switch per monitor (moved here from the monitor tabs)
    tSdr := g.AddText("x" trayBtnX " y264 w110 h20 +0x200", "Auto-SDR")
    StyleControlTheme(tSdr, UI_Dark_Mode)
    compSdr := Map()
    priIdx := MonitorGetPrimary()
    monCount := MonitorGetCount()
    step := Min(130, leftW // monCount)
    Loop monCount {
        hdr := GetMonitorHdrInfo(A_Index).supported
        on := hdr && (A_Index = priIdx ? Comp_Game_Auto_SDR_Enabled : GetExtraMonSetting(A_Index, "CompAutoSdr"))
        chk := g.AddCheckbox("x" (listX + (A_Index - 1) * step) " y264 w" (step - 8) " h20 Checked" on, "Monitor " A_Index)
        StyleControlTheme(chk, UI_Dark_Mode)
        chk.Enabled := hdr
        chk.OnEvent("Click", MarkSettingsDirty)
        RegisterTip(chk, hdr ? "Switches Monitor " A_Index " from HDR to SDR when a game from the Competitive Games list starts." : "Monitor " A_Index " does not support HDR.")
        compSdr[A_Index] := chk
    }

    ; live readout under each list
    counts := []
    for item in [[edtCompGames, 240], [edtMediaPlayers, 392], [edtBrowsers, 486], [edtExcludedProcs, 608]] {
        c := g.AddText("x" (listX + 16) " y" item[2] " w" (leftW - 16) " h18 +0x100", "")
        StyleControlTheme(c, UI_Dark_Mode, true)
        counts.Push({edit: item[1], text: c, dot: GeneralAddIndicator(g, listX + 2, item[2] + 5, 8, 8)})
    }
    for item in [[edtCompGames, 220], [edtMediaPlayers, 370], [edtBrowsers, 464]] {
        b := g.AddButton("x" trayBtnX " y" item[2] " w110 h24", "Sort A–Z")
        StyleControlTheme(b, UI_Dark_Mode)
        RegisterTip(b, "Sorts the names, switching between A to Z and Z to A, and removes duplicates. Nothing is saved until you press Apply / Save.")
        b.OnEvent("Click", AppsSortHandler(item[1]))
    }

    ; hero: same layout as the General tab
    AddSectionBox(g, lay.bx, 44, lay.bw, 96, "Your Apps", UI_Dark_Mode)
    summary := g.AddText("x" (lay.ix + 18) " y66 w" (lay.iw - 18) " h22 +0x100", "")
    StyleControlTheme(summary, UI_Dark_Mode)
    summary.SetFont("s10.5 w600", "Segoe UI")
    tileW := (lay.iw - 18) // 3
    tiles := []
    for i, caption in ["Apps listed", "Running now", "Competitive games"] {
        x := lay.ix + 18 + (i - 1) * tileW
        v := g.AddText("x" x " y90 w" (tileW - 8) " h24", "")
        StyleControlTheme(v, UI_Dark_Mode)
        v.SetFont("s12 w600", "Segoe UI")
        c := g.AddText("x" x " y114 w" (tileW - 8) " h19", caption)
        StyleControlTheme(c, UI_Dark_Mode, true)
        tiles.Push(v)
    }
    summaryBar := GeneralAddIndicator(g, lay.ix, 68, 4, 64)
    AppsLiveStart(counts, {text: summary, bar: summaryBar, tiles: tiles})

    return {chkShareNever: chkShareNever, edtBrowsers: edtBrowsers, edtCompGames: edtCompGames
        , edtExcludedProcs: edtExcludedProcs, edtMediaPlayers: edtMediaPlayers, compSdr: compSdr}
}

GeneralAppendExe(edt, exe) {
    exe := Trim(exe)
    if (exe = "") {
        return
    }
    cur := Trim(edt.Value, " `t`r`n,")
    for item in StrSplit(cur, [",", "`n"], " `t`r") {
        if (StrLower(item) = StrLower(exe)) {
            return
        }
    }
    edt.Value := (cur = "") ? exe : (cur ", " exe)
    MarkSettingsDirty()
}

; Refreshes the "listed / running now" lines every 2 s; stops by itself once Settings is closed
AppsLiveStart(counts, summary) {
    static timer := 0
    if timer {
        SetTimer(timer, 0)
    }
    timer := () => AppsLiveTick(counts, summary, timer)
    SetTimer(timer, 500)    ; [apps-perf] a cheap visibility check; the process list is read at most every 2 s
    AppsLiveTick(counts, summary, timer, true)
}

AppsLiveTick(counts, summary, timer, force := false) {
    static lastRun := 0, wasShown := false
    try {
        ; [apps-perf] the control itself is hidden while another tab is open or Settings is closed
        shown := DllCall("IsWindowVisible", "Ptr", counts[1].text.Hwnd)
        justOpened := shown && !wasShown
        wasShown := shown
        if !force && (!shown || (!justOpened && A_TickCount - lastRun < 2000)) {
            return
        }
        lastRun := A_TickCount
        procs := AppsRunningNames()    ; [apps-perf] one read of the process list for all names
        allListed := 0, allRunning := 0
        for item in counts {
            total := 0, live := 0
            running := ""
            for name in StrSplit(item.edit.Value, [",", "`n"], " `t`r") {
                name := RegExReplace(name, ":.*$")    ; drop Never Dim flags such as :F
                if (name = "") {
                    continue
                }
                total += 1
                if procs.Has(name) {
                    live += 1
                    if (live <= 3) {
                        running .= (running = "" ? "" : ", ") name
                    }
                }
            }
            allListed += total, allRunning += live
            status := total ? total (total = 1 ? " app" : " apps") " listed" : "Nothing listed yet"
            if live {
                status := running (live > 3 ? " +" (live - 3) " more" : "") " running  (" status ")"
            }
            GeneralSetText(item.text, status)
            GeneralSetTone(item.dot, live ? "good" : "idle")
        }
        GeneralSetText(summary.text, allRunning ? "Watching your apps" : "None of your apps are running")
        GeneralSetText(summary.tiles[1], String(allListed))
        GeneralSetText(summary.tiles[2], String(allRunning))
        compCount := 0
        for name in StrSplit(counts[1].edit.Value, [",", "`n"], " `t`r") {
            compCount += (name != "") ? 1 : 0
        }
        GeneralSetText(summary.tiles[3], String(compCount))
        GeneralSetTone(summary.bar, allRunning ? "good" : "idle")
        AppsTileColor(summary.tiles[2], allRunning, 0x5ECF80)    ; green
        AppsTileColor(summary.tiles[3], compCount, 0xF0B450)    ; amber
    } catch {
        SetTimer(timer, 0)
    }
}

; Names of all running programs, from a single process snapshot (case does not matter)
AppsRunningNames() {
    names := Map()
    names.CaseSense := false
    snap := DllCall("CreateToolhelp32Snapshot", "UInt", 2, "UInt", 0, "Ptr")    ; TH32CS_SNAPPROCESS
    if (snap = -1) {
        return names
    }
    pe := Buffer(A_PtrSize = 8 ? 568 : 556, 0)    ; PROCESSENTRY32W
    NumPut("UInt", pe.Size, pe)
    ok := DllCall("Process32FirstW", "Ptr", snap, "Ptr", pe)
    while ok {
        names[StrGet(pe.Ptr + (A_PtrSize = 8 ? 44 : 36), "UTF-16")] := true
        ok := DllCall("Process32NextW", "Ptr", snap, "Ptr", pe)
    }
    DllCall("CloseHandle", "Ptr", snap)
    return names
}

; Colors a count on the Apps tab: the given color when above 0, muted gray at 0
AppsTileColor(ctrl, count, rgb) {
    global UiTextColorMap, ThemeBgRgb, ThemeMutedRgb
    want := count ? EnsureContrast(rgb, ThemeBgRgb, 4.5) : ThemeMutedRgb
    if (UiTextColorMap.Get(ctrl.Hwnd, "") != want) {
        UiTextColorMap[ctrl.Hwnd] := want
        DllCall("InvalidateRect", "Ptr", ctrl.Hwnd, "Ptr", 0, "Int", 1)
    }
}

AppsSortHandler(edt) {
    return (btn, *) => AppsSortList(edt, btn)
}

AppsSortList(edt, btn) {
    reverse := (btn.Text = "Sorted A–Z")    ; the button shows the order the list is in now
    btn.Text := reverse ? "Sorted Z–A" : "Sorted A–Z"
    list := ""
    for name in StrSplit(edt.Value, [",", "`n"], " `t`r") {
        if (name != "") {
            list .= (list = "" ? "" : ",") name
        }
    }
    tidy := StrReplace(Sort(list, reverse ? "D, U R" : "D, U"), ",", ", ")
    if (tidy != edt.Value) {
        edt.Value := tidy
        MarkSettingsDirty()
    }
}

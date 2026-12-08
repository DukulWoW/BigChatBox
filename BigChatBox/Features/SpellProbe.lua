-- BigChatBox Features/SpellProbe.lua - ALL-16 S1 probe: BigNoteBox's spellchecker on BCB's boxes
--
-- THROWAWAY PROBE. Does nothing until /bcbspell on. Nothing is saved; off again after a reload.
-- Replaced by the real feature in ALL-16 S2.
--
-- The questions it answers:
--   1. Do BNB's lines (UI/TextLines.lua, measured on the box's own FontString with
--      CalculateScreenAreaFromCharacterSpan) sit under the right words on BCB's single-line
--      box, which scrolls sideways once the text is wider than the box?
--   2. The same on the multi-line box (Retail / Forever only; BNB's own case).
--   3. What a check costs per keystroke on a chat line.
--   4. What BNB's checker marks in chat that it should not (input for BNB's API, point 5).
--
-- Uses BNB internals (BigNoteBox.Spell.Mistakes / .Suggest / .DefaultLang / .EnsureLoaded,
-- BigNoteBox.TextLines.Attach) until BNB ships its public spelling API (BNB inbox,
-- 2026-11-25). Reads text only, never writes to the boxes; no hook on Blizzard's frames.
-- Plain ASCII strings, English only: this file is a dev tool, not localized.

local BCB = BigChatBox

local PREFIX = "|cff5599ffBCB spell:|r "
local function Say(msg) print(PREFIX .. msg) end

local probeOn  = false
local chatMask = true      -- BCB-side masking of a leading /command (and a whisper target), snippet triggers
local follow   = true      -- redraw on cursor moves (the single-line box scrolls without a text change)
local ctls     = {}        -- edit box -> { ctl = TextLines controller, name = "main" | "multi" }
local last     = {}        -- edit box -> { text, ranges, ms }
local stats    = { n = 0, total = 0, max = 0 }

local function Spell()
    local B = BigNoteBox
    return B and B.Spell, B and B.TextLines
end

local function Blank(m) return string.rep(" ", #m) end

-- Commands whose next word is a name, not prose
local TARGETED = { w = true, whisper = true, tell = true, t = true, send = true, m = true, msg = true,
    inv = true, invite = true, cw = true }

-- Same length as the text, so every position still points into the real text.
-- BNB blanks a whole line that starts with "/" (note /way lines); in chat the words
-- after /s or /w Name are prose, so only the command (and a target) go.
local function ChatMask(text)
    local t = text
    local lead, cmd = t:match("^(%s*/(%S+))")
    if lead then
        if TARGETED[cmd:lower()] then lead = t:match("^%s*/%S+%s+%S+") or lead end
        t = Blank(lead) .. t:sub(#lead + 1)
    end
    local snippets = BigChatBoxDB and BigChatBoxDB.snippets
    if type(snippets) == "table" then
        for trig in pairs(snippets) do
            if type(trig) == "string" and trig ~= "" then
                local p = 1
                while true do
                    local s, e = t:find(trig, p, true)
                    if not s then break end
                    local before = s == 1 and " " or t:sub(s - 1, s - 1)
                    local after  = t:sub(e + 1, e + 1)
                    if before:find("%s") and (after == "" or after:find("[%s%p]")) then
                        t = t:sub(1, s - 1) .. Blank(trig) .. t:sub(e + 1)
                    end
                    p = e + 1
                end
            end
        end
    end
    return t
end

local function Ranges(eb, text)
    if not probeOn then return nil end
    local SP = Spell()
    if not (SP and SP.Mistakes) then return nil end
    local t0 = debugprofilestop()
    local ok, res = pcall(SP.Mistakes, chatMask and ChatMask(text) or text, SP.DefaultLang and SP.DefaultLang())
    local ms = debugprofilestop() - t0
    if not ok then Say("Mistakes failed: " .. tostring(res)); return nil end
    if text ~= "" then
        stats.n, stats.total = stats.n + 1, stats.total + ms
        if ms > stats.max then stats.max = ms end
    end
    last[eb] = { text = text, ranges = res, ms = ms }
    return res
end

local function Attach(eb, sf, name)
    if not (eb and sf) or ctls[eb] then return end
    local SP, TL = Spell()
    if not (TL and TL.Attach) then return end
    local ctl = TL.Attach(eb, sf, function(text) return Ranges(eb, text) end, SP.Color)
    if not ctl then return end
    local c = { ctl = ctl, name = name }
    ctls[eb] = c
    -- Arrow keys / Home / End scroll the single-line box without a text change: TextLines
    -- skips a draw whose text, size and font are the same, so clear its signature first.
    -- x / y = where the game says the cursor is (metrics: is it scrolled or not?)
    eb:HookScript("OnCursorChanged", function(_, x, y, w, h)
        c.cx, c.cy, c.cw, c.ch = x, y, w, h
        if probeOn and follow then ctl.Recolor() end
    end)
end

local function AttachAll()
    if BCB.editBox then Attach(BCB.editBox, BCB.editBox, "main") end
    local ml = BCB.mlEditBox
    local child = ml and ml:GetParent()
    local scroll = child and child:GetParent()
    if ml and scroll then Attach(ml, scroll, "multi") end
end

local function RefreshAll()
    for _, c in pairs(ctls) do c.ctl.Recolor() end
end

if type(BCB_OpenMultiline) == "function" then
    hooksecurefunc("BCB_OpenMultiline", function() if probeOn then AttachAll(); RefreshAll() end end)
end

--------------------------------------------------------------------------------
-- Reports
--------------------------------------------------------------------------------

local function Rect(fs, first, last)
    local ok, res = pcall(fs.CalculateScreenAreaFromCharacterSpan, fs, first, last + 1)
    if not ok or type(res) ~= "table" then return nil end
    local r = type(res[1]) == "table" and res[1] or res
    return r.left or r[1], r.bottom or r[2], r.width or r[3], r.height or r[4]
end

local function OwnFS(eb)
    for _, r in ipairs({ eb:GetRegions() }) do
        if r.GetObjectType and r:GetObjectType() == "FontString" then return r end
    end
end

local function f1(v) return v and string.format("%.1f", v) or "-" end

local function Metrics(eb, name)
    if not eb then return end
    local fs = OwnFS(eb)
    local text = eb:GetText() or ""
    local l, t = eb:GetLeft(), eb:GetTop()
    Say(string.format("%s: shown=%s box W%s H%s, %d bytes, cursor %d", name, tostring(eb:IsVisible()),
        f1(eb:GetWidth()), f1(eb:GetHeight()), #text, eb:GetCursorPosition()))
    if not fs then Say("  no FontString"); return end
    -- Does the FontString hold the whole line, or only the part in view?
    local fsText = fs.GetText and fs:GetText()
    Say(string.format("  FontString text: %s bytes%s", tostring(fsText and #fsText),
        fsText and fsText ~= text and (" (differs, starts '" .. fsText:sub(1, 20) .. "')") or " (same as the box)"))
    -- A scroll offset to read, if the client has one on an edit box
    for _, m in ipairs({ "GetHorizontalScroll", "GetHorizontalScrollRange", "GetVisibleTextByteLimit" }) do
        if eb[m] then
            local ok, v = pcall(eb[m], eb)
            Say(string.format("  %s: %s", m, ok and tostring(v) or ("error " .. tostring(v))))
        end
    end
    local cc = ctls[eb]
    if cc and cc.cx then
        Say(string.format("  cursor (OnCursorChanged): x%s y%s w%s h%s", f1(cc.cx), f1(cc.cy), f1(cc.cw), f1(cc.ch)))
    end
    Say(string.format("  fs at x%s y%s (from box top-left), W%s H%s, lines %s, span API %s",
        f1(fs:GetLeft() and l and fs:GetLeft() - l), f1(fs:GetTop() and t and fs:GetTop() - t),
        f1(fs:GetWidth()), f1(fs:GetHeight()), tostring(fs.GetNumLines and fs:GetNumLines()),
        tostring(fs.CalculateScreenAreaFromCharacterSpan ~= nil)))
    if text ~= "" and fs.CalculateScreenAreaFromCharacterSpan then
        local a, b, w, h = Rect(fs, 1, 1)
        Say(string.format("  first letter: l%s b%s w%s h%s", f1(a), f1(b), f1(w), f1(h)))
        a, b, w, h = Rect(fs, #text, #text)
        Say(string.format("  last letter:  l%s b%s w%s h%s", f1(a), f1(b), f1(w), f1(h)))
        local cur = eb:GetCursorPosition()
        if cur >= 1 then
            a, b, w, h = Rect(fs, cur, cur)
            Say(string.format("  letter before the cursor: l%s b%s w%s h%s", f1(a), f1(b), f1(w), f1(h)))
        end
    end
    local c = ctls[eb]
    local n = 0
    if c then
        for _, tex in ipairs(c.ctl.lines) do
            if tex:IsShown() then
                n = n + 1
                if n <= 3 and tex:GetLeft() and l then
                    local r = tex._range
                    Say(string.format("  line %d '%s': x%s..%s y%s (from box top-left), shown on screen %s", n,
                        r and text:sub(r[1], r[2]) or "?", f1(tex:GetLeft() - l), f1(tex:GetRight() - l),
                        f1(tex:GetTop() - t), tostring(tex:IsVisible())))
                end
            end
        end
    end
    Say(string.format("  %d lines drawn%s", n, c and "" or " (not attached)"))
end

local function Words()
    local SP = Spell()
    local any = false
    for eb, c in pairs(ctls) do
        local d = last[eb]
        if d and d.ranges and #d.ranges > 0 then
            any = true
            Say(string.format("%s: %d marked (check %.2f ms)", c.name, #d.ranges, d.ms))
            for i, r in ipairs(d.ranges) do
                if i > 12 then Say("  ..."); break end
                local w = d.text:sub(r[1], r[2])
                local t0 = debugprofilestop()
                local ok, sug = pcall(SP.Suggest, w, SP.DefaultLang())
                local ms = debugprofilestop() - t0
                local list = ok and type(sug) == "table" and table.concat(sug, ", ") or tostring(sug)
                Say(string.format("  '%s'%s -> %s (%.1f ms)", w, r.rep and " (repeated)" or "", list, ms))
            end
        end
    end
    if not any then Say("nothing marked in the last check") end
end

-- A 255-byte line of words no memo has seen yet, then the same line again (memo)
local benchN = 0
local function Bench()
    local SP = Spell()
    if not (SP and SP.Mistakes) then Say("no BigNoteBox.Spell"); return end
    local base = "the quick brown fox jumps over the lazy dog and then it reads a few words "
    local parts, len = {}, 0
    while len < 200 do parts[#parts + 1] = base; len = len + #base end
    local lang = SP.DefaultLang()
    local times = {}
    for run = 1, 3 do
        benchN = benchN + 1
        local odd = {}
        for i = 1, 6 do odd[#odd + 1] = "qz" .. string.char(97 + (benchN + i) % 26) .. "xw" .. benchN .. "x" end
        local text = (table.concat(parts) .. table.concat(odd, " ")):sub(1, 255)
        local t0 = debugprofilestop()
        SP.Mistakes(text, lang)
        local cold = debugprofilestop() - t0
        t0 = debugprofilestop()
        for _ = 1, 20 do SP.Mistakes(text, lang) end
        times[#times + 1] = string.format("run %d: new words %.2f ms, seen %.2f ms", run, cold, (debugprofilestop() - t0) / 20)
    end
    for _, s in ipairs(times) do Say(s) end
    if stats.n > 0 then
        Say(string.format("while typing: %d checks, avg %.2f ms, max %.2f ms", stats.n, stats.total / stats.n, stats.max))
    end
end

local function Status()
    local SP, TL = Spell()
    local B = BigNoteBox
    local ver = B and (B.ADDON_VERSION or B.VERSION) or (C_AddOns and C_AddOns.GetAddOnMetadata
        and C_AddOns.GetAddOnMetadata("BigNoteBox", "Version"))
    Say(string.format("probe=%s chat-mask=%s follow=%s | BigNoteBox %s, Spell %s, TextLines %s",
        tostring(probeOn), tostring(chatMask), tostring(follow), tostring(ver or "not loaded"),
        tostring(SP ~= nil), tostring(TL ~= nil)))
    if SP then
        local lang = SP.DefaultLang and SP.DefaultLang()
        Say(string.format("Spelling module %s, language %s, list loaded %s (%s words)%s",
            (B.SpellEnabled and B.SpellEnabled()) and "on" or "off", tostring(lang),
            tostring(SP.EnsureLoaded and probeOn and SP.EnsureLoaded(lang)),
            tostring(SP.WordCount and SP.WordCount(lang)),
            SP.Failure and SP.Failure(lang) and (", failure " .. tostring(SP.Failure(lang))) or ""))
    end
    local names = {}
    for _, c in pairs(ctls) do names[#names + 1] = c.name end
    Say("attached: " .. (#names > 0 and table.concat(names, ", ") or "none"))
end

--------------------------------------------------------------------------------
-- /bcbspell
--------------------------------------------------------------------------------

local HELP = {
    "/bcbspell on | off - lines on BCB's boxes (main box, multi-line box)",
    "/bcbspell status - BigNoteBox, module, language, word list, boxes",
    "/bcbspell metrics [s] - after s seconds (8): where the text and the first lines sit",
    "/bcbspell words - the marked words of the last check, with suggestions",
    "/bcbspell bench - check cost on a 255-byte line",
    "/bcbspell chat on | off - BCB's chat masking (/command, whisper target, snippet triggers)",
    "/bcbspell follow on | off - redraw when the cursor moves",
}

SLASH_BCBSPELL1 = "/bcbspell"
SlashCmdList["BCBSPELL"] = function(msg)
    local cmd, arg = (msg or ""):lower():match("^%s*(%S*)%s*(%S*)")
    if cmd == "on" then
        local SP, TL = Spell()
        if not (SP and TL) then Say("needs BigNoteBox with its spellchecker (BigNoteBox.Spell / .TextLines)"); return end
        local B = BigNoteBox
        if not (B.SpellEnabled and B.SpellEnabled()) then
            Say("BigNoteBox's Spelling module is off: turn it on in BigNoteBox Settings > Modules > Spelling"); return
        end
        if not SP.EnsureLoaded(SP.DefaultLang()) then
            Say("word list did not load: " .. tostring(SP.Failure and SP.Failure(SP.DefaultLang()))); return
        end
        probeOn = true
        AttachAll()
        RefreshAll()
        Say("on")
        Status()
    elseif cmd == "off" then
        probeOn = false
        RefreshAll()
        Say("off")
    elseif cmd == "status" or cmd == "" then
        Status()
    elseif cmd == "metrics" then
        -- Typed into the box itself, so measuring now measures this command: wait, and let
        -- the long line be typed first (Dukul's run, 2026-11-25: 17 bytes = "/bcbspell metrics")
        local secs = tonumber(arg) or 8
        Say(string.format("measuring in %d s: open the box, type a long line, leave the cursor where you want it", secs))
        C_Timer.After(secs, function()
            Metrics(BCB.editBox, "main")
            if BCB.mlEditBox and BCB.mlEditBox:IsVisible() then Metrics(BCB.mlEditBox, "multi") end
        end)
    elseif cmd == "words" then
        Words()
    elseif cmd == "bench" then
        Bench()
    elseif cmd == "chat" and (arg == "on" or arg == "off") then
        chatMask = arg == "on"; RefreshAll(); Say("chat mask " .. arg)
    elseif cmd == "follow" and (arg == "on" or arg == "off") then
        follow = arg == "on"; Say("follow " .. arg)
    else
        for _, s in ipairs(HELP) do Say(s) end
    end
end

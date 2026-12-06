-- zsh - Luna Oh-My-Zsh interactive shell
-- Supports themes, RGB palettes, live syntax highlighting, autosuggestions,
-- smart tab completion, aliases, ~/.zshrc, pipelines, and kernel process execution.

local args = { ... }
local CONF_PATH = "/etc/conf/oh-my-zsh.conf"

local function getHome()
    local user = _G.CURRENT_USER or "root"
    if _G.systemd and _G.systemd.getUserHome then
        return _G.systemd.getUserHome(user)
    end
    return (user == "root") and "/" or ("/home/" .. user)
end

local function loadLuaModuleFromDirs(dirs, name)
    if not name or name == "" then return nil end
    local safeName = tostring(name):gsub("[^%w_%-]", "")
    for _, dir in ipairs(dirs) do
        local full = fs.combine(dir, safeName .. ".lua")
        if fs.exists(full) and not fs.isDir(full) then
            local fn = loadfile(full, "t", setmetatable({}, { __index = _G }))
            if fn then
                local ok, mod = pcall(fn)
                if ok and type(mod) == "table" then
                    return mod
                end
            end
        end
    end
    return nil
end

local function getPaletteDirs()
    return {
        fs.combine(getHome(), ".config/oh-my-zsh/palettes"),
        "/etc/conf/oh-my-zsh/palettes",
        "/usr/bin/extra/omz_data/palettes"
    }
end

local function getThemeDirs()
    return {
        fs.combine(getHome(), ".config/oh-my-zsh/themes"),
        "/etc/conf/oh-my-zsh/themes",
        "/usr/bin/extra/omz_data/themes"
    }
end

local savedPalette = {}
if term.isColor and term.isColor() and term.getPaletteColor then
    for i = 0, 15 do
        local c = 2 ^ i
        local ok, r, g, b = pcall(term.getPaletteColor, c)
        if ok and r then
            savedPalette[c] = { r, g, b }
        end
    end
end

local function restorePalette()
    if not (term.isColor and term.isColor() and term.setPaletteColor) then return end
    for c, rgb in pairs(savedPalette) do
        pcall(term.setPaletteColor, c, rgb[1], rgb[2], rgb[3])
    end
end

local function applyPalette(name)
    if not (term.isColor and term.isColor() and term.setPaletteColor) then return end
    restorePalette()
    local pal = loadLuaModuleFromDirs(getPaletteDirs(), name)
    if pal then
        for c, hex in pairs(pal) do
            pcall(term.setPaletteColor, c, hex)
        end
    end
end

local DEFAULT_CONF = {
    theme = "p10k",
    palette = "p10k",
    plugins = {
        syntax_highlighting = true,
        autosuggestions = true,
        aliases = true,
        sudo = true
    },
    aliases = {
        ll = "ls -la",
        la = "ls -a",
        l = "ls",
        [".."] = "cd ..",
        ["..."] = "cd ../..",
        cls = "clear",
        q = "exit"
    }
}

local function cloneTable(t)
    local out = {}
    for k, v in pairs(t or {}) do
        if type(v) == "table" then
            out[k] = cloneTable(v)
        else
            out[k] = v
        end
    end
    return out
end

local function loadConfig()
    if fs.exists(CONF_PATH) then
        local h = fs.open(CONF_PATH, "r")
        if h then
            local raw = h.readAll()
            h.close()
            if raw and textutils and textutils.unserialize then
                local ok, data = pcall(textutils.unserialize, raw)
                if ok and type(data) == "table" then
                    data.theme = data.theme or DEFAULT_CONF.theme
                    data.palette = data.palette or DEFAULT_CONF.palette
                    data.plugins = data.plugins or {}
                    for k, v in pairs(DEFAULT_CONF.plugins) do
                        if data.plugins[k] == nil then data.plugins[k] = v end
                    end
                    data.aliases = data.aliases or cloneTable(DEFAULT_CONF.aliases)
                    return data
                end
            end
        end
    end
    return cloneTable(DEFAULT_CONF)
end

local conf = loadConfig()
applyPalette(conf.palette)

local function trim(s)
    return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function colorToBlit(c)
    if not c or c <= 0 then return "0" end
    local idx = math.floor(math.log(c) / math.log(2) + 0.5)
    if idx < 0 then idx = 0 elseif idx > 15 then idx = 15 end
    return string.format("%x", idx)
end

local activeThemeMod = nil
local function reloadActiveTheme()
    activeThemeMod = loadLuaModuleFromDirs(getThemeDirs(), conf.theme)
        or loadLuaModuleFromDirs(getThemeDirs(), "p10k")
end
reloadActiveTheme()

local env = {
    USER = _G.CURRENT_USER or "root",
    HOME = getHome(),
    HOSTNAME = _G.SYSTEM_NAME or "luna",
    PWD = (shell and shell.dir and ("/" .. shell.dir())) or "/",
    PATH = "/usr/bin/core:/usr/bin/extra:/usr/bin:/etc",
    SHELL = "/usr/bin/extra/zsh"
}

local aliases = cloneTable(conf.aliases)
local history = {}
local lastExitCode = 0
local lastExecDuration = 0
local shouldExit = false

local HIST_PATH = fs.combine(env.HOME, ".zsh_history")
local ZSHRC_PATH = fs.combine(env.HOME, ".zshrc")

local function loadHistory()
    if fs.exists(HIST_PATH) and not fs.isDir(HIST_PATH) then
        local h = fs.open(HIST_PATH, "r")
        if h then
            while true do
                local line = h.readLine()
                if not line then break end
                if line ~= "" then table.insert(history, line) end
            end
            h.close()
        end
    end
end

local function saveHistory()
    local maxH = 100
    local startIdx = math.max(1, #history - maxH + 1)
    local h = fs.open(HIST_PATH, "w")
    if h then
        for i = startIdx, #history do
            h.writeLine(history[i])
        end
        h.close()
    end
end

local BUILTINS = {
    cd = true, pwd = true, echo = true, export = true,
    alias = true, unalias = true, history = true, which = true,
    clear = true, exit = true, logout = true, ["true"] = true,
    ["false"] = true, source = true, ["."] = true, test = true, ["["] = true
}

local cmdCache = {}
local cmdListCache = {}

local function rebuildCmdCache()
    local seen = {}
    local list = {}
    local map = {}
    for k in pairs(BUILTINS) do
        seen[k] = true
        map[k] = "builtin"
        table.insert(list, k)
    end
    if conf.plugins.aliases then
        for k in pairs(aliases) do
            if not seen[k] then
                seen[k] = true
                map[k] = "alias"
                table.insert(list, k)
            end
        end
    end
    for p in (env.PATH or ""):gmatch("[^:]+") do
        if fs.exists(p) and fs.isDir(p) then
            for _, f in ipairs(fs.list(p)) do
                local full = fs.combine(p, f)
                if not fs.isDir(full) then
                    local name = f:gsub("%.lua$", "")
                    if not seen[name] then
                        seen[name] = true
                        map[name] = full
                        table.insert(list, name)
                    end
                end
            end
        end
    end
    table.sort(list)
    cmdCache = map
    cmdListCache = list
end

local function resolveExecPath(cmd, liveLookup)
    if not cmd or cmd == "" then return nil end
    if BUILTINS[cmd] then return "builtin" end
    if conf.plugins.aliases and aliases[cmd] then return "alias" end
    if cmd:find("/") then
        if not liveLookup then return nil end
        local r = (shell and shell.resolve and shell.resolve(cmd)) or cmd
        if fs.exists(r) and not fs.isDir(r) then return r end
        if r:sub(-4) ~= ".lua" and fs.exists(r .. ".lua") and not fs.isDir(r .. ".lua") then
            return r .. ".lua"
        end
        return nil
    end
    if cmdCache[cmd] then return cmdCache[cmd] end
    if not liveLookup then return nil end
    for p in (env.PATH or ""):gmatch("[^:]+") do
        local c1 = fs.combine(p, cmd)
        if fs.exists(c1) and not fs.isDir(c1) then return c1 end
        local c2 = fs.combine(p, cmd .. ".lua")
        if fs.exists(c2) and not fs.isDir(c2) then return c2 end
    end
    return nil
end

local function listAllCommands()
    if #cmdListCache == 0 then rebuildCmdCache() end
    return cmdListCache
end

local function formatPromptDir()
    local sDir = (shell and shell.dir and shell.dir()) or ""
    local cur = (sDir == "" or sDir == "." or sDir == ".." or sDir:sub(1, 3) == "../") and "/" or ("/" .. sDir)
    local h = env.HOME or "/"
    if h ~= "/" and cur == h then
        return "~"
    elseif h ~= "/" and cur:sub(1, #h + 1) == (h .. "/") then
        return "~" .. cur:sub(#h + 1)
    end
    return cur
end

local function blitSeg(text, fg, bg, target)
    target = target or term
    local fgChar = colorToBlit(fg)
    local bgChar = colorToBlit(bg)
    if target.blit then
        pcall(target.blit, text, string.rep(fgChar, #text), string.rep(bgChar, #text))
    else
        if target.isColor and target.isColor() then
            pcall(target.setTextColor, fg)
            pcall(target.setBackgroundColor, bg)
        end
        pcall(target.write, text)
    end
end

local function getGitBranch()
    local cur = (shell and shell.dir and shell.dir()) or ""
    while true do
        local headPath = (cur == "") and ".git/HEAD" or fs.combine(cur, ".git/HEAD")
        if fs.exists(headPath) and not fs.isDir(headPath) then
            local h = fs.open(headPath, "r")
            if h then
                local line = h.readLine() or ""
                h.close()
                local ref = line:match("ref:%s*refs/heads/(.+)")
                return ref or line:sub(1, 8)
            end
        end
        if cur == "" then break end
        cur = fs.getDir(cur)
    end
    return nil
end

local function formatClock()
    if textutils and textutils.formatTime and os and os.time then
        return textutils.formatTime(os.time(), true)
    end
    return nil
end

local function buildPromptContext(target, segBuf)
    local user = _G.CURRENT_USER or env.USER or "root"
    local host = _G.SYSTEM_NAME or env.HOSTNAME or "luna"
    local pDir = formatPromptDir()
    local branch = getGitBranch()
    local clk = formatClock()
    return {
        user = user,
        host = host,
        dir = pDir,
        branch = branch,
        exitCode = lastExitCode,
        duration = lastExecDuration,
        time = clk,
        seg = function(text, fg, bg)
            if segBuf then
                table.insert(segBuf, { text = text, fg = fg or colors.white, bg = bg or colors.black })
            else
                blitSeg(text, fg or colors.white, bg or colors.black, target)
            end
        end,
        newline = function()
            if segBuf then
                table.insert(segBuf, { newline = true })
            elseif target and target.getCursorPos and target.getSize then
                local _, cy = target.getCursorPos()
                local _, th = target.getSize()
                if cy + 1 <= th then
                    target.setCursorPos(1, cy + 1)
                else
                    if target.scroll then target.scroll(1) end
                    target.setCursorPos(1, th)
                end
            else
                print()
            end
        end
    }
end

local function flushSegBuf(segBuf, target)
    local tParts, fParts, bParts = {}, {}, {}
    local function flushLine()
        if #tParts == 0 then return end
        local txt = table.concat(tParts)
        local fgs = table.concat(fParts)
        local bgs = table.concat(bParts)
        if target.blit then
            pcall(target.blit, txt, fgs, bgs)
        else
            pcall(target.write, txt)
        end
        tParts, fParts, bParts = {}, {}, {}
    end
    for _, item in ipairs(segBuf) do
        if item.newline then
            flushLine()
            if target.getCursorPos and target.getSize then
                local _, cy = target.getCursorPos()
                local _, th = target.getSize()
                if cy + 1 <= th then
                    pcall(target.setCursorPos, 1, cy + 1)
                else
                    if target.scroll then pcall(target.scroll, 1) end
                    pcall(target.setCursorPos, 1, th)
                end
            else
                print()
            end
        else
            local fc = colorToBlit(item.fg)
            local bc = colorToBlit(item.bg)
            table.insert(tParts, item.text)
            table.insert(fParts, string.rep(fc, #item.text))
            table.insert(bParts, string.rep(bc, #item.text))
        end
    end
    flushLine()
end

local function buildRightPromptSegments()
    if activeThemeMod and type(activeThemeMod.renderRight) == "function" then
        local ok, segs = pcall(activeThemeMod.renderRight, buildPromptContext(nil))
        if ok and type(segs) == "table" then
            return segs
        end
    end
    return {}
end

local function drawPrompt(target)
    target = target or term
    local isColor = target.isColor and target.isColor()

    if not isColor then
        local ctx = buildPromptContext(target)
        pcall(target.write, string.format("[%s@%s %s]> ", ctx.user, ctx.host, ctx.dir))
        return
    end

    if activeThemeMod and type(activeThemeMod.renderLeft) == "function" then
        local segBuf = {}
        local ctx = buildPromptContext(target, segBuf)
        local ok = pcall(activeThemeMod.renderLeft, ctx)
        if ok then
            flushSegBuf(segBuf, target)
            return
        end
    end

    local ctx = buildPromptContext(target)
    blitSeg(ctx.dir .. " > ", colors.lime, colors.black, target)
end

-- Tokenize line with character spans for live syntax highlighting
local function tokenizeSpans(line)
    local spans = {}
    local i = 1
    local len = #line
    local expectCmd = true

    while i <= len do
        local ch = line:sub(i, i)
        if ch:match("%s") then
            local s = i
            while i <= len and line:sub(i, i):match("%s") do i = i + 1 end
            table.insert(spans, { text = line:sub(s, i - 1), kind = "space" })
        elseif ch == "|" or ch == "&" or ch == ";" or ch == ">" or ch == "<" then
            local two = line:sub(i, i + 1)
            if two == "&&" or two == "||" or two == ">>" then
                table.insert(spans, { text = two, kind = "op" })
                i = i + 2
            else
                table.insert(spans, { text = ch, kind = "op" })
                i = i + 1
            end
            if ch == "|" or ch == ";" or two == "&&" or two == "||" then
                expectCmd = true
            end
        elseif ch == '"' or ch == "'" then
            local q = ch
            local s = i
            i = i + 1
            while i <= len and line:sub(i, i) ~= q do
                if line:sub(i, i) == "\\" and q == '"' then i = i + 1 end
                i = i + 1
            end
            if i <= len then i = i + 1 end
            table.insert(spans, { text = line:sub(s, i - 1), kind = "string" })
            expectCmd = false
        else
            local s = i
            while i <= len do
                local c = line:sub(i, i)
                if c:match("%s") or c == "|" or c == "&" or c == ";" or c == ">" or c == "<" or c == '"' or c == "'" then
                    break
                end
                i = i + 1
            end
            local word = line:sub(s, i - 1)
            local kind = "arg"
            if expectCmd then
                kind = resolveExecPath(word) and "cmd_ok" or "cmd_err"
                expectCmd = false
            elseif word:sub(1, 1) == "-" then
                kind = "flag"
            elseif word:sub(1, 1) == "$" then
                kind = "var"
            end
            table.insert(spans, { text = word, kind = kind })
        end
    end
    return spans
end

local SUBCMD_COMPLETIONS = {
    omz = { "theme", "palette", "plugin", "status", "help" },
    ["omz theme"] = { "p10k", "agnoster", "robbyrussell", "starship", "minimal", "new", "list" },
    ["omz palette"] = { "p10k", "tokyonight", "catppuccin", "dracula", "default", "new", "list" },
    ["omz plugin"] = { "list", "enable", "disable" },
    ["omz plugin enable"] = { "syntax_highlighting", "autosuggestions", "aliases", "sudo" },
    ["omz plugin disable"] = { "syntax_highlighting", "autosuggestions", "aliases", "sudo" },
    systemctl = { "status", "start", "stop", "restart", "enable", "disable", "list-units", "daemon-reload" },
    dust = { "-Syu", "-Sy", "-S", "-R", "-Ss", "-Qi", "-Ql", "-L" }
}

local function getSubcommandCandidates(prefixWords)
    local key3 = #prefixWords >= 3 and (prefixWords[1] .. " " .. prefixWords[2] .. " " .. prefixWords[3]) or nil
    if key3 and SUBCMD_COMPLETIONS[key3] then return SUBCMD_COMPLETIONS[key3] end
    local key2 = #prefixWords >= 2 and (prefixWords[1] .. " " .. prefixWords[2]) or nil
    if key2 and SUBCMD_COMPLETIONS[key2] then return SUBCMD_COMPLETIONS[key2] end
    local key1 = #prefixWords >= 1 and prefixWords[1] or nil
    if key1 and SUBCMD_COMPLETIONS[key1] then return SUBCMD_COMPLETIONS[key1] end
    return nil
end

local dirListCache = {}

local function getCachedDirEntries(dirPath)
    local key = (dirPath == "") and "/" or dirPath
    if dirListCache[key] then return dirListCache[key] end
    local entries = {}
    if fs.exists(dirPath) and fs.isDir(dirPath) then
        local ok, items = pcall(fs.list, dirPath)
        if ok and type(items) == "table" then
            table.sort(items)
            for _, item in ipairs(items) do
                local full = fs.combine(dirPath, item)
                local suffix = fs.isDir(full) and "/" or ""
                table.insert(entries, item .. suffix)
            end
        end
    end
    dirListCache[key] = entries
    return entries
end

local function findAutosuggestion(buf)
    if not conf.plugins.autosuggestions or buf == "" then return "" end
    -- 1. History match first (classic zsh-autosuggestions)
    for i = #history, 1, -1 do
        local h = history[i]
        if #h > #buf and h:sub(1, #buf) == buf then
            return h:sub(#buf + 1)
        end
    end
    -- 2. Command name completion when typing first word (only if not already an exact command)
    if not buf:find("%s") and not buf:find("/") then
        if BUILTINS[buf] or (conf.plugins.aliases and aliases[buf]) or cmdCache[buf] then
            return ""
        end
        for _, c in ipairs(listAllCommands()) do
            if #c > #buf and c:sub(1, #buf) == buf then
                return c:sub(#buf + 1)
            end
        end
    else
        -- 3. Subcommand / flag / file path suggestion
        local words = {}
        for w in buf:gmatch("%S+") do table.insert(words, w) end
        local endsSpace = buf:sub(-1):match("%s") ~= nil
        local partial = endsSpace and "" or (words[#words] or "")
        local prefixCount = endsSpace and #words or (#words - 1)
        local prefix = {}
        for i = 1, prefixCount do table.insert(prefix, words[i]) end
        local cands = getSubcommandCandidates(prefix)
        if cands then
            for _, cand in ipairs(cands) do
                if #cand > #partial and cand:sub(1, #partial) == partial then
                    return cand:sub(#partial + 1)
                end
            end
        elseif #prefix >= 1 and prefix[1] == "sudo" and #prefix == 1 and not partial:find("/") and partial ~= "" then
            for _, c in ipairs(listAllCommands()) do
                if #c > #partial and c:sub(1, #partial) == partial then
                    return c:sub(#partial + 1)
                end
            end
        end
        -- 4. File / directory path autosuggestion (when user typed at least 1 char of a path or slash)
        if partial ~= "" and partial:sub(1, 1) ~= "-" then
            local dirPart, namePart = partial:match("^(.-/?)([^/]*)$")
            dirPart = dirPart or ""
            namePart = namePart or ""
            local resolvedDir
            if dirPart == "/" then
                resolvedDir = ""
            elseif dirPart == "" then
                resolvedDir = (shell and shell.dir and shell.dir()) or ""
            elseif dirPart == "~/" then
                resolvedDir = env.HOME or ""
            elseif dirPart:sub(1, 2) == "~/" then
                resolvedDir = fs.combine(env.HOME or "", dirPart:sub(3))
            else
                resolvedDir = (shell and shell.resolve and shell.resolve(dirPart)) or dirPart
            end
            for _, entry in ipairs(getCachedDirEntries(resolvedDir)) do
                if #entry > #namePart and entry:sub(1, #namePart) == namePart then
                    return entry:sub(#namePart + 1)
                end
            end
        end
    end
    return ""
end

local function readZsh()
    dirListCache = {}
    local activeTargets = {}
    if term.current and _G.DUAL_TERM and term.current() == _G.DUAL_TERM and _G._MIRROR_TARGETS and #_G._MIRROR_TARGETS > 1 then
        for _, t in ipairs(_G._MIRROR_TARGETS) do
            table.insert(activeTargets, t)
        end
    else
        table.insert(activeTargets, (term.current and term.current()) or term)
    end

    local tInfos = {}
    for _, t in ipairs(activeTargets) do
        drawPrompt(t)
        local sx, sy = 1, 1
        local tw, th = 51, 19
        if t.getCursorPos then
            local okC, x, y = pcall(t.getCursorPos)
            if okC and x and y then sx, sy = x, y end
        end
        if t.getSize then
            local okS, w, h = pcall(t.getSize)
            if okS and w and h then tw, th = w, h end
        end
        table.insert(tInfos, { obj = t, sx = sx, sy = sy, w = tw, h = th, scrollX = 0 })
    end

    local buf = ""
    local cursor = 0 -- 0..#buf
    local histIdx = #history + 1
    local savedBuf = ""
    local lastEscTime = 0

    local function getColorForKind(kind)
        if not conf.plugins.syntax_highlighting then return colors.white end
        if kind == "cmd_ok" then return colors.lime
        elseif kind == "cmd_err" then return colors.red
        elseif kind == "flag" then return colors.lightBlue
        elseif kind == "string" then return colors.yellow
        elseif kind == "op" then return colors.magenta
        elseif kind == "var" then return colors.cyan
        else return colors.white end
    end

    local rSegs = buildRightPromptSegments()
    local rTextParts, rFgParts = {}, {}
    for idx, seg in ipairs(rSegs) do
        if idx > 1 then
            table.insert(rTextParts, " ")
            table.insert(rFgParts, colorToBlit(colors.gray))
        end
        table.insert(rTextParts, seg.text)
        table.insert(rFgParts, string.rep(colorToBlit(seg.fg), #seg.text))
    end
    local rFullText = table.concat(rTextParts)
    local rFullFg = table.concat(rFgParts)
    local bgDefChar = colorToBlit(colors.black)
    local whiteChar = colorToBlit(colors.white)
    local grayChar = colorToBlit(colors.lightGray)

    local function redraw(hideSuggestion)
        local spans = tokenizeSpans(buf)
        local sugg = (not hideSuggestion and cursor == #buf) and findAutosuggestion(buf) or ""

        for _, info in ipairs(tInfos) do
            local t = info.obj
            local avail = math.max(1, info.w - info.sx + 1)
            if cursor - info.scrollX >= avail then
                info.scrollX = cursor - avail + 1
            elseif cursor < info.scrollX then
                info.scrollX = cursor
            end

            local textBuf, fgBuf = {}, {}
            local pos = 0
            local drawn = 0

            for _, sp in ipairs(spans) do
                local spLen = #sp.text
                local spStart = pos
                local spEnd = pos + spLen
                if spEnd > info.scrollX and drawn < avail then
                    local clipStart = math.max(1, info.scrollX - spStart + 1)
                    local maxTake = avail - drawn
                    local sub = sp.text:sub(clipStart, clipStart + maxTake - 1)
                    if #sub > 0 then
                        table.insert(textBuf, sub)
                        table.insert(fgBuf, string.rep(colorToBlit(getColorForKind(sp.kind)), #sub))
                        drawn = drawn + #sub
                    end
                end
                pos = spEnd
            end

            if #sugg > 0 and drawn < avail then
                local take = sugg:sub(1, avail - drawn)
                table.insert(textBuf, take)
                table.insert(fgBuf, string.rep(grayChar, #take))
                drawn = drawn + #take
            end

            local gap = avail - drawn
            local padText, padFg
            if #rFullText > 0 and gap >= (#rFullText + 2) then
                local spaceBetween = gap - #rFullText
                padText = string.rep(" ", spaceBetween) .. rFullText
                padFg = string.rep(whiteChar, spaceBetween) .. rFullFg
            else
                padText = string.rep(" ", gap)
                padFg = string.rep(whiteChar, gap)
            end

            local fullRowText = table.concat(textBuf) .. padText
            local fullRowFg = table.concat(fgBuf) .. padFg
            local fullRowBg = string.rep(bgDefChar, #fullRowText)

            pcall(t.setCursorPos, info.sx, info.sy)
            if t.blit then
                pcall(t.blit, fullRowText, fullRowFg, fullRowBg)
            else
                pcall(t.write, fullRowText)
            end
            pcall(t.setCursorPos, info.sx + (cursor - info.scrollX), info.sy)
        end
    end

    local ctrlHeld = false
    if term.isColor and term.isColor() then term.setTextColor(colors.white) end
    term.setCursorBlink(true)
    redraw()

    while true do
        local ev, p1, p2 = os.pullEventRaw()
        if ev == "key_up" then
            if p1 == keys.leftCtrl or p1 == keys.rightCtrl then
                ctrlHeld = false
            end
        elseif ev == "char" then
            buf = buf:sub(1, cursor) .. p1 .. buf:sub(cursor + 1)
            cursor = cursor + #p1
            redraw()
        elseif ev == "paste" and type(p1) == "string" then
            buf = buf:sub(1, cursor) .. p1 .. buf:sub(cursor + 1)
            cursor = cursor + #p1
            redraw()
        elseif ev == "key" then
            if p1 == keys.leftCtrl or p1 == keys.rightCtrl then
                ctrlHeld = true
            elseif ctrlHeld and p1 == keys.l then
                term.clear()
                term.setCursorPos(1, 1)
                for _, info in ipairs(tInfos) do
                    pcall(info.obj.clear)
                    pcall(info.obj.setCursorPos, 1, 1)
                    drawPrompt(info.obj)
                    if info.obj.getCursorPos then
                        local okC, x, y = pcall(info.obj.getCursorPos)
                        if okC and x and y then info.sx, info.sy = x, y end
                    end
                end
                redraw()
            elseif ctrlHeld and p1 == keys.u then
                buf = ""
                cursor = 0
                redraw()
            elseif ctrlHeld and p1 == keys.a then
                cursor = 0
                redraw()
            elseif ctrlHeld and p1 == keys.e then
                cursor = #buf
                redraw()
            elseif ctrlHeld and p1 == keys.w then
                if cursor > 0 then
                    local before = buf:sub(1, cursor):gsub("%s+$", "")
                    local cut = before:match("^(.*%s)%S+$") or ""
                    buf = cut .. buf:sub(cursor + 1)
                    cursor = #cut
                    redraw()
                end
            elseif ctrlHeld and p1 == keys.c then
                redraw(true)
                term.setCursorBlink(false)
                if _G._INVALIDATE_MON_STATE then _G._INVALIDATE_MON_STATE() end
                print("^C")
                return ""
            elseif p1 == keys.enter or p1 == keys.numPadEnter then
                redraw(true)
                term.setCursorBlink(false)
                if _G._INVALIDATE_MON_STATE then _G._INVALIDATE_MON_STATE() end
                print()
                return buf
            elseif p1 == keys.backspace then
                if cursor > 0 then
                    buf = buf:sub(1, cursor - 1) .. buf:sub(cursor + 1)
                    cursor = cursor - 1
                    redraw()
                end
            elseif p1 == keys.delete then
                if cursor < #buf then
                    buf = buf:sub(1, cursor) .. buf:sub(cursor + 2)
                    redraw()
                end
            elseif p1 == keys.left then
                if cursor > 0 then
                    cursor = cursor - 1
                    redraw()
                end
            elseif p1 == keys.right then
                if cursor < #buf then
                    cursor = cursor + 1
                    redraw()
                else
                    local sugg = findAutosuggestion(buf)
                    if #sugg > 0 then
                        buf = buf .. sugg
                        cursor = #buf
                        redraw()
                    end
                end
            elseif p1 == keys.home then
                cursor = 0
                redraw()
            elseif p1 == keys["end"] then
                local sugg = findAutosuggestion(buf)
                if cursor == #buf and #sugg > 0 then
                    buf = buf .. sugg
                end
                cursor = #buf
                redraw()
            elseif p1 == keys.up then
                if histIdx > 1 then
                    if histIdx == #history + 1 then savedBuf = buf end
                    histIdx = histIdx - 1
                    buf = history[histIdx] or ""
                    cursor = #buf
                    redraw()
                end
            elseif p1 == keys.down then
                if histIdx <= #history then
                    histIdx = histIdx + 1
                    buf = (histIdx == #history + 1) and savedBuf or (history[histIdx] or "")
                    cursor = #buf
                    redraw()
                end
            elseif (p1 == keys.f4 or p1 == keys.insert) and conf.plugins.sudo then
                if buf:sub(1, 5) == "sudo " then
                    buf = buf:sub(6)
                    cursor = math.max(0, cursor - 5)
                else
                    buf = "sudo " .. buf
                    cursor = cursor + 5
                end
                redraw()
            elseif p1 == keys.tab then
                local before = buf:sub(1, cursor)
                local after = buf:sub(cursor + 1)
                local wordStart = before:match(".*%s()") or 1
                local word = before:sub(wordStart)
                local isFirstWord = (wordStart == 1) or (trim(before:sub(1, wordStart - 1)):match("[|;&]$") ~= nil)

                local matches = {}
                local prefixWords = {}
                for w in before:sub(1, wordStart - 1):gmatch("%S+") do
                    table.insert(prefixWords, w)
                end
                local subCands = (not isFirstWord) and getSubcommandCandidates(prefixWords) or nil
                local afterSudo = (not isFirstWord and #prefixWords == 1 and prefixWords[1] == "sudo")

                if (isFirstWord or afterSudo) and not word:find("/") then
                    for _, c in ipairs(listAllCommands()) do
                        if c:sub(1, #word) == word then
                            table.insert(matches, c)
                        end
                    end
                else
                    if subCands then
                        for _, sc in ipairs(subCands) do
                            if sc:sub(1, #word) == word then
                                table.insert(matches, sc)
                            end
                        end
                    end
                    local baseDir = (shell and shell.dir and shell.dir()) or ""
                    local fsMatches = fs.complete(word, baseDir, true, true) or {}
                    for _, m in ipairs(fsMatches) do
                        table.insert(matches, word .. m)
                    end
                end

                if #matches == 1 then
                    local rep = matches[1] .. (isFirstWord and " " or "")
                    buf = before:sub(1, wordStart - 1) .. rep .. after
                    cursor = wordStart - 1 + #rep
                    redraw()
                elseif #matches > 1 then
                    -- Longest common prefix
                    local lcp = matches[1]
                    for idx = 2, #matches do
                        local m = matches[idx]
                        local j = 1
                        while j <= #lcp and j <= #m and lcp:sub(j, j) == m:sub(j, j) do
                            j = j + 1
                        end
                        lcp = lcp:sub(1, j - 1)
                    end
                    if #lcp > #word then
                        buf = before:sub(1, wordStart - 1) .. lcp .. after
                        cursor = wordStart - 1 + #lcp
                        redraw()
                    else
                        term.setCursorBlink(false)
                        print()
                        if textutils and textutils.tabulate then
                            textutils.tabulate(matches)
                        else
                            print(table.concat(matches, "  "))
                        end
                        for _, info in ipairs(tInfos) do
                            drawPrompt(info.obj)
                            if info.obj.getCursorPos then
                                local okC, x, y = pcall(info.obj.getCursorPos)
                                if okC and x and y then info.sx, info.sy = x, y end
                            end
                            if info.obj.getSize then
                                local okS, tw, th = pcall(info.obj.getSize)
                                if okS and tw and th then info.w, info.h = tw, th end
                            end
                        end
                        term.setCursorBlink(true)
                        redraw()
                    end
                end
            elseif p1 == keys.l and (p2 or false) then
                -- fallback handled below
            end
        elseif ev == "term_resize" then
            redraw()
        end

        -- Ctrl shortcuts via key chords
        if ev == "key" and (p1 == keys.c or p1 == keys.u or p1 == keys.l or p1 == keys.w or p1 == keys.a or p1 == keys.e) then
            -- Handled if user presses standard Ctrl combos in CC:Tweaked via terminate or key state
        elseif ev == "terminate" then
            redraw(true)
            term.setCursorBlink(false)
            print("^C")
            lastExitCode = 130
            return ""
        end
    end
end

-- Command expansion, tokenization & execution
local function expandVars(str)
    local out = str
    out = out:gsub("%$%?", tostring(lastExitCode))
    out = out:gsub("%$([%w_]+)", function(k)
        return env[k] or ""
    end)
    out = out:gsub("%${([%w_]+)}", function(k)
        return env[k] or ""
    end)
    return out
end

local function tokenize(str)
    local tokens = {}
    local i = 1
    local len = #str
    while i <= len do
        while i <= len and str:sub(i, i):match("%s") do i = i + 1 end
        if i > len then break end
        local cur = {}
        while i <= len do
            local ch = str:sub(i, i)
            if ch:match("%s") then break end
            if ch == '"' or ch == "'" then
                local q = ch
                i = i + 1
                while i <= len and str:sub(i, i) ~= q do
                    if q == '"' and str:sub(i, i) == "\\" and i < len then
                        i = i + 1
                    end
                    table.insert(cur, str:sub(i, i))
                    i = i + 1
                end
                i = i + 1
            else
                table.insert(cur, ch)
                i = i + 1
            end
        end
        table.insert(tokens, table.concat(cur))
    end
    return tokens
end

local function splitRedirection(cmdStr)
    local inSingle, inDouble = false, false
    local i = 1
    local len = #cmdStr
    local splitPos, isAppend = nil, false
    while i <= len do
        local ch = cmdStr:sub(i, i)
        if ch == "'" and not inDouble then inSingle = not inSingle
        elseif ch == '"' and not inSingle then inDouble = not inDouble
        elseif not inSingle and not inDouble and ch == ">" then
            splitPos = i
            if cmdStr:sub(i + 1, i + 1) == ">" then
                isAppend = true
                i = i + 1
            end
            break
        end
        i = i + 1
    end
    if not splitPos then return cmdStr, nil, false end
    local left = trim(cmdStr:sub(1, splitPos - 1))
    local right = trim(cmdStr:sub(splitPos + (isAppend and 2 or 1)))
    return left, right, isAppend
end

local executeLine

local function runSourceFile(path)
    if not fs.exists(path) or fs.isDir(path) then return false end
    local h = fs.open(path, "r")
    if not h then return false end
    while true do
        local line = h.readLine()
        if not line then break end
        local t = trim(line)
        if t ~= "" and t:sub(1, 1) ~= "#" then
            local tk, tv = t:match("^ZSH_THEME=[\"']?([%w_%-]+)[\"']?$")
            if tk then
                conf.theme = tk
                reloadActiveTheme()
            else
                local pk = t:match("^ZSH_PALETTE=[\"']?([%w_%-]+)[\"']?$")
                if pk then
                    conf.palette = pk
                    applyPalette(pk)
                else
                    executeLine(t)
                end
            end
        end
    end
    h.close()
    return true
end

local function executeOne(cmdStr, pipeInput, captureRequired)
    local cleanCmd, rawRedir, redirAppend = splitRedirection(cmdStr)
    local redirFile, devTermObj = nil, nil
    if rawRedir then
        cmdStr = cleanCmd
        local target = trim(expandVars(rawRedir)):gsub('^"(.*)"$', "%1"):gsub("^'(.*)'$", "%1")
        local rawDev = target:sub(1, 5) == "/dev/" and target:sub(6) or target
        if _G._DEVICE_MONITORS then
            devTermObj = _G._DEVICE_MONITORS[target] or _G._DEVICE_MONITORS[rawDev]
        end
        if not devTermObj then
            redirFile = (shell and shell.resolve and shell.resolve(target)) or target
        end
    end

    -- Variable assignment
    if cmdStr:match("^([%w_]+)=(.*)$") and not cmdStr:match("^%[") then
        local k, v = cmdStr:match("^([%w_]+)=(.*)$")
        v = expandVars(v):gsub('^"(.*)"$', "%1"):gsub("^'(.*)'$", "%1")
        env[k] = v
        return "", 0
    end

    local tokens = tokenize(expandVars(cmdStr))
    if #tokens == 0 then return "", 0 end

    -- Expand alias for first token
    if conf.plugins.aliases and aliases[tokens[1]] then
        local expToks = tokenize(aliases[tokens[1]])
        for j = 2, #tokens do table.insert(expToks, tokens[j]) end
        tokens = expToks
    end

    local cmd = tokens[1]
    local cArgs = {}
    for i = 2, #tokens do table.insert(cArgs, tokens[i]) end

    local outputBuffer = {}
    local oldTerm = (term and term.current and term.current()) or nil
    local needsCapture = captureRequired or (redirFile ~= nil)

    if devTermObj and term and term.redirect then
        term.redirect(devTermObj)
        if not redirAppend then
            pcall(devTermObj.clear)
            pcall(devTermObj.setCursorPos, 1, 1)
        end
    elseif needsCapture and term and term.redirect then
        local cx, cy = 1, 1
        local cw, ch = 80, 25
        if oldTerm and oldTerm.getSize then
            local okS, w, h = pcall(oldTerm.getSize)
            if okS and w and h then cw, ch = w, h end
        end
        local captureTerm = {
            write = function(s) local str = tostring(s); table.insert(outputBuffer, str); cx = cx + #str end,
            blit = function(t) local str = tostring(t); table.insert(outputBuffer, str); cx = cx + #str end,
            clear = function() outputBuffer = {}; cx, cy = 1, 1 end,
            clearLine = function() end,
            getCursorPos = function() return cx, cy end,
            setCursorPos = function(x, y)
                x = tonumber(x) or 1
                y = tonumber(y) or cy
                if y > cy then
                    for _ = 1, (y - cy) do table.insert(outputBuffer, "\n") end
                end
                cx, cy = x, y
            end,
            setCursorBlink = function() end,
            getCursorBlink = function() return false end,
            getSize = function() return cw, ch end,
            scroll = function(n)
                n = tonumber(n) or 1
                if n > 0 then
                    for _ = 1, n do table.insert(outputBuffer, "\n") end
                    cy = math.max(1, cy - n)
                end
            end,
            setTextColor = function() end, setTextColour = function() end,
            getTextColor = function() return 1 end, getTextColour = function() return 1 end,
            setBackgroundColor = function() end, setBackgroundColour = function() end,
            getBackgroundColor = function() return 32768 end, getBackgroundColour = function() return 32768 end,
            isColor = function() return true end, isColour = function() return true end,
            setPaletteColor = function() end, setPaletteColour = function() end,
            getPaletteColor = function() return 0, 0, 0 end, getPaletteColour = function() return 0, 0, 0 end
        }
        term.redirect(captureTerm)
    end

    local exitCode = 0

    if cmd == "echo" then
        local s = table.concat(cArgs, " ")
        if needsCapture then
            table.insert(outputBuffer, s .. "\n")
        else
            print(s)
        end
    elseif cmd == "pwd" then
        local p = formatPromptDir()
        if p == "~" then p = env.HOME or "/" elseif p:sub(1, 2) == "~/" then p = fs.combine(env.HOME or "/", p:sub(3)) end
        print(p)
    elseif cmd == "cd" then
        local target = cArgs[1] or env.HOME or "/"
        if target == "~" then target = env.HOME or "/"
        elseif target:sub(1, 2) == "~/" then target = fs.combine(env.HOME or "/", target:sub(3)) end
        local base = (shell and shell.dir and shell.dir()) or ""
        local combined = (target:sub(1, 1) == "/") and target or fs.combine(base, target)
        local parts = {}
        for seg in combined:gmatch("[^/]+") do
            if seg == ".." then
                if #parts > 0 then table.remove(parts) end
            elseif seg ~= "." and seg ~= "" then
                table.insert(parts, seg)
            end
        end
        local resolved = table.concat(parts, "/")
        if not fs.exists(resolved) or not fs.isDir(resolved) then
            printError("cd: " .. tostring(cArgs[1] or "") .. ": No such directory")
            exitCode = 1
        else
            if shell and shell.setDir then shell.setDir(resolved) end
            env.PWD = (resolved == "") and "/" or ("/" .. resolved)
        end
    elseif cmd == "env" then
        local keysList = {}
        for k in pairs(env) do table.insert(keysList, k) end
        table.sort(keysList)
        for _, k in ipairs(keysList) do
            print(k .. "=" .. tostring(env[k]))
        end
    elseif cmd == "test" or cmd == "[" then
        local tArgs = {}
        for i = 1, #cArgs do
            if not (cmd == "[" and i == #cArgs and cArgs[i] == "]") then
                table.insert(tArgs, cArgs[i])
            end
        end
        local ok = false
        if #tArgs == 1 then
            ok = (tArgs[1] ~= "")
        elseif #tArgs == 2 then
            local op, v = tArgs[1], tArgs[2]
            local r = (shell and shell.resolve and shell.resolve(v)) or v
            if op == "-z" then ok = (#v == 0)
            elseif op == "-n" then ok = (#v > 0)
            elseif op == "-e" then ok = fs.exists(r)
            elseif op == "-f" then ok = fs.exists(r) and not fs.isDir(r)
            elseif op == "-d" then ok = fs.exists(r) and fs.isDir(r)
            elseif op == "!" then ok = (v == "") end
        elseif #tArgs == 3 then
            local a, op, b = tArgs[1], tArgs[2], tArgs[3]
            if op == "=" or op == "==" then ok = (a == b)
            elseif op == "!=" then ok = (a ~= b)
            elseif op == "-eq" then ok = ((tonumber(a) or 0) == (tonumber(b) or 0))
            elseif op == "-ne" then ok = ((tonumber(a) or 0) ~= (tonumber(b) or 0))
            elseif op == "-lt" then ok = ((tonumber(a) or 0) < (tonumber(b) or 0))
            elseif op == "-gt" then ok = ((tonumber(a) or 0) > (tonumber(b) or 0)) end
        end
        exitCode = ok and 0 or 1
    elseif cmd == "export" then
        local k, v = (cArgs[1] or ""):match("^([%w_]+)=(.*)$")
        if k then env[k] = v or "" end
    elseif cmd == "alias" then
        if #cArgs == 0 then
            local keysList = {}
            for k in pairs(aliases) do table.insert(keysList, k) end
            table.sort(keysList)
            for _, k in ipairs(keysList) do
                print(string.format("%s='%s'", k, aliases[k]))
            end
        else
            local spec = table.concat(cArgs, " ")
            local k, v = spec:match("^([^=]+)=(.*)$")
            if k then
                v = v:gsub('^"(.*)"$', "%1"):gsub("^'(.*)'$", "%1")
                aliases[trim(k)] = v
            else
                printError("alias: usage: alias name='command'")
                exitCode = 1
            end
        end
    elseif cmd == "unalias" then
        if cArgs[1] then aliases[cArgs[1]] = nil end
    elseif cmd == "history" then
        for idx, item in ipairs(history) do
            print(string.format("%4d  %s", idx, item))
        end
    elseif cmd == "which" then
        local target = cArgs[1]
        local p = resolveExecPath(target)
        if p == "builtin" then print(target .. ": zsh built-in command")
        elseif p == "alias" then print(target .. ": aliased to " .. aliases[target])
        elseif p then print("/" .. p:gsub("^/+", ""))
        else printError(tostring(target) .. " not found"); exitCode = 1 end
    elseif cmd == "clear" then
        term.clear()
        term.setCursorPos(1, 1)
    elseif cmd == "exit" or cmd == "logout" then
        shouldExit = true
        exitCode = tonumber(cArgs[1]) or 0
    elseif cmd == "true" then
        exitCode = 0
    elseif cmd == "false" then
        exitCode = 1
    elseif cmd == "source" or cmd == "." then
        if not cArgs[1] or not runSourceFile((shell and shell.resolve and shell.resolve(cArgs[1])) or cArgs[1]) then
            printError("source: file not found: " .. tostring(cArgs[1]))
            exitCode = 1
        end
    else
        local full = resolveExecPath(cmd, true)
        if not full or full == "builtin" or full == "alias" then
            if oldTerm then pcall(term.redirect, oldTerm) end
            printError("zsh: command not found: " .. cmd)
            exitCode = 127
        elseif full:sub(-3) == ".sh" then
            local ok = shell and shell.run and shell.run("/usr/bin/core/sh.lua", full, table.unpack(cArgs))
            exitCode = ok and 0 or 1
        else
            local baseShell = _G.shell or shell
            local childShell = baseShell and setmetatable({
                getRunningProgram = function() return full end
            }, { __index = baseShell }) or nil
            local childEnvTable = { shell = childShell }
            if pipeInput ~= nil then
                local pipeLines = {}
                local pos = 1
                while pos <= #pipeInput do
                    local nl = pipeInput:find("\n", pos, true)
                    if nl then
                        table.insert(pipeLines, pipeInput:sub(pos, nl - 1))
                        pos = nl + 1
                    else
                        table.insert(pipeLines, pipeInput:sub(pos))
                        break
                    end
                end
                local pipeIdx = 0
                local function pipeReadLine()
                    pipeIdx = pipeIdx + 1
                    return pipeLines[pipeIdx]
                end
                childEnvTable._PIPE_STDIN = true
                childEnvTable.read = pipeReadLine
                if io then
                    childEnvTable.io = setmetatable({
                        read = function(fmt)
                            if fmt == "*a" or fmt == "a" or fmt == "*all" then
                                local rem = {}
                                while pipeIdx < #pipeLines do
                                    pipeIdx = pipeIdx + 1
                                    table.insert(rem, pipeLines[pipeIdx])
                                end
                                return #rem > 0 and table.concat(rem, "\n") or ""
                            end
                            return pipeReadLine()
                        end
                    }, { __index = io })
                end
            end
            local childEnv = setmetatable(childEnvTable, { __index = _G })
            if _G.kernel and _G.kernel.proc and _G.kernel.proc.spawn and _G.kernel.proc.wait then
                local fn, err = loadfile(full, "t", childEnv)
                if fn then
                    local _, beforeY = term.getCursorPos()
                    local pid = _G.kernel.proc.spawn(cmd, full, _G.CURRENT_USER, nil, {
                        fn = function() fn(table.unpack(cArgs)) end
                    })
                    local ctrl = false
                    local killedBySig = false
                    local TUI_CMDS = { micro = true, luaamp = true, video = true, lunavid = true, top = true, htop = true }
                    while true do
                        local pObj = _G.kernel.proc.get(pid)
                        if not pObj or pObj.state == "Z" then break end
                        local ev, ep1 = os.pullEventRaw()
                        if ev == "process_exit" and ep1 == pid then
                            break
                        elseif ev == "key" and (ep1 == keys.leftCtrl or ep1 == keys.rightCtrl) then
                            ctrl = true
                        elseif ev == "key_up" and (ep1 == keys.leftCtrl or ep1 == keys.rightCtrl) then
                            ctrl = false
                        elseif ev == "terminate" or (ctrl and ev == "key" and ep1 == keys.c) then
                            _G.kernel.proc.kill(pid, 15)
                            killedBySig = true
                            local _, afterY = term.getCursorPos()
                            if term.setBackgroundColor then term.setBackgroundColor(colors.black) end
                            if term.setTextColor then term.setTextColor(colors.white) end
                            if TUI_CMDS[cmd] or (afterY and beforeY and afterY < beforeY) then
                                term.clear()
                                term.setCursorPos(1, 1)
                            end
                            if _G._INVALIDATE_MON_STATE then _G._INVALIDATE_MON_STATE() end
                            print("^C")
                            break
                        end
                    end
                    local wCode = _G.kernel.proc.wait(pid) or 0
                    exitCode = killedBySig and 130 or wCode
                else
                    if oldTerm then pcall(term.redirect, oldTerm) end
                    printError("zsh: syntax error in " .. full .. ": " .. tostring(err))
                    exitCode = 127
                end
            else
                local fn, err = loadfile(full, "t", childEnv)
                if fn then
                    local ok = pcall(fn, table.unpack(cArgs))
                    exitCode = ok and 0 or 1
                else
                    printError("zsh: " .. tostring(err))
                    exitCode = 127
                end
            end
        end
    end

    if (devTermObj or needsCapture) and oldTerm and term and term.redirect then
        term.redirect(oldTerm)
    end

    local captured = table.concat(outputBuffer, "")
    if redirFile and redirFile ~= "" and redirFile ~= "/dev/null" and redirFile ~= "dev/null" then
        local h = fs.open(redirFile, redirAppend and "a" or "w")
        if h then h.write(captured) h.close()
        else printError("zsh: cannot write to " .. redirFile); exitCode = 1 end
    end

    return captured, exitCode
end

local function splitCommandList(line)
    local list, cur = {}, {}
    local inSingle, inDouble = false, false
    local i, len = 1, #line
    local nextOp = nil
    while i <= len do
        local ch = line:sub(i, i)
        if ch == "'" and not inDouble then inSingle = not inSingle; table.insert(cur, ch)
        elseif ch == '"' and not inSingle then inDouble = not inDouble; table.insert(cur, ch)
        elseif not inSingle and not inDouble then
            local two = line:sub(i, i + 1)
            if two == "&&" or two == "||" then
                local seg = trim(table.concat(cur))
                if seg ~= "" then table.insert(list, { cmd = seg, op = nextOp }) end
                cur = {}; nextOp = two; i = i + 1
            elseif ch == ";" then
                local seg = trim(table.concat(cur))
                if seg ~= "" then table.insert(list, { cmd = seg, op = nextOp }) end
                cur = {}; nextOp = ";"
            else
                table.insert(cur, ch)
            end
        else
            table.insert(cur, ch)
        end
        i = i + 1
    end
    local lastSeg = trim(table.concat(cur))
    if lastSeg ~= "" then table.insert(list, { cmd = lastSeg, op = nextOp }) end
    return list
end

local function executePipeline(pipeStr)
    local parts = {}
    for p in pipeStr:gmatch("[^|]+") do table.insert(parts, trim(p)) end
    local inputData, code = nil, 0
    for idx, seg in ipairs(parts) do
        local isLast = (idx == #parts)
        local out, c = executeOne(seg, inputData, not isLast)
        inputData = out
        code = c
    end
    return code
end

executeLine = function(lineStr)
    local items = splitCommandList(lineStr)
    local code = lastExitCode
    for _, item in ipairs(items) do
        if shouldExit then break end
        local run = true
        if item.op == "&&" and code ~= 0 then run = false
        elseif item.op == "||" and code == 0 then run = false end
        if run then
            code = executePipeline(item.cmd)
        end
    end
    lastExitCode = code
    return code
end

-- Live reload hook for omz CLI
_G._OMZ_RELOAD = function()
    conf = loadConfig()
    applyPalette(conf.palette)
    reloadActiveTheme()
    rebuildCmdCache()
end

loadHistory()
rebuildCmdCache()
runSourceFile(ZSHRC_PATH)

if args[1] == "-c" and args[2] then
    executeLine(args[2])
    restorePalette()
    if lastExitCode ~= 0 and _G.kernel and _G.kernel.syscall then
        _G.kernel.syscall("exit", lastExitCode)
    end
    return
end

-- Interactive REPL
if term.isColor and term.isColor() then term.setTextColor(colors.cyan) end
print(string.format("Luna Oh-My-Zsh [theme: %s | palette: %s]", conf.theme, conf.palette))
if term.isColor and term.isColor() then term.setTextColor(colors.lightGray) end
print("Tip: 'omz theme list', 'omz palette list', Right-arrow accepts suggestions, F4 = sudo")
if term.isColor and term.isColor() then term.setTextColor(colors.white) end

while not shouldExit do
    local line = readZsh()
    local trimmed = trim(line)
    if trimmed ~= "" then
        if history[#history] ~= trimmed then
            table.insert(history, trimmed)
        end
        local t0 = os.clock()
        executeLine(trimmed)
        lastExecDuration = math.max(0, os.clock() - t0)
    end
end

saveHistory()
_G._OMZ_RELOAD = nil
restorePalette()
if lastExitCode ~= 0 and _G.kernel and _G.kernel.syscall then
    _G.kernel.syscall("exit", lastExitCode)
end

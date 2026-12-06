-- omz - Configuration and theme/palette manager for Luna Oh-My-Zsh
local args = { ... }

local CONF_PATH = "/etc/conf/oh-my-zsh.conf"
local PLUGINS = { "syntax_highlighting", "autosuggestions", "aliases", "sudo" }

local function getHome()
    local user = _G.CURRENT_USER or "root"
    if _G.systemd and _G.systemd.getUserHome then
        return _G.systemd.getUserHome(user)
    end
    return (user == "root") and "/" or ("/home/" .. user)
end

local USER_THEMES_DIR = fs.combine(getHome(), ".config/oh-my-zsh/themes")
local USER_PALETTES_DIR = fs.combine(getHome(), ".config/oh-my-zsh/palettes")
local SYS_THEMES_DIR = "/etc/conf/oh-my-zsh/themes"
local SYS_PALETTES_DIR = "/etc/conf/oh-my-zsh/palettes"
local BUILTIN_THEMES_DIR = "/usr/bin/extra/omz_data/themes"
local BUILTIN_PALETTES_DIR = "/usr/bin/extra/omz_data/palettes"

local function scanEntries(dirs)
    local found = {}
    local order = {}
    for _, info in ipairs(dirs) do
        local dir = info.dir
        if fs.exists(dir) and fs.isDir(dir) then
            local files = fs.list(dir)
            table.sort(files)
            for _, f in ipairs(files) do
                if f:sub(-4) == ".lua" then
                    local name = f:sub(1, -5)
                    local full = fs.combine(dir, f)
                    if not fs.isDir(full) and not found[name] then
                        local desc = ""
                        local fn = loadfile(full, "t", setmetatable({}, { __index = _G }))
                        if fn then
                            local ok, mod = pcall(fn)
                            if ok and type(mod) == "table" and mod.description then
                                desc = tostring(mod.description)
                            end
                        end
                        found[name] = { name = name, path = full, custom = info.custom, description = desc }
                        table.insert(order, name)
                    end
                end
            end
        end
    end
    table.sort(order)
    return found, order
end

local function listThemes()
    return scanEntries({
        { dir = USER_THEMES_DIR, custom = true },
        { dir = SYS_THEMES_DIR, custom = true },
        { dir = BUILTIN_THEMES_DIR, custom = false }
    })
end

local function listPalettes()
    return scanEntries({
        { dir = USER_PALETTES_DIR, custom = true },
        { dir = SYS_PALETTES_DIR, custom = true },
        { dir = BUILTIN_PALETTES_DIR, custom = false }
    })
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
                    data.aliases = data.aliases or {}
                    return data
                end
            end
        end
    end
    return textutils.unserialize(textutils.serialize(DEFAULT_CONF))
end

local function saveConfig(conf)
    local dir = fs.getDir(CONF_PATH)
    if dir ~= "" and not fs.exists(dir) then
        pcall(fs.makeDir, dir)
    end
    local h = fs.open(CONF_PATH, "w")
    if not h then
        printError("omz: cannot write " .. CONF_PATH)
        if _G.kernel and _G.kernel.syscall then _G.kernel.syscall("exit", 1) end
        return false
    end
    h.write(textutils.serialize(conf))
    h.close()
    return true
end

local function inList(list, val)
    for _, v in ipairs(list) do
        if v == val then return true end
    end
    return false
end

local cmd = args[1] or "help"
local conf = loadConfig()

if cmd == "status" then
    print("Luna Oh-My-Zsh Configuration")
    print("  Theme:        " .. tostring(conf.theme))
    print("  Palette:      " .. tostring(conf.palette))
    local enabled = {}
    for _, p in ipairs(PLUGINS) do
        if conf.plugins[p] then table.insert(enabled, p) end
    end
    print("  Plugins:      " .. (#enabled > 0 and table.concat(enabled, ", ") or "none"))
    print("  Config:       " .. CONF_PATH)
    print("  User themes:  " .. USER_THEMES_DIR)
    print("  User palettes:" .. USER_PALETTES_DIR)
elseif cmd == "theme" then
    local sub = args[2]
    local themes, order = listThemes()
    if not sub or sub == "list" then
        print("Available themes:")
        for _, name in ipairs(order) do
            local entry = themes[name]
            local mark = (name == conf.theme) and "* " or "  "
            local tag = entry.custom and " [custom]" or ""
            local desc = (entry.description ~= "") and (" - " .. entry.description) or ""
            print(mark .. name .. tag .. desc)
        end
    elseif sub == "new" and args[3] then
        local tName = args[3]:gsub("[^%w_%-]", "")
        if tName == "" then
            printError("omz: invalid theme name")
            if _G.kernel and _G.kernel.syscall then _G.kernel.syscall("exit", 1) end
            return
        end
        if not fs.exists(USER_THEMES_DIR) then pcall(fs.makeDir, USER_THEMES_DIR) end
        local dst = fs.combine(USER_THEMES_DIR, tName .. ".lua")
        if fs.exists(dst) then
            printError("omz: theme already exists: " .. dst)
            if _G.kernel and _G.kernel.syscall then _G.kernel.syscall("exit", 1) end
            return
        end
        local h = fs.open(dst, "w")
        if h then
            h.write(string.format([[-- Custom theme '%s' for Luna Oh-My-Zsh
return {
    name = "%s",
    description = "Custom user theme",
    renderLeft = function(ctx)
        local bg = colors.black
        ctx.seg("[" .. ctx.user .. "@" .. ctx.host .. "] ", colors.cyan, bg)
        ctx.seg(ctx.dir .. " ", colors.yellow, bg)
        if ctx.branch then
            ctx.seg("(" .. ctx.branch .. ") ", colors.lime, bg)
        end
        ctx.seg("> ", (ctx.exitCode == 0) and colors.lime or colors.red, bg)
    end,
    renderRight = function(ctx)
        local segs = {}
        if ctx.exitCode ~= 0 then
            table.insert(segs, { text = "err " .. tostring(ctx.exitCode), fg = colors.red })
        end
        if ctx.time then
            table.insert(segs, { text = ctx.time, fg = colors.lightGray })
        end
        return segs
    end
}
]], tName, tName))
            h.close()
            print("Created custom theme template: " .. dst)
            print("Edit it with 'micro " .. dst .. "' and run 'omz theme " .. tName .. "'")
        else
            printError("omz: failed to write " .. dst)
            if _G.kernel and _G.kernel.syscall then _G.kernel.syscall("exit", 1) end
        end
    elseif themes[sub] then
        conf.theme = sub
        if saveConfig(conf) then
            print("omz: theme set to '" .. sub .. "'")
            if _G._OMZ_RELOAD then pcall(_G._OMZ_RELOAD) end
        end
    else
        printError("omz: unknown theme '" .. tostring(sub) .. "'")
        if _G.kernel and _G.kernel.syscall then _G.kernel.syscall("exit", 1) end
    end
elseif cmd == "palette" then
    local sub = args[2]
    local palettes, order = listPalettes()
    if not sub or sub == "list" then
        print("Available palettes:")
        for _, name in ipairs(order) do
            local entry = palettes[name]
            local mark = (name == conf.palette) and "* " or "  "
            local tag = entry.custom and " [custom]" or ""
            print(mark .. name .. tag)
        end
    elseif sub == "new" and args[3] then
        local pName = args[3]:gsub("[^%w_%-]", "")
        if pName == "" then
            printError("omz: invalid palette name")
            if _G.kernel and _G.kernel.syscall then _G.kernel.syscall("exit", 1) end
            return
        end
        if not fs.exists(USER_PALETTES_DIR) then pcall(fs.makeDir, USER_PALETTES_DIR) end
        local dst = fs.combine(USER_PALETTES_DIR, pName .. ".lua")
        if fs.exists(dst) then
            printError("omz: palette already exists: " .. dst)
            if _G.kernel and _G.kernel.syscall then _G.kernel.syscall("exit", 1) end
            return
        end
        local h = fs.open(dst, "w")
        if h then
            h.write(string.format([[-- Custom palette '%s' for Luna Oh-My-Zsh
return {
    [colors.black]     = 0x11111B,
    [colors.gray]      = 0x313244,
    [colors.lightGray] = 0x7F849C,
    [colors.white]     = 0xCDD6F4,
    [colors.blue]      = 0x3D59A1,
    [colors.lightBlue] = 0x89B4FA,
    [colors.cyan]      = 0x7DCFFF,
    [colors.green]     = 0x40A02B,
    [colors.lime]      = 0xA6E3A1,
    [colors.yellow]    = 0xF9E2AF,
    [colors.orange]    = 0xFAB387,
    [colors.red]       = 0xF38BA8,
    [colors.magenta]   = 0xCBA6F7,
    [colors.purple]    = 0xB4BEFE
}
]], pName))
            h.close()
            print("Created custom palette template: " .. dst)
            print("Edit it with 'micro " .. dst .. "' and run 'omz palette " .. pName .. "'")
        else
            printError("omz: failed to write " .. dst)
            if _G.kernel and _G.kernel.syscall then _G.kernel.syscall("exit", 1) end
        end
    elseif palettes[sub] then
        conf.palette = sub
        if saveConfig(conf) then
            print("omz: palette set to '" .. sub .. "'")
            if _G._OMZ_RELOAD then pcall(_G._OMZ_RELOAD) end
        end
    else
        printError("omz: unknown palette '" .. tostring(sub) .. "'")
        if _G.kernel and _G.kernel.syscall then _G.kernel.syscall("exit", 1) end
    end
elseif cmd == "plugin" then
    local act = args[2] or "list"
    local name = args[3]
    if act == "list" then
        print("Available plugins:")
        for _, p in ipairs(PLUGINS) do
            local state = conf.plugins[p] and "[on] " or "[off]"
            print("  " .. state .. " " .. p)
        end
    elseif (act == "enable" or act == "disable") and name then
        if not inList(PLUGINS, name) then
            printError("omz: unknown plugin '" .. tostring(name) .. "'")
            if _G.kernel and _G.kernel.syscall then _G.kernel.syscall("exit", 1) end
            return
        end
        conf.plugins[name] = (act == "enable")
        if saveConfig(conf) then
            print("omz: plugin '" .. name .. "' " .. act .. "d")
            if _G._OMZ_RELOAD then pcall(_G._OMZ_RELOAD) end
        end
    else
        printError("Usage: omz plugin <list|enable|disable> [name]")
        if _G.kernel and _G.kernel.syscall then _G.kernel.syscall("exit", 1) end
    end
else
    print("omz - Luna Oh-My-Zsh CLI")
    print("Usage:")
    print("  omz status")
    print("  omz theme [list|new <name>|<name>]")
    print("  omz palette [list|new <name>|<name>]")
    print("  omz plugin <list|enable|disable> [name]")
end

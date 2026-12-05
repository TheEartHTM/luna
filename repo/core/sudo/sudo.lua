-- sudo - Execute a command as another user (default: root)
local args = { ... }
if #args == 0 then
    printError("usage: sudo command [args...]")
    if _G.kernel and _G.kernel.syscall then _G.kernel.syscall("exit", 1) end
    return
end

local curUser = _G.CURRENT_USER or "root"
local systemd = _G.systemd or (fs.exists("/etc/systemd.lua") and dofile("/etc/systemd.lua"))

-- Helper: Check if user belongs to group in /etc/group
local function isUserInGroup(user, groupName)
    if not fs.exists("/etc/group") then return false end
    local gh = fs.open("/etc/group", "r")
    if not gh then return false end
    local found = false
    while true do
        local line = gh.readLine()
        if not line then break end
        line = line:match("^%s*(.-)%s*$")
        if line ~= "" and line:sub(1, 1) ~= "#" then
            local gName, _, _, members = line:match("^([^:]+):([^:]*):([^:]+):?(.*)$")
            if gName == groupName and members and members ~= "" then
                for m in members:gmatch("[^,]+") do
                    if m:match("^%s*(.-)%s*$") == user then
                        found = true
                        break
                    end
                end
                if found then break end
            end
        end
    end
    gh.close()
    return found
end

-- Function to check if user is allowed in /etc/sudoers
local function isSudoer(user)
    if user == "root" then return true end
    if systemd and systemd.checkSudoers then
        return systemd.checkSudoers(user)
    end
    local sudoersPath = "/etc/sudoers"
    if not fs.exists(sudoersPath) then return false end
    local h = fs.open(sudoersPath, "r")
    if not h then return false end
    local allowed = false
    while true do
        local line = h.readLine()
        if not line then break end
        line = line:match("^%s*(.-)%s*$")
        if line ~= "" and line:sub(1, 1) ~= "#" then
            local entry = line:match("^(%S+)")
            if entry then
                if entry:sub(1, 1) == "%" then
                    if isUserInGroup(user, entry:sub(2)) then
                        allowed = true
                        break
                    end
                elseif entry == user then
                    allowed = true
                    break
                end
            end
        end
    end
    h.close()
    return allowed
end

-- If not root, verify membership in sudoers and authenticate
if curUser ~= "root" then
    if not isSudoer(curUser) then
        printError(curUser .. " is not in the sudoers file. This incident will be reported.")
        if _G.kernel and _G.kernel.syscall then _G.kernel.syscall("exit", 1) end
        return
    end

    write("[sudo] password for " .. curUser .. ": ")
    local pwd = read("*")
    if not (systemd and systemd.verifyPassword and systemd.verifyPassword(curUser, pwd)) then
        printError("sudo: 1 incorrect password attempt")
        if _G.kernel and _G.kernel.syscall then _G.kernel.syscall("exit", 1) end
        return
    end
end

-- Elevate to root privileges and execute command
local prevUser = _G.CURRENT_USER
_G.CURRENT_USER = "root"
if _G.kernel and _G.kernel.syscall then
    pcall(_G.kernel.syscall, "setuser", "root")
end

local prog = args[1]
local cmdArgs = {}
for i = 2, #args do
    table.insert(cmdArgs, args[i])
end

local function resolveProg(name)
    if shell and shell.resolveProgram then
        local r = shell.resolveProgram(name)
        if r and fs.exists(r) and not fs.isDir(r) then return r end
    end
    local searchDirs = { "/usr/bin/core", "/usr/bin/extra", "/usr/bin", "/etc" }
    for _, d in ipairs(searchDirs) do
        local c1 = fs.combine(d, name)
        if fs.exists(c1) and not fs.isDir(c1) then return c1 end
        local c2 = fs.combine(d, name .. ".lua")
        if fs.exists(c2) and not fs.isDir(c2) then return c2 end
    end
    if shell and shell.resolve then
        local r = shell.resolve(name)
        if fs.exists(r) and not fs.isDir(r) then return r end
        if r:sub(-4) ~= ".lua" and fs.exists(r .. ".lua") and not fs.isDir(r .. ".lua") then
            return r .. ".lua"
        end
    end
    return nil
end

local exitCode = 0
local fullPath = resolveProg(prog)

if fullPath and _G.kernel and _G.kernel.proc and _G.kernel.proc.spawn and _G.kernel.proc.wait then
    local baseShell = _G.shell or shell
    local childShell = baseShell and setmetatable({
        getRunningProgram = function() return fullPath end
    }, { __index = baseShell }) or nil
    local childEnv = setmetatable({ shell = childShell }, { __index = _G })
    local fn, loadErr = loadfile(fullPath, "t", childEnv)
    if not fn then
        printError("sudo: " .. prog .. ": " .. tostring(loadErr))
        exitCode = 1
    else
        local pid = _G.kernel.proc.spawn(prog, fullPath, "root", nil, {
            fn = function()
                fn(table.unpack(cmdArgs))
            end
        })
        exitCode = _G.kernel.proc.wait(pid) or 0
    end
else
    local ok, err = pcall(function()
        local res = shell.execute(prog, table.unpack(cmdArgs))
        if res == false then exitCode = 1 end
    end)
    if not ok then
        printError(err)
        exitCode = 1
    end
end

_G.CURRENT_USER = prevUser
if _G.kernel and _G.kernel.syscall and prevUser then
    pcall(_G.kernel.syscall, "setuser", prevUser)
end

if exitCode ~= 0 and _G.kernel and _G.kernel.syscall then
    _G.kernel.syscall("exit", exitCode)
end

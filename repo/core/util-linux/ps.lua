-- ps - Report a snapshot of the current processes
local term = term
local colors = colors
local isColor = term.isColor and term.isColor()

local args = { ... }
local showAll = false
for _, a in ipairs(args) do
    if a:find("a") or a:find("e") or a:find("A") or a == "-ef" or a == "-aux" or a == "aux" then
        showAll = true
    end
end

local curUser = (_G.kernel and _G.kernel.syscall and _G.kernel.syscall("getuser")) or _G.CURRENT_USER or "root"
local procs = (_G.kernel and _G.kernel.syscall and _G.kernel.syscall("proclist"))
    or (_G.kernel and _G.kernel.proc and _G.kernel.proc.list and _G.kernel.proc.list())

if not procs then
    print("ps: kernel process table unavailable")
    return
end

local tw = (term and term.getSize and select(1, term.getSize())) or 51

-- Header (Compact layout fitting 51-col screens without wrapping)
local header = string.format("%-6s %4s %4s %-2s %5s %s",
    "USER", "PID", "PPID", "ST", "TIME", "CMD")

if isColor then
    term.setTextColor(colors.lightBlue or colors.cyan)
end
print(header)
if isColor then
    term.setTextColor(colors.white)
end

local curTime = (_G.kernel and _G.kernel.syscall and _G.kernel.syscall("uptime")) or os.clock()
for _, p in ipairs(procs) do
    if showAll or p.user == curUser or curUser == "root" then
        local elapsed = math.max(0, math.floor(curTime - (p.startTime or 0)))
        local mins = math.floor(elapsed / 60)
        local secs = elapsed % 60
        local timeStr = string.format("%d:%02d", mins, secs)

        local cmdStr = p.cmd or p.name or "unknown"
        local maxCmd = math.max(8, tw - 26)
        if #cmdStr > maxCmd then
            cmdStr = "..." .. cmdStr:sub(-(maxCmd - 3))
        end

        local line = string.format("%-6s %4d %4d %-2s %5s %s",
            (p.user or "root"):sub(1, 6),
            p.pid,
            p.ppid or 0,
            (p.state or "S"):sub(1, 2),
            timeStr,
            cmdStr
        )
        print(line)
    end
end

-- lsdev - List hardware devices, peripherals, and signal ports
local term = term
local colors = colors
local isColor = term.isColor and term.isColor()

local args = { ... }
local verbose = false
local filterType = nil
local pinQuery = nil

local i = 1
while i <= #args do
    local a = args[i]
    if a == "-h" or a == "--help" then
        print("usage: lsdev [options]")
        print("options:")
        print("  -v, --verbose        show device capabilities and exported methods")
        print("  -s, --sound          show only audio and speaker devices")
        print("  -d, --display        show only monitors and displays")
        print("  -k, --keyboard       show only keyboards and input devices")
        print("  -c, --cee, --signal  show CEE Signal Port pins")
        print("  -n, --net            show only modems and network devices")
        print("  -p, --pin <target>   query devices on a pin (e.g. 2, pin_2, 2_1) or pin of a device")
        print("  -h, --help           show this help message")
        return
    elseif a == "-v" or a == "--verbose" then
        verbose = true
    elseif a == "-s" or a == "--sound" or a == "--audio" then
        filterType = "speaker"
    elseif a == "-d" or a == "--display" or a == "--monitor" then
        filterType = "display"
    elseif a == "-k" or a == "--keyboard" or a == "--input" then
        filterType = "keyboard"
    elseif a == "-c" or a == "--cee" or a == "--signal" or a == "--pins" then
        filterType = "signal_port"
    elseif a == "-n" or a == "--net" or a == "--network" then
        filterType = "modem"
    elseif a == "-p" or a == "--pin" then
        i = i + 1
        pinQuery = args[i]
        if not pinQuery then
            printError("lsdev: -p/--pin requires a pin number or device name")
            return
        end
    end
    i = i + 1
end

-- Query devices via Kernel Syscall SYS.DEVLIST
local devices = nil
if _G.kernel and _G.kernel.syscall then
    devices = _G.kernel.syscall("devlist")
elseif _G.syscall then
    devices = _G.syscall("devlist")
end

local SIDES = { top = true, bottom = true, left = true, right = true, front = true, back = true }
local SIDE_ORDER = {
    bottom = 1,
    top    = 2,
    back   = 3,
    front  = 4,
    right  = 5,
    left   = 6,
}

local function getSortedPeripheralNames()
    if not peripheral or not peripheral.getNames then return {} end
    local list = peripheral.getNames()
    table.sort(list, function(a, b)
        local oA = SIDE_ORDER[a]
        local oB = SIDE_ORDER[b]
        if oA and oB then
            return oA < oB
        elseif oA then
            return true
        elseif oB then
            return false
        end
        local prefixA, numA = a:match("^(.-)_(%d+)$")
        local prefixB, numB = b:match("^(.-)_(%d+)$")
        if prefixA and prefixB and prefixA == prefixB then
            local nA, nB = tonumber(numA), tonumber(numB)
            if nA ~= nB then return nA < nB end
        end
        return a < b
    end)
    return list
end

-- Fallback to direct detection if kernel syscall unavailable
if not devices then
    devices = {}
    table.insert(devices, { dev = "/dev/raid0", bus = "mem", type = "storage", interface = "RAID-0 Block", status = "ONLINE" })
    table.insert(devices, { dev = "/dev/boot", bus = "mem", type = "storage", interface = "/mem/boot", status = "ONLINE" })
    local function isSameMonitor(m1, m2)
        if not m1 or not m2 then return false end
        if m1 == m2 then return true end
        if type(m1) == "table" and type(m2) == "table" then
            if m1.getSize and m2.getSize then
                local okS1, w1, h1 = pcall(m1.getSize)
                local okS2, w2, h2 = pcall(m2.getSize)
                if okS1 and okS2 and (w1 ~= w2 or h1 ~= h2) then return false end
            end
            if m1.getCursorPos and m2.getCursorPos and m1.setCursorPos then
                local ok1, x1, y1 = pcall(m1.getCursorPos)
                if ok1 and x1 and y1 then
                    local testX = (x1 == 1) and 2 or 1
                    pcall(m1.setCursorPos, testX, y1)
                    local ok2, x2, y2 = pcall(m2.getCursorPos)
                    pcall(m1.setCursorPos, x1, y1)
                    if ok2 and x2 == testX and y2 == y1 then return true end
                end
            end
        end
        return false
    end

    local typeCounts = {}
    local seenMonObjs = {}
    local ceeSpeakerCount = 0

    local function appendCeePinDevices(pinArg, pinNum, hubId)
        local hubSuffix = hubId and ("_" .. tostring(hubId)) or ""
        if _G.cee.getMonitors then
            local ok, m = pcall(_G.cee.getMonitors, pinArg)
            if ok and m and m.getSize then
                local count = 1
                if m.getCount then
                    local okC, c = pcall(m.getCount)
                    if okC and type(c) == "number" and c > 0 then count = c end
                end
                for subIdx = 1, count do
                    local subObj = m
                    if count > 1 then
                        local okSub, sub = pcall(_G.cee.getMonitors, pinArg, subIdx)
                        subObj = (okSub and sub and sub.getSize) and sub or nil
                    end
                    if subObj then
                        local isDup = false
                        for _, existing in ipairs(seenMonObjs) do
                            if isSameMonitor(existing, subObj) then
                                isDup = true
                                break
                            end
                        end
                        if not isDup then
                            table.insert(seenMonObjs, subObj)
                            typeCounts["ceemonitor"] = (typeCounts["ceemonitor"] or 0) + 1
                            local idx = typeCounts["ceemonitor"] - 1
                            local iface = (count > 1)
                                and ("pin_" .. pinNum .. "#" .. subIdx .. hubSuffix)
                                or ("pin_" .. pinNum .. hubSuffix)
                            table.insert(devices, {
                                dev = "/dev/mon" .. idx,
                                bus = "cee",
                                type = "ceemonitor",
                                interface = iface,
                                pin = pinNum,
                                hub = hubId,
                                status = "READY",
                                methods = { "getSize", "write", "setCursorPos", "clear", "blit", "setTextScale" }
                            })
                        end
                    end
                end
            end
        end
        if _G.cee.getSpeakers then
            local okS, spk = pcall(_G.cee.getSpeakers, pinArg)
            if okS and spk then
                local sCount = 1
                if spk.getCount then
                    local okC, c = pcall(spk.getCount)
                    if okC and type(c) == "number" and c > 0 then sCount = c end
                end
                for subIdx = 1, sCount do
                    ceeSpeakerCount = ceeSpeakerCount + 1
                    typeCounts["cee_speaker"] = (typeCounts["cee_speaker"] or 0) + 1
                    local idx = typeCounts["cee_speaker"] - 1
                    local iface = (sCount > 1)
                        and ("pin_" .. pinNum .. "#" .. subIdx .. hubSuffix)
                        or ("pin_" .. pinNum .. hubSuffix)
                    table.insert(devices, {
                        dev = "/dev/speaker" .. idx,
                        bus = "cee",
                        type = "cee_speaker",
                        interface = iface,
                        pin = pinNum,
                        hub = hubId,
                        status = "READY",
                        methods = { "playAudio", "playNote", "playSound", "stop" }
                    })
                end
            end
        end
    end

    if _G.cee then
        local maxPins = (_G.cee.getSignalCount and _G.cee.getSignalCount()) or 11
        for pin = 1, maxPins do
            appendCeePinDevices(pin, pin, nil)
            table.insert(devices, {
                dev = "/dev/sig" .. pin,
                bus = "cee",
                type = "signal_port",
                interface = "pin_" .. pin,
                pin = pin,
                status = "ONLINE",
                methods = { "read", "write", "send" }
            })
        end

        -- CEE Data Hubs
        if _G.cee.listHubs then
            local ok, hubs = pcall(_G.cee.listHubs)
            if ok and type(hubs) == "table" then
                for idx, hub in ipairs(hubs) do
                    local hId = (type(hub) == "table" and (hub.id or hub.hubId)) or tostring(hub)
                    local hPins = (type(hub) == "table" and tonumber(hub.pins)) or 11
                    local status = "ONLINE"
                    if type(hub) == "table" and (hub.isPowered == false or hub.powered == false) then
                        status = "NO_POWER"
                    end
                    table.insert(devices, {
                        dev = "/dev/hub" .. (idx - 1),
                        bus = "cee",
                        type = "data_hub",
                        interface = "hub_" .. tostring(hId),
                        hub = tonumber(hId),
                        status = status,
                        methods = { "claimHubPin", "releaseHubPin", "hubSendPeers", "listHubClaims", "hubInfo" }
                    })
                    if tonumber(hId) then
                        for pin = 1, hPins do
                            appendCeePinDevices({ tonumber(hId), pin }, pin, tonumber(hId))
                        end
                    end
                end
            end
        end
    end

    for _, name in ipairs(getSortedPeripheralNames()) do
        local pType = peripheral.getType(name) or "device"
        local isSide = SIDES[name] == true
        local skip = false

        if pType == "monitor" or pType == "ceemonitor" then
            local wrapped = peripheral.wrap(name)
            if wrapped then
                for _, existing in ipairs(seenMonObjs) do
                    if isSameMonitor(existing, wrapped) then
                        skip = true
                        break
                    end
                end
                if not skip then
                    table.insert(seenMonObjs, wrapped)
                end
            end
        elseif isSide and (pType == "speaker" or pType == "cee_speaker") and ceeSpeakerCount > 0 then
            ceeSpeakerCount = ceeSpeakerCount - 1
            skip = true
        end

        if not skip then
            local countKey = (pType == "monitor" or pType == "ceemonitor") and "ceemonitor"
                or ((pType == "speaker" or pType == "cee_speaker") and "cee_speaker" or pType)
            typeCounts[countKey] = (typeCounts[countKey] or 0) + 1
            local idx = typeCounts[countKey] - 1
            local devName = pType .. idx
            if countKey == "ceemonitor" then devName = "mon" .. idx
            elseif countKey == "cee_speaker" then devName = "speaker" .. idx
            elseif pType == "printer" then devName = "lp" .. idx
            elseif pType == "modem" then devName = "modem" .. idx
            elseif pType == "cee_radio" then devName = "radio" .. idx
            elseif pType == "cee_data_scriber" then devName = "scriber" .. idx
            elseif pType == "cee_hub" then devName = "hub" .. idx
            end

            table.insert(devices, {
                dev = "/dev/" .. devName,
                bus = isSide and "side" or "network",
                type = pType,
                interface = name,
                status = "READY",
                methods = peripheral.getMethods(name) or {}
            })
        end
    end
end

local function parsePinInfo(d)
    if d.pin then
        return tonumber(d.pin), d.hub and tonumber(d.hub) or nil
    end
    local iface = d.interface or ""
    local p, _, h = iface:match("^pin_(%d+)#(%d+)_(%d+)$")
    if p then return tonumber(p), tonumber(h) end
    p, h = iface:match("^pin_(%d+)_(%d+)$")
    if p then return tonumber(p), tonumber(h) end
    p = iface:match("^pin_(%d+)")
    if p then return tonumber(p), nil end
    return nil, nil
end

-- Handle -p / --pin query mode
if pinQuery then
    local q = tostring(pinQuery):gsub("^/dev/", "")
    local qPin, qHub = q:match("^pin_?(%d+)_(%d+)$")
    if not qPin then qPin, qHub = q:match("^sig(%d+)_(%d+)$") end
    if not qPin then qPin, qHub = q:match("^(%d+)_(%d+)$") end
    if not qPin then qPin = q:match("^pin_?(%d+)$") or q:match("^sig(%d+)$") or q:match("^(%d+)$") end

    if qPin then
        local targetPin = tonumber(qPin)
        local targetHub = qHub and tonumber(qHub) or nil
        local matches = {}
        for _, d in ipairs(devices) do
            if d.type ~= "signal_port" then
                local dp, dh = parsePinInfo(d)
                if dp == targetPin and dh == targetHub then
                    table.insert(matches, d)
                end
            end
        end
        local label = targetHub and string.format("pin %d (Data Hub %d)", targetPin, targetHub) or string.format("pin %d", targetPin)
        if #matches == 0 then
            print("No devices connected to " .. label .. ".")
        else
            print(string.format("Devices connected to %s:", label))
            for _, d in ipairs(matches) do
                print(string.format("  %-14s %-12s %s (%s)", d.dev, d.type or "device", d.interface or "", d.status or "READY"))
            end
        end
        return
    else
        local found = nil
        for _, d in ipairs(devices) do
            local cleanDev = (d.dev or ""):gsub("^/dev/", "")
            if d.dev == pinQuery or cleanDev == q or d.interface == pinQuery or d.interface == q then
                found = d
                break
            end
        end
        if not found then
            printError("lsdev: device or pin not found: " .. tostring(pinQuery))
            return
        end
        local dp, dh = parsePinInfo(found)
        if dp then
            if dh then
                print(string.format("%s -> pin %d on Data Hub %d (%s)", found.dev, dp, dh, found.interface or ""))
            else
                print(string.format("%s -> pin %d (%s)", found.dev, dp, found.interface or ""))
            end
        else
            print(string.format("%s -> bus: %s, interface: %s", found.dev, found.bus or "unknown", found.interface or "direct"))
        end
        return
    end
end

local filtered = {}
for _, d in ipairs(devices) do
    local match = true
    if filterType then
        if filterType == "display" then
            match = (d.type == "monitor" or d.type == "ceemonitor" or d.type == "display")
        elseif filterType == "speaker" then
            match = (d.type == "speaker" or d.type == "cee_speaker" or d.type == "sound" or d.type == "audio")
        elseif filterType == "keyboard" then
            match = (d.type == "keyboard" or d.type == "cee_keyboard" or d.type == "mouse" or d.type == "cee_mouse" or d.type == "input")
        else
            match = (d.type == filterType)
        end
    else
        -- By default hide signal_port rows to keep output clean (use -c / --signal to show them)
        if d.type == "signal_port" then
            match = false
        end
    end
    if match then
        table.insert(filtered, d)
    end
end

-- Dynamically compute column widths so labels NEVER shift or collide
local wDev  = #"DEVICE"
local wBus  = #"BUS"
local wType = #"TYPE"
local wIf   = #"INTERFACE"

for _, d in ipairs(filtered) do
    if #d.dev > wDev then wDev = #d.dev end
    local bLen = #(d.bus or "unknown")
    if bLen > wBus then wBus = bLen end
    local tLen = #(d.type or "device")
    if tLen > wType then wType = tLen end
    local iLen = #(d.interface or "direct")
    if iLen > wIf then wIf = iLen end
end

-- Format with 1 space between columns so lines stay under 51 columns
local fmtHdr = string.format("%%-%ds %%-%ds %%-%ds %%-%ds %%s", wDev, wBus, wType, wIf)

if isColor then term.setTextColor(colors.cyan or colors.lightBlue) end
print(string.format(fmtHdr, "DEVICE", "BUS", "TYPE", "INTERFACE", "STATUS"))
if isColor then term.setTextColor(colors.white) end

local function getTypeColor(t)
    if not isColor then return colors.white end
    if t == "storage" then return colors.yellow
    elseif t == "monitor" or t == "ceemonitor" or t == "display" then return colors.cyan
    elseif t == "keyboard" or t == "cee_keyboard" then return colors.yellow
    elseif t == "mouse" or t == "cee_mouse" then return colors.lightGray
    elseif t == "speaker" or t == "cee_speaker" or t == "sound" or t == "audio" then return colors.magenta or colors.purple
    elseif t == "printer" then return colors.green or colors.lime
    elseif t == "signal_port" then return colors.lightBlue
    elseif t == "data_hub" or t == "hub" then return colors.lime or colors.green
    elseif t == "modem" or t == "cee_radio" then return colors.orange
    else return colors.white end
end

for _, d in ipairs(filtered) do
    if isColor then term.setTextColor(getTypeColor(d.type)) end
    io.write(string.format("%-" .. wDev .. "s ", d.dev))
    if isColor then term.setTextColor(colors.white) end
    io.write(string.format("%-" .. wBus .. "s %-" .. wType .. "s %-" .. wIf .. "s ",
        d.bus or "unknown", d.type or "device", d.interface or "direct"))

    if isColor then
        local s = d.status or "READY"
        if s:find("ONLINE") then term.setTextColor(colors.green or colors.lime)
        elseif s:find("READY") then term.setTextColor(colors.lightBlue or colors.cyan)
        else term.setTextColor(colors.yellow) end
        io.write(s .. "\n")
        term.setTextColor(colors.white)
    else
        io.write((d.status or "READY") .. "\n")
    end

    if verbose and d.methods and #d.methods > 0 then
        if isColor then term.setTextColor(colors.lightGray or colors.gray) end
        print(string.format("  -> Methods: %s", table.concat(d.methods, ", ")))
        if isColor then term.setTextColor(colors.white) end
    end
end

if isColor then term.setTextColor(colors.gray or colors.lightGray) end
print(string.format("\nTotal devices detected: %d", #filtered))
if isColor then term.setTextColor(colors.white) end

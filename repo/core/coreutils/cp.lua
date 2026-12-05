-- cp - Copy files and directories
local args = { ... }
local src, dst = args[1], args[2]

if not src or not dst then
    printError("Usage: cp <source> <destination>")
    if _G.kernel and _G.kernel.syscall then _G.kernel.syscall("exit", 1) end
    return
end

local rSrc = shell.resolve(src)
local rDst = shell.resolve(dst)

if not fs.exists(rSrc) then
    printError("cp: cannot stat '" .. src .. "': No such file or directory")
    if _G.kernel and _G.kernel.syscall then _G.kernel.syscall("exit", 1) end
    return
end

if fs.isDir(rDst) then
    rDst = fs.combine(rDst, fs.getName(rSrc))
end

if fs.exists(rDst) then
    fs.delete(rDst)
end

fs.copy(rSrc, rDst)

# Luna OS: Примеры использования всех API для разработчиков

Практические примеры на Lua и CLI для каждого метода ядра, VFS, менеджера процессов, дисплея, шелла, оборудования и сети в **Luna OS**.

---

## 1. Файловая система и VFS (`fs` API, `_G.ORIG_FS`, `_G.RAID_DRIVES`)

```lua
-- Список модулей памяти в пуле RAID-0
print("RAID drives:", table.concat(_G.RAID_DRIVES or {}, ", "))

-- Создание каталога, запись файла, чтение и проверка атрибутов
local dir = "/tmp/demo"
if not fs.exists(dir) then
    fs.makeDir(dir)
end

local file = fs.combine(dir, "hello.txt")
local h = fs.open(file, "w")
if h then
    h.writeLine("Hello, Luna OS!")
    h.close()
end

local attr = fs.attributes(file)
print("Size:", fs.getSize(file), "Mode:", attr.mode, "Owner:", attr.owner)
print("IsDir:", fs.isDir(file), "ReadOnly:", fs.isReadOnly(file))
print("Free space on /:", fs.getFreeSpace("/"))

-- Список, копирование, перемещение, поиск по маске и удаление
for _, name in ipairs(fs.list(dir)) do
    print("Entry:", name)
end

local copyPath = "/tmp/demo/hello_copy.txt"
local movedPath = "/tmp/demo/hello_moved.txt"
fs.copy(file, copyPath)
fs.move(copyPath, movedPath)

local matches = fs.find("/tmp/demo/*.txt")
print("Found:", #matches)

-- Автодополнение путей
local completions = fs.complete("hel", "/tmp/demo", true, true)
print("Completions:", table.concat(completions, ", "))

fs.delete(dir)

-- Прямой доступ к CraftOS fs в обход VFS (только для системных задач)
if _G.ORIG_FS then
    print("Raw mem exists:", _G.ORIG_FS.exists("mem"))
end
```

---

## 2. Виртуальные устройства (`/dev/*`) и `/proc/*`

```lua
-- /dev/null: отбросить вывод
local nullH = fs.open("/dev/null", "w")
if nullH then
    nullH.write("discarded")
    nullH.close()
end

-- /dev/zero и /dev/urandom: чтение N байт
local zeroH = fs.open("/dev/zero", "rb")
if zeroH then
    local zeros = zeroH.read(4)
    print("Zero bytes:", #zeros)
    zeroH.close()
end

local randH = fs.open("/dev/urandom", "rb")
if randH then
    local r = randH.read(8)
    print("Random bytes:", #r)
    randH.close()
end

-- /dev/mon1 и /dev/terminal: прямой вывод на экран
local monH = fs.open("/dev/mon1", "w")
if monH then
    monH.writeLine("Status: ONLINE")
    monH.close()
end

-- /dev/speaker: проигрывание ноты текстовой командой
local spkH = fs.open("/dev/speaker", "w")
if spkH then
    spkH.writeLine("pling 18")
    spkH.close()
end

-- /dev/tty, /dev/raid0, /dev/boot
print("/dev/tty exists:", fs.exists("/dev/tty"))
print("/dev/raid0 exists:", fs.exists("/dev/raid0"))
print("/dev/boot exists:", fs.exists("/dev/boot"))

-- Чтение метрик ядра из /proc/*
for _, p in ipairs({ "/proc/version", "/proc/uptime", "/proc/meminfo", "/proc/cpuinfo", "/proc/net/dev" }) do
    local ph = fs.open(p, "r")
    if ph then
        print("--- " .. p .. " ---")
        print(ph.readAll())
        ph.close()
    end
end
```

---

## 3. Единый зеркальный экран и терминал (`term`, `_G.DUAL_TERM`, `_G._DEVICE_MONITORS`)

```lua
-- Обычный вывод через term автоматически зеркалируется на встроенный экран и все мониторы
local w, h = term.getSize()
term.setTextColor(colors.cyan)
print(string.format("Shared mirrored resolution: %dx%d", w, h))
term.setTextColor(colors.white)

-- Перечисление всех найденных мониторов
for _, m in ipairs(_G._MONITOR_LIST or {}) do
    print("Monitor:", m.name, "dev:", m.dev)
end

-- Временное перенаправление вывода на конкретный монитор
local mon1 = _G._DEVICE_MONITORS and _G._DEVICE_MONITORS["/dev/mon1"]
if mon1 then
    local prev = term.current()
    term.redirect(mon1)
    term.clear()
    term.setCursorPos(1, 1)
    print("Rendered only on mon1")
    term.redirect(prev)
end

-- Прямой доступ к mirrorTerm и оригинальным функциям вывода
if _G.DUAL_TERM then
    local mw, mh = _G.DUAL_TERM.getSize()
    print("DUAL_TERM size:", mw, mh)
end
if _G._ORIG_PRINT then
    _G._ORIG_PRINT("Bypassing FD redirection")
end
```

---

## 4. Менеджер процессов (`_G.kernel.proc`)

```lua
-- Текущий процесс и список всех процессов
local me = _G.kernel.proc.current()
print(string.format("Current PID=%d PPID=%d user=%s cwd=%s", me.pid, me.ppid, me.user, me.cwd))

for _, p in ipairs(_G.kernel.proc.list()) do
    print(string.format("[%d] %s (%s) state=%s", p.pid, p.name, p.user, p.state))
end

-- Запуск дочернего процесса, ожидание и получение кода возврата
local childPid = _G.kernel.proc.spawn("worker", "/tmp/worker.lua", _G.CURRENT_USER, me.pid, {
    fn = function()
        print("Worker running with PID", _G.kernel.syscall("getpid"))
        sleep(0.2)
        _G.kernel.syscall("exit", 42)
    end
})

local info = _G.kernel.proc.get(childPid)
print("Spawned worker state:", info and info.state)

local exitCode = _G.kernel.proc.wait(childPid)
print("Worker exited with code:", exitCode) -- 42

-- Запуск фонового процесса и его завершение сигналом SIGTERM (15)
local bgPid = _G.kernel.proc.spawn("sleeper", "sleeper", _G.CURRENT_USER, me.pid, {
    fn = function()
        while true do sleep(1) end
    end
})
local ok, err = _G.kernel.proc.kill(bgPid, 15)
print("Kill result:", ok, err)
```

---

## 5. Ядро и системные вызовы (`_G.kernel`, `_G.syscall`, `_G.SYS`, `_G.ERRNO`)

### 5.1. Удобные хелперы и информация о системе
```lua
print("Kernel:", _G.kernel.version, "BIOS:", _G.kernel.bios)
print("Uptime:", _G.kernel.uptime())
print("User:", _G.kernel.getUser(), "Home:", _G.kernel.getHome())
print("Config dir:", _G.kernel.getConfigDir("myapp"))
print("Hostname:", _G.kernel.getHostname())
_G.kernel.sync()

local un = _G.kernel.syscall(_G.SYS.UNAME)
print(un.sysname, un.nodename, un.release, un.version, un.machine)
```

### 5.2. Файловые дескрипторы, пайпы и `DUP2`
```lua
-- Открытие, запись, закрытие и чтение через FD ядра
local wfd, openErr, errno = _G.kernel.syscall(_G.SYS.OPEN, "/tmp/fd_test.txt", "w")
if not wfd then
    if errno == _G.ERRNO.EACCES.code then
        printError("Permission denied")
    end
    _G.kernel.syscall(_G.SYS.EXIT, 1)
end
_G.kernel.syscall(_G.SYS.WRITE, wfd, "Line 1\nLine 2\n")
_G.kernel.syscall(_G.SYS.CLOSE, wfd)

local rfd = _G.kernel.syscall(_G.SYS.OPEN, "/tmp/fd_test.txt", "r")
if rfd then
    local data = _G.kernel.syscall(_G.SYS.READ, rfd, 1024)
    print("Read via SYS.READ:", data)
    _G.kernel.syscall(_G.SYS.CLOSE, rfd)
end

-- Пайп в памяти + чтение
local pr, pw = _G.kernel.syscall(_G.SYS.PIPE)
if pr and pw then
    _G.kernel.syscall(_G.SYS.WRITE, pw, "piped payload")
    _G.kernel.syscall(_G.SYS.CLOSE, pw)
    local chunk = _G.kernel.syscall(_G.SYS.READ, pr, 64)
    print("Pipe read:", chunk)
    _G.kernel.syscall(_G.SYS.CLOSE, pr)
end
```

### 5.3. Процессы, CWD, Env, пользователи и питание
```lua
local pid = _G.syscall("getpid")
local ppid = _G.syscall("getppid")
print("PID:", pid, "PPID:", ppid)

-- Переменные окружения и рабочий каталог
_G.kernel.syscall(_G.SYS.SETENV, "MY_VAR", "hello")
print("MY_VAR =", _G.kernel.syscall(_G.SYS.GETENV, "MY_VAR"))

_G.kernel.syscall(_G.SYS.CHDIR, "/tmp")
print("CWD =", _G.kernel.syscall(_G.SYS.GETCWD))

-- Проверка DAC-прав
local canWrite = _G.kernel.syscall(_G.SYS.CHECKACCESS, "/etc/passwd", "w")
print("Can write /etc/passwd:", canWrite)

-- Список устройств
local devs = _G.kernel.syscall(_G.SYS.DEVLIST)
print("Detected peripherals:", #devs)

-- Системные вызовы только для root
if _G.kernel.syscall(_G.SYS.GETUSER) == "root" then
    -- _G.kernel.syscall(_G.SYS.USERADD, "alice", "secret", nil, nil, "Alice", "/home/alice", "/usr/bin/core/sh")
    -- _G.kernel.syscall(_G.SYS.USERDEL, "alice", true)
    -- _G.kernel.syscall(_G.SYS.SETUSER, "alice")
    -- _G.kernel.syscall(_G.SYS.HOSTNAME, "luna-node")
    -- _G.kernel.syscall(_G.SYS.REBOOT)
    -- _G.kernel.syscall(_G.SYS.POWEROFF)
end
```

---

## 6. Systemd и DAC-безопасность (`_G.systemd`)

```lua
local sd = _G.systemd or dofile("/etc/systemd.lua")

-- Поиск пользователя и проверка пароля
local u = sd.getUser("root")
if u then
    print("root UID:", u.uid, "home:", sd.getUserHome("root"))
end
local uid0 = sd.getUserByUid(0)
print("UID 0 is:", uid0 and uid0.name or "unknown")

local valid = sd.verifyPassword("root", "root")
print("Password valid:", valid)
print("Is sudoer:", sd.checkSudoers("root"))

-- Хеширование и DAC-права на файлы
local h = sd.hashPassword("demo123")
print("Hash:", h)

local f = "/tmp/dac_demo.txt"
local fh = fs.open(f, "w")
if fh then fh.write("secret") fh.close() end

sd.setFileAttr(f, "root", "root", "rw-r-----")
local attr = sd.getFileAttr(f)
print("File attr:", attr.owner, attr.group, attr.mode)
print("Can root read:", sd.checkAccess(f, "root", "r"))
print("Can guest read:", sd.checkAccess(f, "guest", "r"))
```

---

## 7. Userland POSIX-шелл (`sh` / `bash`) и `shell` API

```lua
-- Пример CLI-утилиты с поддержкой пайпов (_PIPE_STDIN), кодов возврата и поиска ресурсов
local args = { ... }

-- Поиск файлов рядом с запущенным скриптом (корректно работает под sh/bash!)
local myDir = fs.getDir(shell.getRunningProgram())
print("Running from:", myDir)

-- Чтение из stdin при запуске через пайп
if #args == 0 then
    if _PIPE_STDIN then
        local idx = 0
        while true do
            local line = read() -- или io.read()
            if not line then break end
            idx = idx + 1
            print(string.format("%d: %s", idx, line))
        end
        return
    else
        printError("Usage: mytool <file>")
        if _G.kernel and _G.kernel.syscall then
            _G.kernel.syscall("exit", 1)
        end
        return
    end
end

-- Разрешение относительного пути
local target = shell.resolve(args[1])
if not fs.exists(target) then
    printError("mytool: not found: " .. args[1])
    if _G.kernel and _G.kernel.syscall then
        _G.kernel.syscall("exit", 2)
    end
    return
end

-- Хелперы shell
print("Current dir:", shell.dir())
print("Resolved ls:", shell.resolveProgram("ls"))
```

Примеры в шелле:
```bash
# Пайпы и цепочки по коду возврата
ls / | grep boot
echo "one two three" | wc -w
cat /nonexistent && echo OK || echo FAIL
ls /nonexistent_dir; echo $?

# Перенаправление в файл или на монитор
echo "System online" > /dev/mon1
ls /etc > /tmp/etc_list.txt
```

---

## 8. Обнаружение оборудования (`_G.udev`)

```lua
local udev = _G.udev or _G.kernel.udev or dofile("/usr/bin/core/udev.lua")

-- Список всех подключённых устройств
for _, dev in ipairs(udev.list()) do
    print(dev.path, dev.type, dev.bus or "cc")
end

-- Поиск всех мониторов
local monitors = udev.find({ type = "monitor" })
print("Monitor count:", #monitors)

-- Получение конкретного устройства по /dev пути или имени
local spk = udev.get("/dev/speaker")
if spk then
    print("Found speaker:", spk.name or spk.path)
end
```

---

## 9. Сетевой стек (`_G.LunaNet`)

```lua
local net = _G.LunaNet or dofile("/usr/bin/core/net.lua")

print("MAC:", net.getMAC())
local conf = net.loadConfig()
print("IP:", conf.ip or "unconfigured", "Pin:", tostring(conf.pin))

-- Проверка состояния канала
local isUp, msg = net.checkPinStatus()
print("Link up:", isUp, msg)

-- Получение IP по DHCP при необходимости
if not conf.ip and isUp then
    local ok, lease = net.dhcpClient(5.0)
    if ok then
        print("Leased IP:", lease.ip)
    end
end

-- Резолв имени и отправка/запрос пакета
local targetIp = net.resolveHost("10.0.0.1", 1.5)
if targetIp then
    net.send(targetIp, 8080, { hello = "luna" })
    local reply = net.request(targetIp, 8080, { cmd = "STATUS" }, 2.0)
    if reply then
        print("Reply received")
    end
end

-- Статистика трафика
local stats = net.getStats()
print(string.format("RX=%d bytes TX=%d bytes", stats.rx_bytes or 0, stats.tx_bytes or 0))
```

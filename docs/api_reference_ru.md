# Luna OS: Справочник API для разработчиков (Ядро и подсистемы)

Полная техническая спецификация всех методов, системных вызовов, примитивов управления процессами, виртуальных устройств и системных библиотек **Luna OS** в `boot.lua` (Stage-1 Bootloader/VFS), `startup.lua` (Stage-2 Systemd/Kernel) и пользовательских библиотеках.

---

## Содержание

1. [Архитектура и процесс загрузки](#1-архитектура-и-процесс-загрузки)
2. [Перехват файловой системы и VFS (`fs` API)](#2-перехват-файловой-системы-и-vfs-fs-api)
3. [Виртуальные устройства (`/dev/*`)](#3-виртуальные-устройства-dev)
4. [Псевдо-ФС процессов (`/proc/*`)](#4-псевдо-фс-процессов-proc)
5. [Единый зеркальный экран и Terminal API (`term` и глобалы дисплея)](#5-единый-зеркальный-экран-и-terminal-api-term-и-глобалы-дисплея)
6. [Менеджер процессов (`_G.kernel.proc`)](#6-менеджер-процессов-_gkernelproc)
7. [Диспетчер системных вызовов (`_G.kernel`, `_G.SYS`, `_G.ERRNO`)](#7-диспетчер-системных-вызовов-_gkernel-_gsys-_gerrno)
8. [Подсистема Systemd и DAC-безопасность (`_G.systemd`)](#8-подсистема-systemd-и-dac-безопасность-_gsystemd)
9. [Пользовательский POSIX-шелл (`sh` / `bash`) и `shell` API](#9-пользовательский-posix-шелл-sh--bash-и-shell-api)
10. [Обнаружение оборудования (`_G.udev` / `_G.kernel.udev`)](#10-обнаружение-оборудования-_gudev--_gkerneludev)
11. [Сетевой стек и ядерный ICMP (`_G.LunaNet`)](#11-сетевой-стек-и-ядерный-icmp-_glunanet)

---

## 1. Архитектура и процесс загрузки

Luna OS — модульная POSIX-подобная операционная система для ComputerCraft / CC: Tweaked и Create: Computer Energetics (CEE).

```mermaid
flowchart TD
    ROM["CraftOS ROM BIOS"] --> Stage1["boot.lua (Stage 1: VFS, RAID-0, devfs, procfs, DAC)"]
    Stage1 --> DevFS["devfs (/dev/*)"]
    Stage1 --> ProcFS["procfs (/proc/*)"]
    Stage1 --> RAID0["RAID-0 хранилище (mem, mem2..memN)"]
    Stage1 --> Stage2["startup.lua (Stage 2: Ядро, Mirror Display, ProcMgr, Демоны)"]
    Stage2 --> Mirror["Единый зеркальный экран (mirrorTerm / _G.DUAL_TERM)"]
    Stage2 --> Syscall["Диспетчер Syscall (_G.kernel / _G.SYS)"]
    Stage2 --> ProcMgr["Менеджер процессов и FD (_G.kernel.proc)"]
    Stage2 --> Daemons["Фоновые демоны (cron, sshd, dhcpd, kernel ICMP)"]
    Stage2 --> Shell["Userland POSIX-шелл (/usr/bin/core/sh.lua)"]
```

### Этапы загрузки:
1. **Stage-1 (`boot.lua`):** Находит модули памяти CEE (`mem`, `mem2`..`memN`), монтирует `/dev/raid0` -> `/` и `/dev/boot` (`/mem/boot`) -> `/boot`, перехватывает глобальный `fs` с проверкой DAC-прав, `/dev/*`, `/proc/*` и защитой от выхода по `..` выше `/` (`cleanPath`), а оригинальные методы сохраняет в `_G.ORIG_FS`.
2. **Stage-2 (`startup.lua`):** Обнаруживает встроенный экран и внешние мониторы (с приоритетом CEE pin/hub мониторов), поднимает единый зеркальный экран (`mirrorTerm`), инициализирует `_G.kernel` и `_G.systemd`, запускает фоновые демоны и передаёт управление в `/usr/bin/core/sh.lua --login`.

---

## 2. Перехват файловой системы и VFS (`fs` API)

Все вызовы `fs.*` проходят через `boot.lua`. Нативные методы CraftOS сохранены в `_G.ORIG_FS` (`open`, `exists`, `isDir`, `isReadOnly`, `list`, `delete`, `makeDir`, `getSize`, `getFreeSpace`, `getCapacity`, `attributes`, `move`, `copy`, `find`, `complete`, `getDir`, `getName`, `combine`), а список дисков RAID-0 лежит в `_G.RAID_DRIVES`.

| Метод | Сигнатура | Техническое описание |
| :--- | :--- | :--- |
| `fs.open` | `fs.open(path, mode)` | Перехватывает `/dev/*`, `/proc/*`, `/boot/*` и чанки RAID-0. Проверяет DAC-права (`r`, `w`, `a`) через `systemd.checkAccess`. |
| `fs.exists` | `fs.exists(path)` | Проверяет существование узлов `/dev`, `/proc`, `/boot` и файлов на RAID-0. |
| `fs.isDir` | `fs.isDir(path)` | Определяет каталоги и виртуальные корни (`/dev`, `/proc`, `/proc/net`, `/boot`). |
| `fs.isReadOnly` | `fs.isReadOnly(path)` | Возвращает `true` для `/proc/*` и read-only узлов `/dev/*` (`/dev/zero`, `/dev/random`, `/dev/urandom`, `/dev/raid0`, `/dev/boot`). |
| `fs.makeDir` | `fs.makeDir(path)` | Создаёт каталоги с проверкой прав записи на родительский каталог. |
| `fs.delete` | `fs.delete(path)` | Удаляет файлы/папки после проверки прав; защищает виртуальные точки монтирования. |
| `fs.getSize` | `fs.getSize(path)` | Возвращает суммарный размер файла по чанкам RAID-0 или размер виртуального узла. |
| `fs.getFreeSpace` | `fs.getFreeSpace(path)` | Возвращает свободное место в `/boot` или во всём пуле RAID-0. |
| `fs.attributes` | `fs.attributes(path)` | Возвращает `{ size, isDir, isReadOnly, created, modified, mode, owner, group }`. |
| `fs.list` | `fs.list(path)` | Объединяет содержимое RAID-0, `/dev/*` или динамические файлы `/proc/*`. |
| `fs.copy` | `fs.copy(from, to)` | Потоковое копирование между разделами и чанками с проверкой прав. |
| `fs.move` | `fs.move(from, to)` | Перемещение файлов/каталогов с проверкой прав. |
| `fs.find` | `fs.find(wildcard)` | Поиск по маске в VFS. |
| `fs.complete` | `fs.complete(path, location, includeFiles, includeDirs)` | Автодополнение путей для шелла и CLI-утилит. |

---

## 3. Виртуальные устройства (`/dev/*`)

| Узел | Режимы | Описание |
| :--- | :--- | :--- |
| `/dev/null` | `r`, `w`, `a` | Отбрасывает всю запись; при чтении сразу возвращает EOF (`nil`). |
| `/dev/zero` | `r`, `rb` | Генерирует поток нулевых байтов (`\0`). |
| `/dev/random`, `/dev/urandom` | `r`, `rb` | Генератор псевдослучайных байтов. |
| `/dev/tty` | `r`, `w`, `a` | Активный терминальный поток текущего процесса/корутины. |
| `/dev/terminal`, `/dev/console` | `w`, `a` | Прямой вывод на встроенный экран компьютера. |
| `/dev/tty1` .. `/dev/ttyN` | `w`, `a` | Совместимые пути TTY (направляются на доступный терминал/монитор). |
| `/dev/mon0` .. `/dev/monN`, `/dev/mon`, `/dev/monitor` | `w`, `a` | Прямой вывод на подключённые внешние / CEE мониторы. |
| `/dev/speaker`, `/dev/speaker0`, `/dev/dsp`, `/dev/audio`, `/dev/sound` | `w`, `wb` | Аудио-поток: поддерживает бинарные PCM/DFPWM данные и текстовые команды нот (например, `echo "bell" > /dev/speaker`). |
| `/dev/raid0` | `r` | Устройство объединённого RAID-0 хранилища. |
| `/dev/boot` | `r` | Устройство загрузочного раздела (`/mem/boot`). |

---

## 4. Псевдо-ФС процессов (`/proc/*`)

| Путь | Описание |
| :--- | :--- |
| `/proc/uptime` | Время работы системы в секундах. |
| `/proc/meminfo` | Общая, свободная и занятая память по всем модулям хранения. |
| `/proc/version` | Строка версии ядра Luna OS. |
| `/proc/cpuinfo` | Архитектура и ID компьютера ComputerCraft. |
| `/proc/net/dev` | Счётчики RX/TX байтов и пакетов сетевого интерфейса. |

---

## 5. Единый зеркальный экран и Terminal API (`term` и глобалы дисплея)

Вместо раздельных независимых TTY-сессий Luna OS использует **единый зеркальный экран** (`mirrorTerm`). Весь вывод (`term`, `print`, `write`, `printError`) дублируется на встроенный экран и все подключённые мониторы одновременно с минимальным общим размером (`w`, `h`), чтобы интерфейс не обрезался.

### Глобальные объекты дисплея:
* **`_G.DUAL_TERM`**: Активный диспетчер `mirrorTerm`.
* **`_G._DEVICE_MONITORS`**: Таблица `table<string, table>`, связывающая имена и пути (`"/dev/mon1"`, `"mon1"`, `"/dev/terminal"`) с объектами мониторов.
* **`_G._MONITOR_LIST`**: Массив `{ name, dev, obj }` всех обнаруженных экранов (встроенный экран + CEE pin/hub мониторы + проводные/соседние мониторы).
* **`_G.term`**: Виртуализированный `vTerm`, учитывающий per-coroutine `term.redirect()` (`coroTerms[co]`), файловые дескрипторы процесса (`fd[1]`/`fd[2]`) и откатывающийся к `mirrorTerm`.
* **`_G._ORIG_WRITE` / `_G._ORIG_PRINT` / `_G._ORIG_PRINT_ERROR`**: Оригинальные функции вывода до перехвата через FD.

> **Примечание по legacy-командам:** `focus`, `chvt` и `tty` сохранены для совместимости скриптов и сообщают о работе в едином зеркальном режиме.

---

## 6. Менеджер процессов (`_G.kernel.proc`)

`_G.kernel.proc` управляет кооперативными процессами, их рабочими каталогами (`cwd`), переменными окружения (`env`), дескрипторами (`fds` 0/1/2+), пайпами и кодами возврата.

| Метод | Сигнатура | Описание |
| :--- | :--- | :--- |
| `kernel.proc.spawn` | `spawn(name, cmd, user, ppid, opts)` | Создаёт процесс и корутину (`opts.fn`), наследует `cwd`/`env`/`fds` от родителя, регистрирует в `procThreads` и возвращает `pid`. |
| `kernel.proc.wait` | `wait(pid)` | Ожидает завершения `pid` (состояние `"Z"`), очищает запись процесса, обновляет `env["?"]` родителя и возвращает `exitCode`. |
| `kernel.proc.kill` | `kill(pid, sig)` | Отправляет сигнал `sig` (по умолчанию `15`) процессу `pid` (PID 1 защищён). |
| `kernel.proc.get` | `get(pid)` | Возвращает дескриптор процесса по `pid`. |
| `kernel.proc.current` | `current()` | Возвращает запись процесса для текущей корутины (fallback — PID 2). |
| `kernel.proc.list` | `list()` | Возвращает список процессов `{ pid, ppid, user, name, cmd, state, startTime, exitCode, cwd }`. |

---

## 7. Диспетчер системных вызовов (`_G.kernel`, `_G.SYS`, `_G.ERRNO`)

Системные вызовы выполняются через `_G.kernel.syscall(idOrName, ...)` или `_G.syscall(idOrName, ...)`. Поддерживаются как числовые константы `SYS.*`, так и строковые имена в нижнем регистре.

### Быстрые методы `_G.kernel`:
* `kernel.version` (`"Luna Kernel 0.2"`) и `kernel.bios` (`"Luna BIOS v0.2"`)
* `kernel.uptime()` -> `SYS.UPTIME`
* `kernel.getUser()` -> `SYS.GETUSER`
* `kernel.setUser(u)` -> `SYS.SETUSER`
* `kernel.getHome(u)` -> `SYS.GETHOME`
* `kernel.getConfigDir(app, u)` -> `SYS.GETCONFIG`
* `kernel.getHostname()` -> `SYS.HOSTNAME`
* `kernel.sync()` -> `SYS.SYNC`
* `kernel.proc` -> таблица менеджера процессов
* `kernel.udev` -> модуль `udev`
* `kernel.syscall(id, ...)` -> диспетчер системных вызовов

### Полная таблица системных вызовов (`_G.SYS`):

| Константа | Код | Имя (строка) | Аргументы | Возвращает | Описание |
| :--- | :---: | :--- | :--- | :--- | :--- |
| `SYS.EXIT` | `1` | `"exit"` | `(code)` | *(бросает выход)* | Записывает `exitCode` процесса и завершает корутину внутри `proc.spawn`. |
| `SYS.SPAWN` | `2` | `"spawn"` | `(name, cmd, targetUser, ppid, opts)` | `pid` или `nil, err, errno` | Создаёт дочерний процесс (запуск от другого пользователя только для `root`). |
| `SYS.READ` | `3` | `"read"` | `(fd, count)` | `data` или `nil, err, errno` | Читает данные из дескриптора `fd` процесса (stdin/pipe/файл). |
| `SYS.WRITE` | `4` | `"write"` | `(fd, data)` | `bytes` или `nil, err, errno` | Пишет данные в дескриптор `fd` процесса (stdout/stderr/pipe/файл). |
| `SYS.OPEN` | `5` | `"open"` | `(path, mode)` | `fd` или `nil, err, errno` | Открывает файл в таблицу дескрипторов процесса. |
| `SYS.CLOSE` | `6` | `"close"` | `(fd)` | `0` или `nil, err, errno` | Закрывает открытый дескриптор. |
| `SYS.WAIT` | `7` | `"wait"` | `(pid)` | `exitCode` или `nil, err, errno` | Ожидает завершения дочернего процесса `pid` и возвращает код выхода. |
| `SYS.CHDIR` | `12` | `"chdir"` | `(newPath)` | `0` или `nil, err, errno` | Меняет `cwd` текущего процесса (и `shell.setDir`) с проверкой DAC `"x"`. |
| `SYS.GETPID` | `20` | `"getpid"` | `()` | `pid` | Возвращает PID текущего процесса. |
| `SYS.SETUID` | `23` | `"setuid"` | `(newUser)` | `0` или `nil, err, errno` | Псевдоним `SYS.SETUSER`. |
| `SYS.GETUID` | `24` | `"getuid"` | `()` | `username` | Псевдоним `SYS.GETUSER`. |
| `SYS.SYNC` | `36` | `"sync"` | `()` | `0` | Синхронизирует состояние ФС. |
| `SYS.KILL` | `37` | `"kill"` | `(pid, sig)` | `0` или `nil, err, errno` | Завершает процесс `pid` (проверка владельца или `root`). |
| `SYS.PIPE` | `42` | `"pipe"` | `()` | `rFd, wFd` | Создаёт парный буфер-пайп в таблице FD процесса. |
| `SYS.DUP2` | `63` | `"dup2"` | `(oldFd, newFd)` | `newFd` или `nil, err, errno` | Дублирует `oldFd` на `newFd` (перенаправление fd 0/1/2). |
| `SYS.GETPPID` | `64` | `"getppid"` | `()` | `ppid` | Возвращает PID родительского процесса. |
| `SYS.REBOOT` | `88` | `"reboot"` | `()` | `void` или `nil, err, errno` | Синхронизация и перезагрузка (только `root`). |
| `SYS.POWEROFF` | `89` | `"poweroff"` | `()` | `void` или `nil, err, errno` | Синхронизация и выключение (только `root`). |
| `SYS.UPTIME` | `116` | `"uptime"` | `()` | `number` | Возвращает `os.clock()`. |
| `SYS.UNAME` | `122` | `"uname"` | `()` | `table` | Возвращает `{ sysname, nodename, release, version, machine }`. |
| `SYS.PROCLIST` | `150` | `"proclist"` | `()` | `table` | Возвращает `proc_mgr.list()`. |
| `SYS.CHECKACCESS` | `151` | `"checkaccess"` | `(path, req)` | `boolean` | Проверяет DAC-права (`"r"`, `"w"`, `"x"`) для вызывающего. |
| `SYS.GETUSER` | `152` | `"getuser"` | `()` | `username` | Возвращает активного пользователя (`_G.CURRENT_USER`). |
| `SYS.SETUSER` | `153` | `"setuser"` | `(newUser)` | `0` или `nil, err, errno` | Меняет пользователя (только `root`). |
| `SYS.HOSTNAME` | `154` | `"hostname"` | `([newHostname])` | `hostname` или `0` | Читает или изменяет `/etc/hostname` (только `root`). |
| `SYS.USERADD` | `160` | `"useradd"` | `(username, password, uid, gid, gecos, home, shell_path)` | `userObj` или `nil, err, errno` | Создаёт нового пользователя (только `root`). |
| `SYS.USERDEL` | `161` | `"userdel"` | `(username, removeHome)` | `0` или `nil, err, errno` | Удаляет пользователя (только `root`). |
| `SYS.DEVLIST` | `170` | `"devlist"` | `()` | `table` | Возвращает список устройств, типов, интерфейсов и методов. |
| `SYS.GETHOME` | `180` | `"gethome"` | `([targetUser])` | `string` | Возвращает домашний каталог пользователя. |
| `SYS.GETCONFIG` | `181` | `"getconfig"` | `(appName, [targetUser])` | `string` | Возвращает `/etc/conf/<appName>` (`root`) или `<home>/.config/<appName>`. |
| `SYS.GETENV` | `182` | `"getenv"` | `(key)` | `string?` | Читает переменную окружения текущего процесса. |
| `SYS.SETENV` | `183` | `"setenv"` | `(key, val)` | `0` | Устанавливает переменную окружения текущего процесса. |
| `SYS.GETCWD` | `184` | `"getcwd"` | `()` | `string` | Возвращает текущий рабочий каталог процесса. |

### Коды ошибок (`_G.ERRNO`):
* `ERRNO.EPERM` (`1`): Operation not permitted
* `ERRNO.ENOENT` (`2`): No such file or directory
* `ERRNO.ESRCH` (`3`): No such process
* `ERRNO.EACCES` (`13`): Permission denied
* `ERRNO.EINVAL` (`22`): Invalid argument

---

## 8. Подсистема Systemd и DAC-безопасность (`_G.systemd`)

Реализовано в `/etc/systemd.lua` (`repo/core/systemd/systemd.lua`):

* `systemd.init()` — Инициализирует `/etc/passwd`, `/etc/shadow`, `/etc/group`, `/etc/sudoers` и `/etc/perms.db`.
* `systemd.hashPassword(plainPassword)` — Хеширует пароль с солью.
* `systemd.verifyPassword(username, candidatePassword)` — Проверяет пароль по `/etc/shadow`.
* `systemd.setPassword(username, newPlainPassword)` — Обновляет хеш пароля.
* `systemd.getUser(username)` / `systemd.getUserByUid(uid)` — Возвращает данные пользователя.
* `systemd.getUserHome(username)` — Возвращает домашний каталог пользователя.
* `systemd.loadPasswd()` / `systemd.savePasswd(users)` — Читает/сохраняет `/etc/passwd` и `/etc/shadow`.
* `systemd.addUser(username, password, uid, gid, gecos, home, shell_path)` — Создаёт аккаунт и домашний каталог.
* `systemd.delUser(username, removeHome)` — Удаляет аккаунт (и опционально домашний каталог).
* `systemd.loadPerms()` / `systemd.savePerms(perms)` — Загружает/сохраняет базу DAC-прав.
* `systemd.getFileAttr(path)` — Возвращает `{ owner, group, mode }`.
* `systemd.setFileAttr(path, owner, group, mode)` — Назначает владельца, группу и права.
* `systemd.checkAccess(path, user, req)` — Проверяет `'r'`, `'w'`, `'x'` для пользователя.
* `systemd.checkSudoers(username)` — Проверяет права в `/etc/sudoers` (пользователь и группы `%wheel`, `%sudo`).

---

## 9. Пользовательский POSIX-шелл (`sh` / `bash`) и `shell` API

Интерактивный шелл и выполнение скриптов реализованы в `/usr/bin/core/sh.lua` (и `/usr/bin/core/bash.lua`).

### Возможности и окружение:
* **Запуск процессов:** Внешние `.lua`-программы загружаются через `loadfile(full, "t", childEnv)` и выполняются через `_G.kernel.proc.spawn` + `_G.kernel.proc.wait`, передавая точный `exitCode` в `$?`, `&&`, `||` и `;`.
* **Встроенные команды:** `echo`, `test` / `[`, `export`, `read`, `cd` (с нормализацией `..` не выше `/`), `pwd`, `env`, `exit`, `true`, `false`, а также `if`/`elif`/`else`/`fi`, `for`, `while` и функции.
* **Пайпы (`|`) и перенаправления (`>`, `>>`, `<`, `/dev/monN`):**
  * Вывод захватывается курсор-осведомлённым `captureTerm` (отслеживает `cx`, `cy`, `setCursorPos`, `scroll` и реальный `oldTerm.getSize()`).
  * При пайпе (`cmd1 | cmd2`) в `childEnv` передаются `read()`, `io.read(fmt)` и флаг `_PIPE_STDIN = true`, чтобы CLI-утилиты читали данные из stdin.
* **`shell` API в `childEnv`:**
  * `shell.getRunningProgram()` возвращает точный путь к запущенному `.lua`-скрипту (`full`) даже при запуске из `sh`/`bash`.
  * Доступны `shell.resolveProgram(cmd)`, `shell.programs()`, `shell.complete(line)`, `shell.resolve(path)`, `shell.dir()`, `shell.setDir(dir)`, `shell.setPath(path)`, `shell.setAlias(alias, target)`.

---

## 10. Обнаружение оборудования (`_G.udev` / `_G.kernel.udev`)

Реализовано в `/usr/bin/core/udev.lua` (`repo/core/systemd/udev.lua`):

* `udev.list()` — Перечисляет периферию CC:Tweaked, шины CEE, pin/hub мониторы (`cee.getMonitors`, `cee.listHubs`), диски, динамики и модемы.
* `udev.find(filter)` — Ищет устройства по типу, стороне или атрибутам.
* `udev.get(query)` — Находит одно устройство по `/dev/*`, имени или ID.

---

## 11. Сетевой стек и ядерный ICMP (`_G.LunaNet`)

Реализовано в `/usr/bin/core/net.lua` (`repo/core/iproute2/net.lua`):

* `net.getStats()` — Возвращает `{ rx_bytes, tx_bytes, rx_packets, tx_packets }`.
* `net.trackTX(bytes)` / `net.trackRX(bytes)` — Обновляет счётчики трафика.
* `net.getMAC()` — Возвращает детерминированный MAC-адрес компьютера.
* `net.loadConfig()` / `net.saveConfig(conf)` — Читает/сохраняет `/etc/conf/network.conf`.
* `net.checkPinStatus(overridePin)` — Проверяет доступность сигнального пина CEE или шины Fabric.
* `net.resolveHost(target, timeout, overridePin)` — Резолвит имя хоста через `/etc/hosts` или DNS.
* `net.resolve(targetIP, pin, timeout)` — Выполняет ARP/поиск соседа по IP.
* `net.request(targetIP, port, payload, timeout, overridePin)` — Отправляет запрос и ждёт ответ.
* `net.send(targetIP, port, payload, overridePin, reqId)` — Отправляет структурированный пакет `LUNA_NET`.
* `net.dhcpClient(timeout, overridePin)` — Запрашивает IP, маску, шлюз и DNS по DHCP.

### Ядерный ICMP-ответчик:
В фоновом цикле `startup.lua` (`_G._KERNEL_ICMP = true`) перехватываются события `cee_message`, `cee_packet` и `modem_message`: на пакеты `PING`, адресованные локальному IP, ядро автоматически отвечает `PONG`.

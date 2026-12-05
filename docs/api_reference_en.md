# Luna OS: Kernel & Subsystems Developer API Reference

A complete technical specification of all methods, system calls, process-management primitives, virtual device nodes, and runtime abstractions provided or intercepted by **Luna OS** across `boot.lua` (Stage-1 Bootloader/VFS), `startup.lua` (Stage-2 Systemd/Kernel), and core libraries.

---

## Table of Contents

1. [Architecture & Boot Pipeline](#1-architecture--boot-pipeline)
2. [Filesystem Interception & VFS (`fs` API)](#2-filesystem-interception--vfs-fs-api)
3. [Virtual Device Nodes (`/dev/*`)](#3-virtual-device-nodes-dev)
4. [Process Pseudo-Filesystem (`/proc/*`)](#4-process-pseudo-filesystem-proc)
5. [Unified Mirrored Display & Terminal API (`term` & Display Globals)](#5-unified-mirrored-display--terminal-api-term--display-globals)
6. [Process Manager (`_G.kernel.proc`)](#6-process-manager-_gkernelproc)
7. [Kernel Syscall Dispatcher (`_G.kernel`, `_G.SYS`, `_G.ERRNO`)](#7-kernel-syscall-dispatcher-_gkernel-_gsys-_gerrno)
8. [Systemd Subsystem & DAC Security (`_G.systemd`)](#8-systemd-subsystem--dac-security-_gsystemd)
9. [Userland POSIX Shell (`sh` / `bash`) & `shell` API](#9-userland-posix-shell-sh--bash--shell-api)
10. [Hardware Discovery (`_G.udev` / `_G.kernel.udev`)](#10-hardware-discovery-_gudev--_gkerneludev)
11. [Networking Layer & Kernel ICMP (`_G.LunaNet`)](#11-networking-layer--kernel-icmp-_glunanet)

---

## 1. Architecture & Boot Pipeline

Luna OS is a modular, POSIX-like operating system for ComputerCraft / CC: Tweaked and Create: Computer Energetics (CEE).

```mermaid
flowchart TD
    ROM["CraftOS ROM BIOS"] --> Stage1["boot.lua (Stage 1: VFS, RAID-0, devfs, procfs, DAC)"]
    Stage1 --> DevFS["devfs (/dev/*)"]
    Stage1 --> ProcFS["procfs (/proc/*)"]
    Stage1 --> RAID0["RAID-0 Block Layer (mem, mem2..memN)"]
    Stage1 --> Stage2["startup.lua (Stage 2: Kernel, Mirror Display, ProcMgr, Daemons)"]
    Stage2 --> Mirror["Unified Mirrored Display (mirrorTerm / _G.DUAL_TERM)"]
    Stage2 --> Syscall["Kernel Syscall Dispatcher (_G.kernel / _G.SYS)"]
    Stage2 --> ProcMgr["Process & FD Manager (_G.kernel.proc)"]
    Stage2 --> Daemons["Background Daemons (cron, sshd, dhcpd, kernel ICMP)"]
    Stage2 --> Shell["Userland POSIX Shell (/usr/bin/core/sh.lua)"]
```

### Boot Sequence:
1. **Stage-1 (`boot.lua`):** Discovers CEE memory modules (`mem`, `mem2`..`memN`), mounts `/dev/raid0` -> `/` and `/dev/boot` (`/mem/boot`) -> `/boot`, hooks the global `fs` API with DAC checks, `/dev/*`, `/proc/*`, and `..` root clamping (`cleanPath`), and preserves raw CraftOS methods in `_G.ORIG_FS`.
2. **Stage-2 (`startup.lua`):** Discovers built-in and attached monitors (prioritizing CEE pin/hub monitors), initializes the unified mirrored display (`mirrorTerm`), initializes `_G.kernel` and `_G.systemd`, starts background daemons, and hands off interactive sessions to `/usr/bin/core/sh.lua --login`.

---

## 2. Filesystem Interception & VFS (`fs` API)

All `fs.*` calls pass through `boot.lua`. Raw CraftOS implementations are preserved in `_G.ORIG_FS` (`open`, `exists`, `isDir`, `isReadOnly`, `list`, `delete`, `makeDir`, `getSize`, `getFreeSpace`, `getCapacity`, `attributes`, `move`, `copy`, `find`, `complete`, `getDir`, `getName`, `combine`), and discovered RAID drives are listed in `_G.RAID_DRIVES`.

| Method | Signature | Technical Description |
| :--- | :--- | :--- |
| `fs.open` | `fs.open(path, mode)` | Intercepts `/dev/*`, `/proc/*`, `/boot/*`, and striped RAID-0 chunks. Enforces DAC (`r`, `w`, `a`) via `systemd.checkAccess`. |
| `fs.exists` | `fs.exists(path)` | Checks virtual `/dev`, `/proc`, `/boot`, and RAID-0 files. |
| `fs.isDir` | `fs.isDir(path)` | Identifies directories and virtual mount roots (`/dev`, `/proc`, `/proc/net`, `/boot`). |
| `fs.isReadOnly` | `fs.isReadOnly(path)` | Returns `true` for `/proc/*` and read-only `/dev/*` nodes (`/dev/zero`, `/dev/random`, `/dev/urandom`, `/dev/raid0`, `/dev/boot`). |
| `fs.makeDir` | `fs.makeDir(path)` | Creates directories on RAID-0 / `/boot` after DAC parent write checks. |
| `fs.delete` | `fs.delete(path)` | Deletes files/directories after DAC write checks; blocks deletion of protected virtual paths. |
| `fs.getSize` | `fs.getSize(path)` | Computes exact size across RAID-0 chunks or dynamic virtual nodes. |
| `fs.getFreeSpace` | `fs.getFreeSpace(path)` | Returns free space across `/boot` or the combined RAID-0 pool. |
| `fs.attributes` | `fs.attributes(path)` | Returns `{ size, isDir, isReadOnly, created, modified, mode, owner, group }`. |
| `fs.list` | `fs.list(path)` | Lists merged RAID-0 entries, `/dev/*` nodes, or `/proc/*` dynamic entries. |
| `fs.copy` | `fs.copy(from, to)` | Streaming copy across mounts and RAID-0 chunks with DAC checks. |
| `fs.move` | `fs.move(from, to)` | Moves files/directories across mounts with DAC checks. |
| `fs.find` | `fs.find(wildcard)` | Glob pattern matching across VFS paths. |
| `fs.complete` | `fs.complete(path, location, includeFiles, includeDirs)` | Path completion for shell and CLI tools. |

---

## 3. Virtual Device Nodes (`/dev/*`)

| Node | Modes | Description |
| :--- | :--- | :--- |
| `/dev/null` | `r`, `w`, `a` | Discards all written bytes; reads return immediate EOF (`nil`). |
| `/dev/zero` | `r`, `rb` | Produces binary zeros (`\0`). |
| `/dev/random`, `/dev/urandom` | `r`, `rb` | Pseudorandom byte stream generator. |
| `/dev/tty` | `r`, `w`, `a` | Active terminal stream for the calling process/coroutine. |
| `/dev/terminal`, `/dev/console` | `w`, `a` | Direct output sink to the primary computer terminal. |
| `/dev/tty1` .. `/dev/ttyN` | `w`, `a` | Legacy TTY device paths (routed to available terminal/monitor). |
| `/dev/mon0` .. `/dev/monN`, `/dev/mon`, `/dev/monitor` | `w`, `a` | Direct output sinks for attached peripheral / CEE monitors. |
| `/dev/speaker`, `/dev/speaker0`, `/dev/dsp`, `/dev/audio`, `/dev/sound` | `w`, `wb` | Audio sink supporting both raw PCM/DFPWM chunks and text note commands (e.g. `echo "bell" > /dev/speaker`). |
| `/dev/raid0` | `r` | Raw RAID-0 block metadata / device node. |
| `/dev/boot` | `r` | Primary boot partition device node (`/mem/boot`). |

---

## 4. Process Pseudo-Filesystem (`/proc/*`)

| File Path | Description |
| :--- | :--- |
| `/proc/uptime` | System uptime in seconds. |
| `/proc/meminfo` | Total, free, and used storage metrics across memory modules. |
| `/proc/version` | Luna OS kernel version string. |
| `/proc/cpuinfo` | Host architecture and ComputerCraft computer ID. |
| `/proc/net/dev` | Network interface RX/TX byte and packet counters. |

---

## 5. Unified Mirrored Display & Terminal API (`term` & Display Globals)

Luna OS uses a **unified mirrored display** (`mirrorTerm`) instead of isolated per-TTY sessions. All terminal output (`term`, `print`, `write`, `printError`) is mirrored across the built-in chassis screen and every attached monitor simultaneously, using the smallest shared dimensions (`w`, `h`) so layouts never clip.

### Display Globals:
* **`_G.DUAL_TERM`**: The active `mirrorTerm` dispatcher table.
* **`_G._DEVICE_MONITORS`**: `table<string, table>` mapping device names/paths (e.g. `"/dev/mon1"`, `"mon1"`, `"/dev/terminal"`) to monitor terminal objects.
* **`_G._MONITOR_LIST`**: Array of `{ name, dev, obj }` entries for all discovered screens (built-in + CEE pin/hub monitors + wired/adjacent monitors).
* **`_G.term`**: Virtualized `vTerm` dispatcher that respects per-coroutine `term.redirect()` targets (`coroTerms[co]`), process file descriptors (`fd[1]`/`fd[2]`), and falls back to `mirrorTerm`.
* **`_G._ORIG_WRITE` / `_G._ORIG_PRINT` / `_G._ORIG_PRINT_ERROR`**: Original unhooked CraftOS output functions saved before FD redirection.

> **Note on legacy TTY APIs:** `focus`, `chvt`, and `tty` remain installed for script compatibility, reporting unified mirrored display status cleanly.

---

## 6. Process Manager (`_G.kernel.proc`)

`_G.kernel.proc` manages cooperative userland processes, per-process working directories (`cwd`), environment tables (`env`), file descriptors (`fds` 0/1/2+), pipes, and exit codes.

| Method | Signature | Description |
| :--- | :--- | :--- |
| `kernel.proc.spawn` | `spawn(name, cmd, user, ppid, opts)` | Creates a process entry and coroutine (`opts.fn`), inherits `cwd`/`env`/`fds` from parent, registers it in `procThreads`, and returns `pid`. |
| `kernel.proc.wait` | `wait(pid)` | Blocks until `pid` enters zombie state (`"Z"`), reaps it, updates parent `env["?"]`, and returns `exitCode`. |
| `kernel.proc.kill` | `kill(pid, sig)` | Sends signal `sig` (default `15`) to `pid`; terminates process (protected PID 1). |
| `kernel.proc.get` | `get(pid)` | Returns process table entry for `pid`. |
| `kernel.proc.current` | `current()` | Returns process table entry for the currently running coroutine (falls back to PID 2). |
| `kernel.proc.list` | `list()` | Returns sanitized array of active processes `{ pid, ppid, user, name, cmd, state, startTime, exitCode, cwd }`. |

---

## 7. Kernel Syscall Dispatcher (`_G.kernel`, `_G.SYS`, `_G.ERRNO`)

System calls are invoked via `_G.kernel.syscall(idOrName, ...)` or `_G.syscall(idOrName, ...)`. Both numeric `SYS.*` constants and lowercase string names are accepted.

### Convenience Methods on `_G.kernel`:
* `kernel.version` (`"Luna Kernel 0.2"`) and `kernel.bios` (`"Luna BIOS v0.2"`)
* `kernel.uptime()` -> `SYS.UPTIME`
* `kernel.getUser()` -> `SYS.GETUSER`
* `kernel.setUser(u)` -> `SYS.SETUSER`
* `kernel.getHome(u)` -> `SYS.GETHOME`
* `kernel.getConfigDir(app, u)` -> `SYS.GETCONFIG`
* `kernel.getHostname()` -> `SYS.HOSTNAME`
* `kernel.sync()` -> `SYS.SYNC`
* `kernel.proc` -> Process Manager table
* `kernel.udev` -> Udev module table
* `kernel.syscall(id, ...)` -> Syscall dispatcher

### Complete Syscall Table (`_G.SYS`):

| Constant | Code | String Name | Arguments | Returns | Description |
| :--- | :---: | :--- | :--- | :--- | :--- |
| `SYS.EXIT` | `1` | `"exit"` | `(code)` | *(throws exit)* | Sets process `exitCode` and terminates process cleanly inside `proc.spawn`. |
| `SYS.SPAWN` | `2` | `"spawn"` | `(name, cmd, targetUser, ppid, opts)` | `pid` or `nil, err, errno` | Spawns a child process (only `root` may spawn as another user). |
| `SYS.READ` | `3` | `"read"` | `(fd, count)` | `data` or `nil, err, errno` | Reads from process file descriptor `fd` (stdin/pipe/file). |
| `SYS.WRITE` | `4` | `"write"` | `(fd, data)` | `bytes` or `nil, err, errno` | Writes string/bytes to process file descriptor `fd` (stdout/stderr/pipe/file). |
| `SYS.OPEN` | `5` | `"open"` | `(path, mode)` | `fd` or `nil, err, errno` | Opens a file into the calling process's FD table. |
| `SYS.CLOSE` | `6` | `"close"` | `(fd)` | `0` or `nil, err, errno` | Closes an open file descriptor. |
| `SYS.WAIT` | `7` | `"wait"` | `(pid)` | `exitCode` or `nil, err, errno` | Waits for child `pid` to exit and returns its exit code. |
| `SYS.CHDIR` | `12` | `"chdir"` | `(newPath)` | `0` or `nil, err, errno` | Changes calling process `cwd` (and syncs `shell.setDir`) after DAC `"x"` check. |
| `SYS.GETPID` | `20` | `"getpid"` | `()` | `pid` | Returns calling process PID. |
| `SYS.SETUID` | `23` | `"setuid"` | `(newUser)` | `0` or `nil, err, errno` | Alias of `SYS.SETUSER`. |
| `SYS.GETUID` | `24` | `"getuid"` | `()` | `username` | Alias of `SYS.GETUSER`. |
| `SYS.SYNC` | `36` | `"sync"` | `()` | `0` | Flushes / syncs filesystem state. |
| `SYS.KILL` | `37` | `"kill"` | `(pid, sig)` | `0` or `nil, err, errno` | Terminates target PID (enforces owner/root check). |
| `SYS.PIPE` | `42` | `"pipe"` | `()` | `rFd, wFd` | Allocates an in-memory pipe pair in the calling process's FD table. |
| `SYS.DUP2` | `63` | `"dup2"` | `(oldFd, newFd)` | `newFd` or `nil, err, errno` | Duplicates `oldFd` onto `newFd` (e.g. redirecting fd 0/1/2). |
| `SYS.GETPPID` | `64` | `"getppid"` | `()` | `ppid` | Returns parent PID of calling process. |
| `SYS.REBOOT` | `88` | `"reboot"` | `()` | `void` or `nil, err, errno` | Syncs and reboots machine (`root` only). |
| `SYS.POWEROFF` | `89` | `"poweroff"` | `()` | `void` or `nil, err, errno` | Syncs and shuts down machine (`root` only). |
| `SYS.UPTIME` | `116` | `"uptime"` | `()` | `number` | Returns `os.clock()`. |
| `SYS.UNAME` | `122` | `"uname"` | `()` | `table` | Returns `{ sysname, nodename, release, version, machine }`. |
| `SYS.PROCLIST` | `150` | `"proclist"` | `()` | `table` | Returns `proc_mgr.list()`. |
| `SYS.CHECKACCESS` | `151` | `"checkaccess"` | `(path, req)` | `boolean` | Evaluates DAC access (`"r"`, `"w"`, `"x"`) for caller. |
| `SYS.GETUSER` | `152` | `"getuser"` | `()` | `username` | Returns active user (`_G.CURRENT_USER`). |
| `SYS.SETUSER` | `153` | `"setuser"` | `(newUser)` | `0` or `nil, err, errno` | Switches user identity (`root` only). |
| `SYS.HOSTNAME` | `154` | `"hostname"` | `([newHostname])` | `hostname` or `0` | Gets hostname, or sets `/etc/hostname` (`root` only). |
| `SYS.USERADD` | `160` | `"useradd"` | `(username, password, uid, gid, gecos, home, shell_path)` | `userObj` or `nil, err, errno` | Creates a new user (`root` only). |
| `SYS.USERDEL` | `161` | `"userdel"` | `(username, removeHome)` | `0` or `nil, err, errno` | Deletes a user (`root` only). |
| `SYS.DEVLIST` | `170` | `"devlist"` | `()` | `table` | Lists discovered hardware devices, types, interfaces, and methods. |
| `SYS.GETHOME` | `180` | `"gethome"` | `([targetUser])` | `string` | Returns home directory for `targetUser` (default caller). |
| `SYS.GETCONFIG` | `181` | `"getconfig"` | `(appName, [targetUser])` | `string` | Returns `/etc/conf/<appName>` (for `root`) or `<home>/.config/<appName>`. |
| `SYS.GETENV` | `182` | `"getenv"` | `(key)` | `string?` | Reads environment variable from current process `env`. |
| `SYS.SETENV` | `183` | `"setenv"` | `(key, val)` | `0` | Sets environment variable in current process `env`. |
| `SYS.GETCWD` | `184` | `"getcwd"` | `()` | `string` | Returns current process working directory. |

### Error Codes (`_G.ERRNO`):
* `ERRNO.EPERM` (`1`): Operation not permitted
* `ERRNO.ENOENT` (`2`): No such file or directory
* `ERRNO.ESRCH` (`3`): No such process
* `ERRNO.EACCES` (`13`): Permission denied
* `ERRNO.EINVAL` (`22`): Invalid argument

---

## 8. Systemd Subsystem & DAC Security (`_G.systemd`)

Implemented in `/etc/systemd.lua` (`repo/core/systemd/systemd.lua`):

* `systemd.init()` — Initializes `/etc/passwd`, `/etc/shadow`, `/etc/group`, `/etc/sudoers`, and `/etc/perms.db`.
* `systemd.hashPassword(plainPassword)` — Generates salted password hash.
* `systemd.verifyPassword(username, candidatePassword)` — Verifies user password against `/etc/shadow`.
* `systemd.setPassword(username, newPlainPassword)` — Updates password hash.
* `systemd.getUser(username)` / `systemd.getUserByUid(uid)` — Looks up user metadata.
* `systemd.getUserHome(username)` — Resolves home path.
* `systemd.loadPasswd()` / `systemd.savePasswd(users)` — Reads/writes `/etc/passwd` & `/etc/shadow`.
* `systemd.addUser(username, password, uid, gid, gecos, home, shell_path)` — Creates user + home directory.
* `systemd.delUser(username, removeHome)` — Deletes user (and optionally home directory).
* `systemd.loadPerms()` / `systemd.savePerms(perms)` — Loads/saves DAC permission database.
* `systemd.getFileAttr(path)` — Returns `{ owner, group, mode }`.
* `systemd.setFileAttr(path, owner, group, mode)` — Sets owner, group, and symbolic/octal permissions.
* `systemd.checkAccess(path, user, req)` — Evaluates `'r'`, `'w'`, `'x'` access for `user`.
* `systemd.checkSudoers(username)` — Checks user and group (`%wheel`, `%sudo`) entries in `/etc/sudoers`.

---

## 9. Userland POSIX Shell (`sh` / `bash`) & `shell` API

Interactive and script execution is handled by `/usr/bin/core/sh.lua` (and `/usr/bin/core/bash.lua`).

### Execution & Features:
* **Process Spawning:** External `.lua` commands run via `loadfile(full, "t", childEnv)` + `_G.kernel.proc.spawn` + `_G.kernel.proc.wait`, returning the exact `exitCode` to `$?`, `&&`, `||`, and `;`.
* **Builtins:** `echo`, `test` / `[`, `export`, `read`, `cd` (with `..` normalization above `/`), `pwd`, `env`, `exit`, `true`, `false`, plus `if`/`elif`/`else`/`fi`, `for`, `while`, and shell functions.
* **Pipes (`|`) & Redirection (`>`, `>>`, `<`, `/dev/monN`):**
  * Output is captured via a cursor-aware `captureTerm` (tracking `cx`, `cy`, `setCursorPos`, `scroll`, and actual `oldTerm.getSize()`).
  * When piped (`cmd1 | cmd2`), `childEnv` injects `read()`, `io.read(fmt)`, and `_PIPE_STDIN = true` into the downstream command so CLI utilities can read line-by-line or `*a` from `stdin`.
* **`shell` API in `childEnv`:**
  * `shell.getRunningProgram()` returns the exact path of the executed `.lua` file (`full`), even when invoked from `sh`/`bash`.
  * `shell.resolveProgram(cmd)`, `shell.programs()`, `shell.complete(line)`, `shell.resolve(path)`, `shell.dir()`, `shell.setDir(dir)`, `shell.setPath(path)`, `shell.setAlias(alias, target)`.

---

## 10. Hardware Discovery (`_G.udev` / `_G.kernel.udev`)

Implemented in `/usr/bin/core/udev.lua` (`repo/core/systemd/udev.lua`):

* `udev.list()` — Enumerates all attached CC:Tweaked peripherals, CEE network/signal buses, pin/hub monitors (`cee.getMonitors`, `cee.listHubs`), drives, speakers, and modems.
* `udev.find(filter)` — Filters discovered devices by type, side, or attribute table.
* `udev.get(query)` — Resolves a single device by `/dev/*` path, name, or peripheral ID.

---

## 11. Networking Layer & Kernel ICMP (`_G.LunaNet`)

Implemented in `/usr/bin/core/net.lua` (`repo/core/iproute2/net.lua`):

* `net.getStats()` — Returns `{ rx_bytes, tx_bytes, rx_packets, tx_packets }`.
* `net.trackTX(bytes)` / `net.trackRX(bytes)` — Updates interface traffic counters.
* `net.getMAC()` — Returns deterministic MAC address for the host computer.
* `net.loadConfig()` / `net.saveConfig(conf)` — Loads/saves `/etc/conf/network.conf`.
* `net.checkPinStatus(overridePin)` — Checks active CEE signal pin or Fabric bus availability.
* `net.resolveHost(target, timeout, overridePin)` — Resolves hostname via `/etc/hosts` or DNS query.
* `net.resolve(targetIP, pin, timeout)` — Performs ARP/neighbor discovery for `targetIP`.
* `net.request(targetIP, port, payload, timeout, overridePin)` — Sends a packet and awaits matching response.
* `net.send(targetIP, port, payload, overridePin, reqId)` — Sends a structured `LUNA_NET` packet.
* `net.dhcpClient(timeout, overridePin)` — Requests IP, netmask, gateway, and DNS lease via DHCP.

### Kernel ICMP Echo Responder:
`startup.lua` handles `cee_message`, `cee_packet`, and `modem_message` in the background kernel loop (`_G._KERNEL_ICMP = true`) and automatically replies `PONG` to `PING` packets addressed to the local host IP.

# Soma — plan

Status: planned 2026-12-27, with Akusen's choices (§9). Phases 0 to 7 built
the same day; not released, and it needs a Genoma newer than 0.1.56.

## 1. What it is

The system monitor of the Bioma suite, written in Luau on Genoma and opened
as a `g.window` (`app_id = "dev.akusen.soma"`). Named for the body: an
organism's, and the cell's. Launchers find it as *System monitor*.

It answers three questions, in this order: how is the machine, who is
using it, and how do I stop that one. Bioma's vitals cell answers the first
at a glance; Soma is where one goes from there.

Principles carried over from Bioma:

- **Movement means something.** A trace moves because a sample came in. A
  vital sign with nothing to report lies flat.
- **Colour says state.** The alert colour is for what is in danger (a
  temperature past its limit, a full disk), never for "a lot".
- **What a figure does not know, it does not invent.** The kernel does not
  tell a user what another user's process reads from disk: the place holds a
  dash, not a zero; and what uses nothing holds nothing.
- **Nothing runs unseen.** Processes are read only while a window is there
  to show them, services only while their page is.

## 2. The window

One page. Above, the vital signs; below, the applications.

```
┌────────────────────────────────────────────────────────────┐
│ CPU 12%     RAM 41%     GPU 8%      DISK        NETWORK    │
│ ▁▂▁▃▂▁▁     ▄▄▄▄▄▄▄     ▁▁▂▁▁▁      ▁▁▇▁▁       ▁▂▁▁▃▁     │
│ ────────────────────────────────────────────────────────── │
│ (All)(Apps)(Games)(Background)(System)(Services)  [filter] │
│                              CPU    RAM    GPU    DISK     │
│ ▸ Zen Browser           23   4.1%  2.1 GB  3%    1.2 MB/s  │
│ ▾ Steam                 18   1.0%  0.9 GB  1%              │
│     steamwebhelper           0.6%  310 MB  1%              │
│ ▸ Telegram               1   0.1%  180 MB                  │
│                                                       (◉)  │
└────────────────────────────────────────────────────────────┘
```

- **A vital sign** is its name, its figure and its last two minutes as a
  trace. Pressing it sorts the list by that domain and opens its detail in
  place under the strip: every core for the processor; used, cache and swap
  for the memory; clock, video memory, temperature and watts for the card;
  each volume with how full it is, and what is read and written, for the
  disk; each interface for the network. Pressing it again closes it.
  Network sorts nothing: the kernel keeps no count of it per process.
  A device mounted in many places (btrfs) is one volume.
- **An application** is a row with its icon, how many processes it has, and
  their sum. Pressing it opens its processes under it, as a tree.
- **Its menu** (right click or long press): Close, Force to close, Copy the
  pid or the command, Pause and Resume. Under the pointer the row shows a
  cross, which asks to close it.
- **Keys**: what is typed goes to the filter; Up and Down mark a row, Enter
  asks to close it and then says yes, Escape says no.
- **The order holds** while the pointer is over the list: what is pressed is
  what was aimed at.
- **Sensors** (temperatures, fans, watts) are a cell of their own, from a
  button bottom-left.

## 3. Kinds (Akusen: "important to filter the processes by kind")

A row of chips over the list, one chosen at a time, plus the text filter,
which searches inside the kind (name, command, pid). A chip carries how many
rows it holds, and exists only when it holds some.

| Kind | What it holds |
|---|---|
| All | everything below, applications first |
| Apps | what has a window, or a desktop entry the launcher shows |
| Games | an application started by Steam, Heroic or Lutris, or whose entry says `Game` |
| Background | the user's other processes: the shell, the portals, sound, helpers |
| System | other users' processes, root's above all |
| Kernel | the kernel's own threads; not counted in All, which they would drown |
| Services | systemd's units (§6): another list, with other actions |

## 4. Which application a process belongs to

In this order; the first that answers wins, and a process that none of them
places belongs to its parent's application:

1. it owns a window (the compositor says the pid): the window's app. An X11
   window's pid is the compositor's or Xwayland's own, and says nothing: it
   is told by its class;
2. a Steam game: `SteamLaunch AppId=N` in the command that starts it;
3. its cgroup is an application's (`app-*.scope`, `app-*.service`, Flatpak);
4. its executable or command is a desktop entry's (`apps` in Genoma).

Checked on Akusen's machine, 2026-12-27: what the shell or a keybind starts
stays in the login session's own scope (`session-3.scope`), so the cgroup
alone, which other monitors rely on, would put half the desktop in one row.
Hence the windows first and the tree of parents.

A program started from a terminal is its own application if it has a window
of its own, and the terminal's otherwise.

## 5. What Genoma has to give

New: **`@genoma/processes`**. Reading 600 processes with their graphics
clients means a few thousand small files each time: a thread of its own in
Rust, as `vitals` has, and only while something shows it.

- `processes:watch(on)`: starts and stops the reading.
- `processes.list`: pid, parent, user, name, command, executable, state,
  threads, start, processor (share of one core), memory, graphics (busy
  share, video memory), bytes read and written a second, cgroup. nil where
  the kernel does not say.
- `processes:signal(pid, started, name)`: the start time is checked, so a
  pid the kernel gave to another process meanwhile is not the one stopped.

Memory is what is the process's own: resident less shared
(`/proc/<pid>/statm`). Resident alone counts a library once for each process
that uses it, and an application of twenty processes would look several
times its size.

Graphics comes from `/proc/<pid>/fdinfo` (`drm-engine-*`, `drm-*-vram`):
amdgpu, i915, xe, nouveau. Two descriptors of one client are counted once.
NVIDIA's own driver says nothing there: later, through NVML.

Already there: `vitals` (sensors), `apps` (entries and icons), `compositor`
(windows and pids), `drives`, `g.process`.

## 6. Services

systemd's units, the user's and the system's, by `systemctl` (JSON output):
name, description, state, enabled or not, and their memory and processor
summed from its processes, already read. Failed ones first; pressing one
opens its last log lines under it. The filter also takes a state or a side
(`failed`, `running`, `user`, `enabled`). Asked every 5 s, only while on
show. Actions: start, stop, restart, enable and disable. A system unit's
action makes polkit ask for the password itself, through the desktop's agent
(Bioma's).

## 7. Closing something

- Close is SIGTERM, to the application's own first process where it has a
  window, else to all of it. Force to close is SIGKILL, to all of it.
- Another user's process: the same through `pkexec`, so polkit asks.
- It asks first, in the row itself, as the vitals cell does.
- What would take the session down (the compositor, the login session,
  the user's systemd, D-Bus) says so in the question.

## 8. Phases

0. **Repo**: this plan, launcher, `.desktop`, `install.sh --here`, look and
   controls from the suite.
1. **Genoma's `processes`**, checked against `ps` and headless.
2. **Applications** (§4) and kinds (§3), tested on a recorded machine.
3. **Window**: vital signs with their traces, list, kinds, filter, sorting.
4. **Closing**, the row's menu, polkit for others' processes.
5. **Details** of each vital sign, volumes, sensors.
6. **Services**.
7. **Bioma**: a button in the vitals cell opens Soma, sorted by the domain
   the cell was on, only where Soma is installed; Soma in the suite's lists.
8. **Glyph** with Akusen, README, AUR.

Measured 2026-12-27, optimised, window open, 584 processes read every 2 s:
3.5% of one core (reading 0.75%, interface 2.75%), 56 MB PSS; between 3.3 and
3.8% with a detail, the sensors or the services on show.

Settings (round logo button, bottom right): how often it reads (1, 2, 5 s),
processor share of one core or of the whole machine.

**Later, or maybe**: NVIDIA per process; network per process (needs root or
eBPF); history longer than the window's life; changing priority.

## 9. Decisions (Akusen, 2026-12-27)

1. **Name**: Soma.
2. **Form**: vital signs above, applications below, one page.
3. **In v1** beyond processes: sensors, other users' processes (closed with
   the password), systemd's services, room on the disks, and filtering by
   kind.
4. **Bioma's vitals cell** stays as it is and gains a button that opens Soma.
5. **Glyph** (2026-12-27): the soma of a neuron, its nucleus and its branches,
   on an indigo tile, between Filloma's blue and Stigma's violet.

## 10. Open

Nothing.

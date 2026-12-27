# Soma

A system monitor for Linux, built on [Genoma](https://github.com/AkusenArcade/Genoma) and part of
the [Bioma](https://github.com/AkusenArcade/Bioma) ecosystem.

The soma is the body: an organism's, and the cell's. Bioma, Genoma, Rizoma,
Floema, Fitocromo, Meristema, Stigma, Filloma, Soma.

How the machine is, which applications are using it, and how to stop one.
Processes are gathered into the applications they belong to, so a browser is
one line and not forty; press it to see what is inside.

On Arch, from the AUR:

```
paru -S soma-monitor     # or yay
```

Or for this user, from a clone:

```
./install.sh --here            # ~/.local: soma and its desktop entry, running from this checkout
soma [cpu|memory|gpu|disk]     # the list sorted by that; with a window open, there
```

In Bioma, the vitals cell has a button that opens it on what the cell was
sorted by.

Needs `genoma` 0.1.57 or later and systemd; `polkit` to act on what is not
yours.

## What it shows

- **Vital signs**: processor, memory, graphics card, disks and network, with
  their last two minutes. Press one for its detail: every core, what the
  memory holds, the card's own memory, the room left on each volume, each link.
- **Applications**, with what each uses of the processor, memory, graphics
  card and disk. Filtered by kind (applications, games, background, system,
  kernel) and by name, command or pid.
- **Services**: systemd's units, yours and the system's, failed ones first.
  Start, stop, restart, enable, disable, and their last log lines. The filter
  also takes `failed`, `running`, `user`, `enabled`.
- **Sensors**: temperatures, fans and power, by component.

A dash is a figure the kernel does not give: what another user's process
reads from disk, for one.

## Use

| | |
|---|---|
| Click a line | what is inside it; a service's log |
| Right click, long press | its menu: close, force to close, pause, resume, copy |
| Up / Down | moves the mark |
| Enter in the filter | asks to close the marked application |
| Escape | closes what is open, then empties the filter |

Nothing is closed on one press: it asks first. Another user's process, or a
system service, asks for the password.

The buttons at the foot: the sensors, bottom left; the settings, bottom right.

MIT licensed. How it is made and why: [docs/plan.md](docs/plan.md). Tests:
`tests/owners.sh`.

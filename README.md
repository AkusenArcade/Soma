# Soma

The system monitor of the [Bioma](https://github.com/AkusenArcade/Bioma)
suite, written in Luau on [Genoma](https://github.com/AkusenArcade/Genoma):
how the machine is, which applications are using it, and how to stop one.

- Processor, memory, graphics card, disks and network, with their last two
  minutes.
- Processes gathered into the applications they belong to, with what each
  uses of the processor, memory, graphics card and disk.
- Filtered by kind (applications, games, background, system, kernel) and by
  name, command or pid.
- Closes, forces to close, pauses and resumes; another user's process asks
  for the password.

In development: see [docs/plan.md](docs/plan.md).

    ./install.sh --here     runs from this checkout

Tests: `tests/owners.sh`.

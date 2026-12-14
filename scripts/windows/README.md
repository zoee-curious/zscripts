# windows — Windows toolkit (planned, not implemented yet)

This directory is the scaffold for the future Windows toolkit, the sibling of
`scripts/cachyos/` (the implemented `zsc` bash toolkit). One directory per OS
is the repo's multi-OS design; see the root `README.md` for the big picture.

## Status

Nothing is implemented yet — this directory only exists so the structure is
visible. `pushScripts.js` already knows how to handle a Windows OS dir:

- it runs `compile.ps1` when present (warns and pushes as-is otherwise —
  which is what happens today, harmlessly: there are no pushable files yet);
- compiled artifacts are matched by the `zsc.*` name pattern at the OS dir
  root (the Windows toolkit should follow the same convention, e.g.
  `zsc.ps1`, or extend the pattern in `pushScripts.js` when it lands).

## Planned shape (mirrors cachyos, adapted to PowerShell)

```
scripts/windows/
├── start.ps1        # globals + helpers, sourced by every command script
├── main.ps1         # CLI entrypoint / dispatcher (zsc <command> [args...])
├── compile.ps1      # merges start.ps1 + functions/*.ps1 + main.ps1 → zsc.ps1
├── .rules/          # toolkit rules docs — command-file rules for
│                    # functions/*.ps1 written here when the first command
│                    # lands (cachyos' .rules/FUNCTIONS.md is the model)
└── functions/
    └── <group>/<name>.ps1   # one file = one command; same 3-run-mode contract
                             # (standalone / remote download / compiled) as cachyos.
                             # Follows the cachyos path convention: the path relative
                             # to functions/ defines the command words ("/" separates
                             # them), so groups like install/ or disk/ map to
                             # `zsc install <name>` / `zsc disk <name>`.
```

Decisions to make before the first command (deliberately not decided here):

1. **PowerShell version floor** — Windows PowerShell 5.1 (always present) vs
   PowerShell 7+ (`pwsh`, must be installed). 5.1 compatibility means no
   `-NoProfile`-only assumptions, no pwsh-only cmdlets.
2. **Remote run mode** — how a single command file is fetched and executed
   standalone (`irm <url> | iex`? a wrapper script?), and what the file may
   rely on when run that way (cachyos' rule: the body must be self-contained).
3. **First command** — TBD; pick something read-only and side-effect-free to
   establish the pattern before any install/update-style command.

## Rules of thumb (carry over from cachyos)

- No top-level side effects in command files; everything lives inside the
  function.
- Destructive or environment-specific actions degrade gracefully and say why.
- Side effects are idempotent (managed marked blocks over appends).
- Keep files independent so compile order never matters.
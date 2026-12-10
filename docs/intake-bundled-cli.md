# Intake's bundled CLI

The Intake component ships its command-line tool (`tools/intake`) compiled
into one program, so a user needs no checkout and no bun. This page is how
it gets into the bundle and what to know before changing that. Which CLI
runs (the user's own, the bundled one or none) is in
`docs/intake/intake-04-extension-spec.md`, CLI invocation.

## In the bundle

| Path under `foo_jl_intake.component/Contents` | What |
|---|---|
| `Helpers/intake` | The CLI with bun's runtime: 63 MB, arm64 only |
| `Resources/intake/shim/*.py` | The CLI's Python helper scripts |
| `Resources/intake/cli-version` | Its version, which the preferences page shows without running it |
| `Resources/intake/THIRD-PARTY-NOTICES` | Bun's and the npm packages' licences |

`Helpers` is Apple's folder for helper programs; a program under `Resources`
can fail strict signature checks. No symlinks: the in-app installer refuses
them.

## How it is built

`extensions/foo_jl_intake_mac/Scripts/build.sh` runs, in this order:

1. `build_cli.sh --check`: without bun the build fails here, not after the
   minutes of unit tests.
2. The unit tests. They need neither bun nor the compiled CLI.
3. With `--clean`: `rm -rf build`. It does not pass `--clean` on to
   `do_build`, which would delete the CLI compiled in the next step.
4. `build_cli.sh`: compiles into `build/cli`, unless a hash of
   `tools/intake` (less its tests and fixtures), the bun version and the
   script itself is the one in `build/cli/.inputs`. Then it checks the
   result: arm64, its minimum macOS, `version --json`, and
   `tools/intake/scripts/smoke_compiled.sh`.
5. Xcode: Copy Files phases take the files from `build/cli`, and a Run
   Script phase runs the smoke test again on the copy in the bundle. That
   copy has been signed again and must find its scripts in the bundle.

Any failure ends in BUILD FAILED.

## Gotchas

- **`/$bunfs` paths.** In a compiled program `import.meta.dir` is
  `/$bunfs/root`, inside the program, where Python cannot open a file. So
  the Python scripts ship as files, and `tools/intake/src/shimdir.ts` finds
  them from the program's own folder (`../Resources/intake/shim`).
- **Minimum macOS.** bun sets it (13.0 in bun 1.4.2), whatever the Mac it
  runs on. On an older macOS the program dies at start with no usable error,
  so Intake's deployment target must not be lower. `build_cli.sh` compares
  the two, and a newer bun that asks for more fails the build.
- **Signing.** bun's output has the linker's ad hoc signature. Xcode signs
  it again on copy (`CodeSignOnCopy`) and then the bundle, whose seal covers
  it. Ad hoc like the rest of the suite: no hardened runtime, so bun's JIT
  needs no entitlements. Notarizing would need both.
- **Never overwrite the program in place.** macOS remembers a program's
  signature by file, and kills a changed one at the next start (SIGKILL).
  Remove it and copy a new one, as `install.sh` does with the bundle.
- **Execute bit.** `zip` and `cp -R` keep it, an installer may not. When the
  bundled CLI is the one to run, the component sets the owner's bit and logs
  one line.
- **Quarantine.** A package downloaded by a browser can leave the program
  quarantined, and macOS may stop it. The component then explains where to
  allow it and never removes the attribute. `install.sh` clears it
  (`xattr -cr`), so a local install does not show this.
- **Build paths.** bun puts the source files' names in the program, relative
  to the folder it runs in (`build/cli`), so no path of the build machine
  is in it. The component's own program had such paths in its debug symbols;
  Release strips them into the dSYM (`STRIP_STYLE = debugging`).
- **Size.** Each configuration built holds a copy (63 MB), besides
  `build/cli`.

## Updating

The bundled CLI is `tools/intake` as of the release: a fix in the CLI alone
needs an Intake release. After a change of bun or of the npm packages,
update `Resources/THIRD-PARTY-NOTICES`: Bun's `LICENSE.md` at the tag of the
bun that compiles, and the packages' licence files from
`tools/intake/node_modules`.

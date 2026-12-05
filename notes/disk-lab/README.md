# Lab notes for the disk work (parked branch, not for merge)

Scripts and logs from the lab VM, kept because the VM may be deleted. They assume `~/wt/c` (a synced worktree),
`~/sy/c` (a simyard home) and `~/logs/c`.

- `sy.sh ARGS`: simyard in `SIMYARD_HOME` (default `~/sy/c`). `x.sh x86sim|aot ARGS`: an x86Sim tool with simyard's
  environment. `bg.sh NAME CMD`: run detached, log in `~/logs/c/NAME.log`, last line `exit N at TIME`.
- `sizes.sh [HOME]`: bytes of every phone part. `din.sh x CMD`: a shell command inside a booted phone's Darling
  container. `sfs.pl`: Darwin `statfs` flags and type of a path (this is what shows FUSE data as non-local).
- `cow2.sh`, `cow3.sh`, `boot1.sh`: the copy-on-write runs. `t2.sh`: the reflink run (phones on XFS). `e2e.sh`: the
  live suite with retries. `mkpatch.sh`: how patches 0050 and 0051 were generated from an edited x86Sim tree.
- `logs/`: their output. `cow2.log` and `boot1.log` are the fuse-overlayfs phone, `t2.log` the reflink phone,
  `rmrt.log` the `runtime rm` test, `e2e.log` the last live suite run.

The Darling experiment: in `<home>/x86sim/data/app/0.10.2/darling/libexec/darling/usr/lib/system/libsystem_kernel.dylib`
(sha256 b73def0e...feac4) the bytes `46 55 73 65` at offset 0x378ed are the FUSE magic in
`cmp rcx, 0x65735546`; writing `69 69 00 00` there makes FUSE volumes `MNT_LOCAL`. The type name stays
`fuse.fuse-overl`, which FileProvider would still reject.

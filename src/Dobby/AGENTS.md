# Dobby fork instructions

This repository owns native hooking, instruction relocation, code publication and
near-memory allocation. [PATCHES.md](PATCHES.md) records the upstream base, supported
adaptations and their regression requirements; [README.md](README.md) covers upstream use.
Consumers own their pins. This checkout does not authorize changing a Loader pin.

## Organization and style

- Public interfaces belong in include/, implementation in source/, regressions in
  tests/ and reusable build/device operations in scripts/.
- Follow [.clang-format](.clang-format), the existing platform split and nearby C/C++
  conventions. Limit visibility and keep ownership/lifetime explicit. Do not reformat
  upstream files or introduce a general allocator framework for one failure mode.
- Keep platform fixes local and usable by embedders. No application-specific memory
  maps, emulator workarounds or post-build binary patches.

## Build and test

Run from this repository root. Android build entries are
[PowerShell](scripts/build-android.ps1) and [Bash](scripts/build-android.sh); use
their declared NDK/output parameters. Do not build every supported platform by default.

For an authorized ARM64 device, the focused hook/allocator regression is:

    pwsh -NoProfile -File scripts/test-android-near-hook.ps1 -DeviceSerial "<authorized-serial>"

Use PATCHES.md to select failure, original-call and undo cases for the change.
Do not count a host-only fixture as ARM instruction/cache-maintenance qualification.
Reuse unchanged results; performance claims need a baseline and actual measurements.

## Safety and documentation

- Never overwrite a foreign mapping or treat zero-filled bytes/PROT_NONE as unowned
  storage. Failed preparation must not mutate target instructions; preserve touched
  pages' required access and publish code with the target's cache rules.
- Reservation, hooking and undo need explicit synchronization/ownership; a successful
  reservation does not guarantee a later hook succeeds. Do not hide failures with retries.
- Update PATCHES.md for each fork adaptation: cause, upstream base, validation and
  removal condition. Put nontrivial rationale in an existing .agents/notes topic.
  Keep local timings, addresses, device identifiers and artifacts in ignored output.
- Before large runs, choose one owned output root. Clean reproducible intermediates
  after validation; retain needed symbols and failure evidence. Do not follow links,
  delete consumer/source caches or move test copies to another drive to avoid cleanup.
- Preserve unrelated edits. Commits, pushes, tags, releases and device changes require
  scoped authorization; do not ask again while it applies. Never reset user work or
  bypass a tool-policy rejection. Do not uninstall or clear applications for tests.

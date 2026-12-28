# Agent Note: Treat early near capacity as preparation

Status: implemented

## Problem

IL2CPP initialization and later CoreCLR/Mod allocations can fill an ARM64 target's
branch window. Early near storage improves availability, but a boolean reservation
does not prove that another target will be reachable or that capacity will remain.
Using it to stop all managed startup rejects configurations whose actual hooks
could still succeed.

A large image can place late scene methods outside the reach of a page acquired
near init. Once initialization fills the late target's branch window, that page
cannot supply a relay even though the early request succeeded.

## Decision

The bootstrap asks Dobby for shared near capacity around the original il2cpp_init
export and both ends of each readable executable range before invoking the game's
initialization. It reuses the ARM64 resolver's ELF inspection of Unity's borrowed
handle, without loading another instance or freezing the later resolver cache.
The original export remains an anchor when range discovery fails. Failure of these
best-effort requests preserves the game's return and permits managed startup.
Ordinary failed hooks report failure and never publish a trampoline to the caller.
The pinned Dobby fork can use structurally bounded ELF tails after ordinary near
allocation fails, without a Loader target list. Its -2 status means entry rollback
or tail/permission recovery is incomplete. The bootstrap terminates on that status
at both managed attachment and player-log hooks, even if log storage fails: the void
attachment ABI cannot retain and expose this recovery state to its caller safely.
Status -1 retains the existing ordinary failure behavior.
Failed hooks include operation, numeric status, target, detour and Dobby's captured
first/last failures. Ordinary -1 failures use the normal logger. Fatal -2 failures
format the same fields on the stack, set Android's abort message and directly append
to the existing Latest.log before aborting. This path takes no log mutex and invokes
no liblog function: __android_log_write may be the entry whose recovery failed.
The Android crash reporter owns logcat/tombstone delivery; there is no direct fatal
app-logcat call. Unavailable storage cannot turn the fatal failure into a return.
Normal log files also use append mode so their buffered file position cannot
overwrite an emergency append during termination. No new runtime file is introduced.

Range anchors are the first and last complete four-byte-aligned instructions;
partial bytes at ELF boundaries are excluded. Ranges with no complete aligned
instruction are skipped. An unaligned search boundary can advance Dobby's existing
page cursor off-alignment and invalidate subsequent ARM64 relays.

Dobby owns allocation, nearest placement and capacity accounting. Its reservation
leaves a relay available rather than consuming and discarding it. Loader does not
scan mapped zeros, take over foreign reservations or relax short-function safety.
No payload format, runtime pack or public Mod API changes are needed.

## Alternatives considered

- A startup gate gives an early error, but the result describes only one anchor
  at one instant. It is neither necessary nor sufficient for later hook success.
- Dropping preparation is simpler, but unnecessarily loses the opportunity to
  acquire owned gaps before IL2CPP itself fills them. Waiting until CoreCLR starts
  can already be too late.
- Address-order placement can reserve a page far from clustered targets. Dobby
  selects the nearest gap while retaining owned pages as its first source.
- A single init anchor minimizes requests, but its nearest page can be beyond the
  branch range of late methods. Per-method reservations would target exact hooks,
  but require metadata that is unavailable before initialization. ELF range ends
  extend early preparation without a game-specific method list or new allocator API.
- Zero scans or larger absolute patches can preserve more successful installs,
  but cannot prove ownership or sufficient instruction extent for short functions.
- Returning normally on -2 preserves availability but permits uncertain patched
  execution or collection of a still-referenced managed detour. Throwing a native
  exception is insufficient because the boundary catches it. Termination honors
  Dobby's stop-execution requirement without a new Mod API or hidden retries.
- Reusing the normal logger for fatal diagnostics is smaller, but can execute the
  unrecovered logging entry or block on its mutex before recording the message.
  A dedicated terminal path uses existing log storage and Android's abort message.

## Consequences

Storage remains process-scoped and shared. Extra range requests may retain additional
pages. Interior targets of very large ranges, exhaustion and concurrent mutation
still have no coverage guarantee. A completed GC worker does not prove
that hooks or Mods initialized successfully. The bootstrap fixture checks call
ordering, the original domain return and runtime preparation after reservation
failure; Dobby owns the capacity, permissions and native hook regressions.
The standalone ARM64 bootstrap fixture models a large image, fills unreserved gaps
during the original initialization, then checks a late target's actual hook,
original invocation and undo. Unaligned starts, ends and short ranges check that
every request remains instruction-aligned and incomplete instructions are skipped.
The namespace fixture checks range ownership even
when every reservation fails. Neither fixture qualifies all game layouts.
Fatal-path host regressions poison the player-log entry after a failed install,
hold the normal log mutex, and remove writable/initialized storage. They check
SIGABRT and the full Android abort message in every case, plus direct Latest.log
appends when storage is available. External-append coverage checks normal logging
does not overwrite an emergency record.

## Prior-note audit

This fully absorbs 2026-10-06-reserve-il2cpp-near-storage, preserving its timing and
ownership rationale while withdrawing its managed-startup gate. The
[CoreCLR detour note](2026-10-06-arm64-coreclr-detours.md) continues to own managed
JIT publication and is not superseded. Emulator signal diagnostics remain local
investigation material, not a Loader startup requirement or maintained test surface.

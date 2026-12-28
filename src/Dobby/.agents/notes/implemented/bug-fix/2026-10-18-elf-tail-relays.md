# Agent Note: Claim bounded ELF page tails for ARM64 relays

Status: implemented

## Problem

Crowded ARM64 branch windows can have no allocatable page even when an ELF's last
executable page contains padding. Required-near hooks then fail. Arbitrary mapped
zero scans and foreign reservation takeover do not establish ownership, while
larger entry patches require function-extent and execution proofs unavailable to
a generic hook API. Per-game target plans shift maintenance to every game update.

The existing publication builder ignores write failures and Destroy drops state
before checking restoration. A new allocator cannot safely inherit those errors.

## Decision

Android ARM64 near allocation retains ordinary pages first, then checks the exact
file-backed image containing its target. Program headers bound an RX segment's
partial-page tail outside all LOAD contents. Current readable private mappings,
inode/device and file offsets bind it to the loaded image; the ELF header mapping's
offset accounts for APK-backed libraries. No game addresses, configuration file,
loader cache or eager function patching is needed. Unknown/malformed ranges and
GNU-property images reject the fallback.

Each 16-byte slot receives an atomic nonzero claim before allocation returns.
Scanned zeros only exclude conflicts inside an already eligible tail. The pending
record retains ownership, target and required page permissions while relay bytes
are written and relocation is prepared. Failure before entry installation clears
that never-exposed slot, including partial relay writes. Entry installation commits
the slot before the write attempt; exposed storage is never recycled while stale
execution can reach it. Other engines must honor occupied memory and
coordinate page changes. This is not universal ownership across arbitrary hooks.
Modules and destinations remain caller-owned and retained for the required lifetime.

Generated code must publish successfully before entry activation. Entry rollback
or tail cleanup/permission failure retains recovery state and returns -2; the caller
prevents execution and retains the module until Destroy succeeds. Permission errors
stop the current allocation, rather than scanning another slot or installing a
wider entry patch. Destroy also recovers failed preparation with no hook record;
only successful cleanup drops the pending slot. It removes installed-hook state
only after checked restoration. POSIX publication saves failed page-restoration
requirements until a subsequent patch restores them; rollback never promotes a
temporary RWX mapping to its new baseline. Tail cleanup uses the same patch path,
so successful cleanup also consumes any saved publication-permission state.
Entries with failed rollback/removal retain a recovery marker; later Hook and
Instrument calls at the same address return -2 until Destroy succeeds, rather
than downgrading that state to an ordinary already-installed rejection.
Mutation and code-page permission changes share one recursive lock. Aligned ARM64 four-byte
entry publication uses one atomic store, retaining existing cache maintenance.
Metadata serialization is distinct from safe execution: callers quiesce affected
code before mutation. On a native bridge, busy guest loops can stall a standalone
mprotect without Dobby, so a mutation mutex or atomic entry store cannot guarantee
maintenance progress. The allocator does not bypass native-bridge cache maintenance
or suspend arbitrary application threads to hide this boundary.

The production diagnostic getter retains the first and last failure in fixed
thread-local buffers. Native publication/permission failures capture errno at the
failing syscall, before cleanup can replace it. Nested CodePatch calls share the
enclosing Hook/Instrument/Destroy diagnostic; successful outer operations clear
transient failures. Recording invokes no logging callback, since the failed target
may itself belong to a logger. Other threads cannot replace the caller's evidence.
Stage-local fallback diagnostics compare the record revision before and after that
stage. A recoverable earlier candidate failure must not hide a later failure that
has no lower-level record of its own.

## Alternatives considered

- Game-specific prefix/pre-init plans permit bounded wider patches, but require
  per-version addresses and independent quiescence proofs. They do not solve the
  requested automatic allocator problem.
- Reverting mapped-zero scans or MAP_FIXED reservation takeover succeeds in more
  layouts but may corrupt another owner. Structural bounds and non-replacing
  ordinary allocation retain their safety constraints.
- Replacing the hook engine offers mature ELF allocation, but does not establish
  native-bridge support and would expand the integration surface unnecessarily.
- Recycling every unhooked relay avoids finite capacity, but Destroy cannot prove
  that no thread still reaches an old relay. Retaining it is the conservative choice.
- Enabling all debug logs reuses existing messages but does not retain syscall
  errors across rollback and can reenter the failed logger. A bounded diagnostic
  getter keeps production evidence available without a logging callback or trace framework.

## Consequences

The fallback needs no public allocator configuration and does not enlarge entry
overwrites. No suitable tail or exhausted capacity still returns failure. Scanning
occurs only after ordinary allocation fails; claims temporarily change a single
page's write permission while retaining read/write access and guest execution.
Exposed storage is process-scoped. There is no general unload/reclamation or
arbitrary live-execution guarantee. Guarded images and physical 16 KiB remain
qualification boundaries.

Focused ARM64 tests cover actual far calls and originals, undo, fault injection,
concurrent independent mutations/claims, occupied data, exhaustion, header bounds
and APK offsets. Busy concurrent callers run without sleeps between explicit
quiescence barriers at installation/removal. Each worker checks both original and
detoured returns, and the original trampoline is checked before undo. Failure
injection includes an entry actually written before an error, failed rollback,
and both shared-bridge and per-hook closure publication. Repeated relay/relocation
failures reuse one never-exposed slot. Real mprotect fault injection covers claim
restoration, relay publication and cleanup, with wider fallback disabled by the
error and Destroy retry restoring page access. Entry-write restoration failures
also exercise real permission faults, checked rollback and access recovery.
These tests do not qualify
uncoordinated translated loops or arbitrary concurrent code replacement.
Recovery regressions also check real syscall details, first/last failures, success
reset and thread isolation in a Release build with debug logging disabled.

## Prior-note audit

This partially supersedes [owned near capacity](2026-10-07-owned-near-capacity.md)
by adding structurally bounded tails and mutation synchronization. Its rejection
of arbitrary zero scans/foreign reservations and reservation accounting remains.
[POSIX permissions](2026-10-06-posix-code-page-permissions.md) still owns preservation
of shared writes; this note adds serialization and checked publication/recovery.

# Android ARM64 patch set

This branch extends upstream commit
`c82d31d5e43f4069edb7a74f4e0665f161673129` with Android build support and ARM64
hook-safety fixes.

## Reproducible embedding

The CMake project exposes stable shared and static targets, derives its embedded
version from the checked-out source, and provides standalone Android build
scripts. Build outputs and manifests remain generated artifacts.

## Near-trampoline safety

Short ARM64 functions cannot safely accept a larger inline patch when a near
relay cannot be allocated. Embedders can require near trampolines explicitly;
failure then leaves the original instructions unchanged and returns an error.
Closure trampoline register handling also follows the Android ARM64 ABI.

Near allocation first uses owned allocator pages or explicitly acquired mappings.
Android ARM64 can then claim a structurally bounded executable ELF page tail.
Arbitrary zero bytes in mapped code/data and foreign PROT_NONE reservations remain
ineligible. Exhaustion returns failure; custom callbacks retain their own contract.

Ordinary POSIX exact-address allocation never replaces an existing mapping. It
uses an address hint and rejects a different returned address, including on older
Android kernels. Anonymous private `PROT_NONE` mappings remain owned by their
original allocator; a readable, non-executable target cannot authorize replacement.
Gap pages are selected nearest the hook anchor. Embedders can call
`dobby_reserve_near_trampoline` before other runtimes fill the address space; it
leaves at least 16 bytes of owned capacity available without patching the target or
consuming a relay. Repeated requests reuse available capacity. Other hooks may
consume it, so this is preparation, not an exclusive target reservation or proof
that a later hook can succeed. Mutation APIs serialize reservation and installation.
Reservation and hook generation share one inline allocator across translation
units; internal static copies cannot share ownership or free-space accounting.

Validate both successful hooks and forced near-allocation failure before
updating consumers. A failed hook must not modify the target function.

Run the regression on an attached ARM64 device. It covers hook/original/undo,
nearest gaps, cross-translation-unit sharing, repeated reservation with only one
relay left, exhaustion, live zero-filled mappings and foreign `PROT_NONE` sentinels:

```powershell
./scripts/test-android-near-hook.ps1 -DeviceSerial <serial>
```

## POSIX code-page permissions

Code patching preserves each touched page's existing read/write access while
publishing executable code. It does not force shared malloc pages to read-only,
which can crash unrelated runtime data writes. Readable mappings are collected
before mutation; preparation failures leave instructions unchanged. Execute
access remains explicit for native bridges whose maps view hides guest execution.
The same Android regression covers multiple pages, shared writes, exact boundaries
and unreadable-neighbor rejection. Concurrent patching still requires coordination.
Android hook preparation also preserves the target page's writes while requesting
read/execute access for native-bridge relocation. The shared-page hook fixture covers
preparation, publication, original invocation and restoration together.

## Android ARM64 ELF tail relays

On ordinary near-allocation failure, Dobby identifies the target's exact mapped
ELF from readable file mappings and program headers, including APK entry offsets.
Only the final partial page of an RX PT_LOAD with equal file/memory extent is
eligible, outside all PT_LOAD contents. Inode/device, file offset, private mapping,
alignment, overflow and branch reach are checked. GNU-property images are rejected
by this fallback until their guarded-page contract is qualified.

A 16-byte relay slot is atomically marked before returning it; nonzero bytes are
conflicts, never proof of eligibility. Until entry installation starts, a slot is
pending even after its relay bytes are written. Failed preparation clears and
releases that never-exposed slot. Once entry installation starts, relays remain
until process exit, including after Destroy, so in-flight calls cannot enter reused
storage. Capacity is finite. Target modules, Dobby and
replacement code remain alive while calls or original trampolines reference them.
Unrelated hook engines must coordinate use of ELF tails and code pages; a private
lock/marker cannot protect against an allocator that ignores claims or performs
concurrent permission changes.

ARM64 generated-code publication checks its result before entry installation.
Unrecoverable entry rollback or tail cleanup/permission restoration returns -2
and retains recovery state bound to the target. The caller prevents execution,
retains its module and retries Destroy, including when preparation failed without
an entry patch. Tail permission errors stop allocation and cannot select a wider
entry fallback. Failed Destroy returns -1 without dropping its retry state.
Successful Destroy restores the entry and/or pending tail state; it is
not an in-flight-call barrier. POSIX patching and allocator/hook state share a
recursive mutation lock. Aligned ARM64 four-byte patches use one atomic store and
existing cache maintenance. This does not guarantee arbitrary concurrent code
execution safety, native-bridge progress, or wider live patches. Callers quiesce
affected code before mutation. Noncooperating translated loops can stall even a
standalone mprotect, without any hook/allocator operation. The busy-caller test
uses explicit quiescence at installation/removal boundaries, with no sleeps in
the calling batches; this is not qualification of uncoordinated live patching.

An entry whose installation rollback or later Destroy failed is marked as requiring
recovery. Repeated Hook or Instrument at that address still returns -2 until Destroy
succeeds; the ordinary already-installed -1 result applies only to a healthy entry.

POSIX publication retains required page permissions when restoration fails. A
later patch/rollback of that page uses the saved access, rather than accepting
temporary RWX as its new baseline. Successful restoration removes the record.
Never-exposed tail cleanup uses this same path before restoring its claim-time
access. Direct DobbyCodePatch callers retain failed mappings until recovery.

The focused test covers forced far detours, original invocation/undo, publication
and rollback faults, repeated never-exposed relay cleanup, injected mprotect
restoration failures and recoverable Destroy, concurrent independent hooks/claims,
occupied bytes, exhaustion, malformed/overlapping/guarded headers and direct APK
mapping. Physical 16 KiB and arbitrary BTI/PAC targets remain unqualified.
It distinguishes healthy duplicate installs from pending entry recovery and checks
later failure stages after a recoverable allocation-candidate rejection.

```powershell
./scripts/test-android-near-hook.ps1 -TestKind elf-tail -DeviceSerial <serial>
```

Remove the fallback when upstream provides equivalent bounded ELF allocation and
publication/lifetime guarantees. See [the decision](.agents/notes/implemented/bug-fix/2026-10-18-elf-tail-relays.md).

## Failure diagnostics

`DobbyGetLastError` exposes a bounded, thread-local diagnostic independently of
debug logging. Hook, Instrument and Destroy reset it at operation start and clear
it on success. Linux/Android CodePatch participates too; nested publication and
rollback retain the first and last failure of their enclosing operation. Syscall
errors capture errno before cleanup, along with stage, address, size and requested
protection. A zero errno denotes no captured syscall failure, not success.
Fallback diagnostics are relative to their failure stage, so an earlier rejected
allocation candidate cannot hide a later relocation failure.

Diagnostics invoke no logger or callback: the failed target can itself be a
logging function. They do not change status codes, recovery ownership or retry
policy. The ELF-tail recovery test checks real mprotect failures, original and
rollback details, successful reset and thread isolation with debug logging off.
Remove this adaptation when upstream offers equivalent production diagnostics.

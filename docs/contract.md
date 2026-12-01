# Contract

This page is the interface between `tn-p2p-allow-sync` and the two parties that depend on it.
The deployment scripts (`tn-node-deployment`, `firewall-setup.sh --p2p-committee` and `check-node.sh`) write its inputs, run its commands and read its outputs.
The node team serves the `tn_admissionSnapshot` RPC method whose result the tool reads.
Everything below describes what the code does; a change to any of it is a change to the contract and is versioned.

## Versions

| Item | Version | Where it shows | What a mismatch does |
|---|---|---|---|
| Config file | 1 | `CONFIG_VERSION=1` in `config`, `config-version 1` in `--version` | `config-invalid`, exit 2 |
| Snapshot | 1 | `version` in the `tn_admissionSnapshot` result, `snapshot-versions 1` in `--version` | `snapshot-version-<n>`, exit 3 |
| Status file | 1 | `STATUS_VERSION=1` in `status` | the file reads as the status before the first run |
| Memory file | 1 | `"version":1` in `state.json` | `state-invalid`, exit 2 |
| nft program | schema 1 | the header comment of `current.nft` | not read back; the text is fixed by this page |

Every build reads `status` and `state.json` of version 1, so the scripts can install a newer binary with `--p2p-committee sync` and keep the memory and the status it finds.
Raising the status or memory version is a contract change, and the upgrade to such a build needs `off`, then `on`, on every host.

### `--version`

`tn-p2p-allow-sync --version` prints five lines on stdout and exits 0:

```text
tn-p2p-allow-sync 0.1.1
commit 0123456789abcdef0123456789abcdef01234567
target x86_64-unknown-linux-musl
snapshot-versions 1
config-version 1
```

- Line 1 is the package name and the `Cargo.toml` version, without a `v`.
- Line 2 is the commit the release build passed in `TN_P2P_ALLOW_GIT_SHA`, 40 lowercase hex digits, or `unknown` for a build without it or with it set to the empty string.
  A build that sets the variable to anything else fails to compile.
- Line 3 is the target triple the binary was built for: `x86_64-unknown-linux-musl`, `x86_64-unknown-linux-gnu`, `aarch64-unknown-linux-musl` or `aarch64-unknown-linux-gnu`, and `unknown` for any other target; a release is always `x86_64-unknown-linux-musl`.
- Line 4 lists the snapshot versions the build accepts, separated by spaces.
- Line 5 is the config version the build reads.

The deployment scripts require line 1 to equal `tn-p2p-allow-sync` and the pinned tag without its `v`, the `config-version` line to equal the version they write, and the `snapshot-versions` line to contain 1.
The release checks require the first three lines.

## Release layout

A release `vX.Y.Z` or `vX.Y.Z-rcN` carries three assets, which the deployment scripts install from:

| Asset | What it holds |
|---|---|
| `tn-p2p-allow-sync-<tag>-x86_64-unknown-linux-musl.tar.gz` | one directory of the same name without `.tar.gz`, holding exactly `tn-p2p-allow-sync`, `LICENSE-APACHE`, `LICENSE-MIT` and `NOTICE` |
| `SHA256SUMS` | one line, the sha256 of the tarball |
| `SHA256SUMS.asc` | the maintainers' detached signatures over `SHA256SUMS` |

The scripts require exactly one tarball line in `SHA256SUMS` and exactly those four files in the tarball, and refuse anything else.
Adding a second target triple, or another file to the tarball, is a contract change.
[installing.md](installing.md) describes how the scripts check and install a release.

## Command line

```text
usage: tn-p2p-allow-sync [--state-dir DIR] [--nft PATH] COMMAND
  sync [--require-authoritative] [--wait SECS]
  check
  status [--json]
  render [--snapshot FILE] [--check]
  capture-floor FILE...
  --version
```

- The global flags come before the command, and every flag appears at most once.
- Only the long forms above exist; anything else, `--help` included, prints the usage text on stderr and exits 2.
- A flag value or a `capture-floor` file that is empty or starts with `-` is a usage error, so a missing value never swallows the next flag; write `./-name` for such a file.
- `--wait` takes decimal digits only, in seconds.
- `--state-dir` defaults to `/var/lib/telcoin-p2p-allow`.
  It loses any trailing `/`; a value whose last component is then `.` or `..`, or that was only slashes, is a usage error, since the kernel follows a symlink behind a trailing `/`, `.` or `..` and the state dir checks must see the dir itself.
- `--nft` defaults to `/usr/sbin/nft`.
  It must be an absolute path: `sync`, `render`, `check` and `status` refuse a relative one with `error reason=usage` and exit 2.
  An absolute path other than the default is accepted with one `nft-path path=…` warning on every run.
  It is a flag and never an environment variable, so it shows in argv and in the journal; the units never pass it.

The tool does not require root.
It requires the state dir to be owned by its effective uid with mode 0700, and nft needs CAP_NET_ADMIN for every call, `render --check` included.
nft refusing a call for lack of privilege is exit 2 with `nft: operation not permitted, run as root`.

## Exit codes

| Exit | `sync` | `check` | `status` | `render` | `capture-floor` |
|---|---|---|---|---|---|
| 0 | applied, or already loaded | `ok` | printed | program printed | `floor` written |
| 1 | `--require-authoritative` only: any exit-3 reason or `epoch-regressed` beyond the TTL, nothing written | `missing`, `absent` or `dormant` | never | a stale reason, no program | never |
| 2 | usage, local error, `epoch-regressed` beyond the TTL, unsafe state dir, nft unavailable, lock stuck | usage, unsafe state dir, `config-invalid`, `nft-unavailable`, stdout failed | usage, unsafe state dir, stdout failed | usage, unsafe state dir, invalid input, `nft-unavailable` or `nft-check-failed` with `--check`, stdout failed | usage, unsafe state dir, unreadable input, write failed |
| 3 | stale, last-good program kept | `stale` or `behind`: cannot judge | never | never | never |
| 4 | busy: the lock is held, fewer than 3 runs in a row | never | never | never | busy after 30 s |
| 101 | panic, a bug | panic | panic | panic | panic |

`--version` exits 0, or 2 with no stderr line when stdout cannot be written.

The sync unit lists `SuccessExitStatus=3 4`, so a stale or busy timer run is not a failed unit.
It also sets `TimeoutStartSec=90`: the tool bounds every RPC call and every nft child, which is killed after 10 s (`nft-unavailable` for a listing, `nft-apply-failed` or `reload-failed` for a load, each with a detail that names the timeout), so a run whose nft hangs ends on its own, well inside the unit's timeout, and writes its status.
`status` exits 0 whenever the state dir passes its checks: a missing status file reads as the status before the first run, and nft failing to list the table leaves `LOADED` and the counter keys empty with an `nft-unavailable` warning.
`AGE_SECS` and `STALE` come from the file and the clock, so they are still computed then.

## Inputs

### The config file

The scripts write `<state-dir>/config` on every verb and every resync:

```text
# tn-p2p-allow-sync config, written by firewall-setup.sh
CONFIG_VERSION=1
RPC_PORT=8545
P2P_PORTS=49590,49594
P2P_ALLOW_FROM=203.0.113.0/24,198.51.100.9
```

Grammar, version 1:

- Lines end at `\n`; a final newline is optional.
- An empty line is skipped, and a line whose first byte is `#` is a comment.
- Every other line is printable ASCII (0x21 to 0x7e) plus spaces and tabs: no control bytes, non-ASCII bytes, `"` or `'`.
  Spaces and tabs at either end of a line, around the `=` and around the commas of a list are ignored, and so is a CR before the newline, so a file saved with CRLF line ends or padded by hand parses.
- Such a line is `KEY=VALUE`, split at the first `=`.
- Every line is checked against the grammar above first; then `CONFIG_VERSION` is checked before any other key and must be `1`, so a newer file reports its version rather than an unknown key.
- Each of the four keys above appears exactly once, and each of the two optional keys below at most once; an unknown, duplicate or missing key refuses the whole file.
- `RPC_PORT` is a port: decimal digits, no sign, no leading zero, 1 to 65535.
  The RPC host is always `127.0.0.1` and has no key.
- `RPC_DEADLINE_SECS` is optional: the seconds allowed for one RPC call and for each of its reads, decimal digits, no sign, no leading zero, 1 to 60; absent, it is 30.
- `RPC_MAX_BODY_MIB` is optional: the cap on a decoded RPC body and on the file `render --snapshot` reads, in MiB, decimal digits, no sign, no leading zero, 1 to 32; absent, it is 8.
  The scripts write neither key, and an older binary refuses a file that holds one as an unknown key, so add them only once the binary is upgraded.
- `P2P_PORTS` is one or more ports separated by commas, each listed once.
  An empty value is refused, since the program would carry `udp dport {  }`, which nft rejects.
  The program lists the ports sorted.
- `P2P_ALLOW_FROM` is empty or a comma-separated list of IPv4 and IPv6 addresses and networks (`A` or `A/N`).
  A prefix is decimal without a sign or a leading zero (`/0` is fine), at most 32 or 128.
  An IPv4-mapped address (`::ffff:a.b.c.d`) needs a prefix of at least 96; a shorter one refuses the file, naming the entry: `P2P_ALLOW_FROM entry "::ffff:10.0.0.0/95" is an IPv4-mapped address with a prefix length shorter than 96`.
  A bad entry, a hostname included, refuses the whole file: dropping it would cut the static list and resolving it would be DNS.
- A host entry (an address, `/32` or `/128`) goes through the same canonicalisation as snapshot addresses: an IPv4-mapped IPv6 host becomes an IPv4 host, and an unspecified, multicast or link-local host refuses the file, naming the entry.
  Host entries go to the allow sets.
- A network entry is masked to its network address and goes to the static set of its family.
  An IPv4-mapped network `::ffff:a.b.c.d/N` is the IPv4 network `a.b.c.d/(N-96)`, masked, in `static_v4`, where the covered and catch-all rules apply to it as to any IPv4 network; `::ffff:0.0.0.0/96` is a catch-all.
  A network that a wider network of the same family covers is dropped, since nft refuses overlapping intervals in one set; `sync` and `render` log one `static-covered dropped=N` warning per run.
  An entry repeated exactly, after canonicalisation and masking, is kept once and is not counted as covered.
- `0.0.0.0/0` and `::/0` are accepted as the operator's policy, and `sync` and `render` log one `static-catch-all` warning per run.

Every refusal is `config-invalid` and names the line at fault when there is one.
The file is never read through a symlink, and it must be a regular file: a symlink or a special file at `config` is `config-invalid`.
A wrong `RPC_PORT` fails open: the sync goes stale with `rpc-unreachable` and the loaded program stays.

### The floor file

`<state-dir>/floor` holds the bootstrap-peers floor:

```text
# floor 1
192.0.2.50
2001:db8::1
```

- The first line is exactly `# floor 1`.
- Every later line is one address as Rust's std prints it (IPv6 compressed per RFC 5952), canonical, IPv4 before IPv6 and ascending within a family, never repeated.
- A final newline is optional.
- Anything else is `floor-invalid`, exit 2, and so is a symlink or a special file at `floor`, which is never followed.
- A missing file is an empty floor.
  The setup always writes the file, so `sync` and `render` log one `floor-missing` warning per run while it is missing.

`capture-floor FILE...` writes it, as root and outside the sync unit's sandbox:

- Each file must be a regular file of at most 16 MiB; symlinks are followed, since the inputs live in `/etc/telcoin`.
  A file's type is checked before it is opened and again on the file opened with `O_NONBLOCK`, so a device is never opened and a FIFO is refused, never waited on.
  An unreadable, special or larger file is `floor-invalid` and nothing is written, because a cut input could drop a peer.
- No YAML or JSON parser is involved.
  Each file is split into runs of the bytes a multiaddr uses (letters, digits and `/.:-_%`), and each run goes through the snapshot's multiaddr parser.
  `/ip4/A/…` and `/ip6/A/…` yield `A` after canonicalisation; `/dns4/…` and everything else yield nothing.
- The floor is the union over every file; a file without an address adds nothing, and an empty result writes the header line alone.
- The inputs are read first, then the state-dir lock is taken with a fixed 30 s wait (busy is exit 4), then `floor` is written atomically with mode 0600.
- Nothing is printed on success; a failure is one stderr line `capture-floor: <token>: <detail>`.

The scripts pass `/etc/telcoin/bootstrap-peers.yaml`, or the genesis `committee.yaml` when no peers file exists.

### The snapshot

The tool calls `tn_admissionSnapshot` with params `[]` over HTTP/1.1 on `127.0.0.1:RPC_PORT`:

- `POST /` with `Host`, `Content-Type: application/json`, `Content-Length` and `Connection: close`.
- The response may end by `Content-Length`, by `chunked` encoding or at the end of the stream.
- The whole call and each read have `RPC_DEADLINE_SECS`, 30 s by default, checked before every read; connecting has 2 s, or the deadline when that is shorter.
  The default fits a run's two calls under the unit's `TimeoutStartSec=90`; a deadline above 45 s no longer does.
- The response head is capped at 16 KiB and the decoded body at `RPC_MAX_BODY_MIB`, 8 MiB by default.
  The default stays at 8 MiB because the unit's `MemoryMax=128M` bounds the parsed tree, which takes several times the body.
- The address is a literal, so no name is ever resolved.

The node serves the method on that port only when:

- its HTTP server is on (`--http`); otherwise the run is `rpc-unreachable`;
- `tn` is in its HTTP module set: the default set holds it, and an explicit `--http.api` must list it; otherwise the run is `rpc-method-missing`;
- it has no JWT secret (`--rpc.jwtsecret`), since the tool sends no token; otherwise every call is `rpc-http-401`;
- `RPC_PORT` is worker 0's HTTP port, the node's base port; worker N above 0 listens at the base port minus 200 × N.

The result is validated whole; the first fault in this order makes the whole snapshot stale (tokens in [Reason tokens](#reason-tokens)):

1. `result` is an object whose `version` is an unsigned integer.
   `version` is read before the shape, so a later version reports `snapshot-version-<n>` even when its shape changed.
2. `version` is 1.
3. The fields the decision reads fit the v1 model; every other field is ignored at every level, whatever its shape, so v1 can gain, drop or retype a field the decision does not read.
   `tracked_epoch`, `admission`, `admission.epoch` and `admission.fallback` are present in every swarm, possibly null; a missing one is `snapshot-malformed`, in a worker swarm too.
4. 1 to 16 swarms, each named `primary` or `worker-N` (`N` a decimal worker id from 0 to 65535 without a leading zero), each name once.
5. At most 10000 entries per swarm.
6. In a swarm that lists entries, at least one `bls_pubkey` is `0x` and 192 hex digits; an entry whose key is not is skipped and counted as `bad-keys`, and its swarm is additions-only that run.
7. The primary swarm exists and is `available: true`.
8. The primary's `tracked_epoch` is not null.
9. The available primary has a non-null `admission` (a null one there is `snapshot-malformed`).
10. The primary's `tracked_epoch` is not below its `admission.epoch`, when that is not null.
11. The primary's `admission.fallback` is null or `Unresolved`; `Missing`, `Stale` and `Contradictory` are stale under their own tokens, and any other value is stale as `fallback-unknown`.

The snapshot's epoch is the primary's `tracked_epoch`, the epoch whose pool it lists; the top-level `epoch` is not used.
A snapshot whose epoch is below the last applied epoch is `epoch-regressed`; an equal epoch is the normal case of the runs within one epoch.
A regression by 3 epochs or less, the TTL, is stale: exit 3, as after a node that restarted from a slightly older checkpoint.
A regression by more than the TTL is a local error: `RESULT=error` with `STALE_REASON=epoch-regressed`, exit 2, and the table is left as it is.
Such a gap means that the state dir comes from another network or another history, so the sync unit fails and the old allow sets do not stay in place unseen.
`--require-authoritative` refuses both with exit 1.
The recovery for a host that ran on another network is `off`, then `on`.
A primary `tracked_epoch` above its `admission.epoch` is accepted, and counted as one `pool-ahead` warning.

A worker swarm is authoritative when it is available, its `tracked_epoch` is not null and not below its `admission.epoch`, and its `admission` is not null and has a fallback of null or `Unresolved`.
A worker swarm that is absent from the snapshot or not authoritative is additions-only (see [Memory](#memory)); it never makes the snapshot stale, `admission: null` and a fallback this build does not know included.
A worker swarm that lacks one of the four keys of rule 3 is a shape fault, so the whole snapshot is `snapshot-malformed`; only a present `null` keeps a worker additions-only.
Any swarm that skipped an entry for a bad key (rule 6), the primary included, is additions-only for that run.
The skipped key may be one the swarm still holds, so its omissions strike nothing.

The 16-swarm cap allows the primary and 15 workers, so a node with more than 15 workers is `snapshot-swarms` on every run; more workers are a deployment constraint, and the deployments run one.
The default 8 MiB body cap binds before any count does: at roughly 600 B per entry it holds about 13000 entries over all swarms, so `rpc-body-too-large` fires before `snapshot-entries` can; the 32 MiB maximum holds about 55000, still under 16 swarms of 10000.
A node lists at most about 1100 entries per swarm: its 1024 tracked keys, the committees of its window, and its trusted and bootstrap peers.

Some stale reasons are expected and pass by themselves, and each keeps the loaded program:

- At node start: `rpc-unreachable` until its HTTP server is up, `rpc-error--32001` until it has set up its snapshot source, then `fallback-missing` until it accepts its first committee window, then `pool-unpublished` until the entered epoch publishes its pool.
  That takes seconds on a caught-up node and the whole catch-up on a syncing one.
- At every epoch entry: a brief `pool-unpublished`, since the node installs the new window before it publishes the new pool.
- Over a long epoch transition: `fallback-stale`, once the transition outlasts the node's 300 s admission lease.

`check-node.sh` reports such a reason only once `STALE_SINCE` is older than 2 epochs (see [Reason tokens](#reason-tokens)).

Faults inside a valid snapshot are absorbed, counted as occurrences over every swarm, and logged once per kind:

| Fault | What happens | Log kind | Status key |
|---|---|---|---|
| a slot name this build does not know | the slot is ignored | `unknown-slots` | `UNKNOWN_SLOTS` |
| uppercase hex in a `bls_pubkey` | the key is normalised to lowercase | `uppercase-keys` | none |
| a key listed twice in one swarm | slots and addresses merged | `duplicate-keys` | none |
| more than 32 entries in `multiaddrs` or `record_multiaddrs` | the first 32 of each list are read | `truncated-lists` | none |
| a `dns`, `dns4`, `dns6` or `dnsaddr` multiaddr | skipped, never resolved | `dns-skipped` | `DNS_SKIPPED` |
| any other multiaddr without a leading address | skipped | `unparsed` | `UNPARSED` |
| the primary's pool ahead of its window | accepted | `pool-ahead` | none |
| a `bls_pubkey` that is not `0x` and 192 hex digits | the entry is skipped; the swarm strikes nothing that run | `bad-keys` | `BAD_KEYS` |

Addresses: the first 32 of `multiaddrs` and the first 32 of `record_multiaddrs` both count.
The leading `/ip4/A` or `/ip6/A` segment is parsed into an address.
An IPv4-mapped IPv6 address becomes IPv4 (the mapped form only, never the deprecated compatible form).
Unspecified, multicast and link-local addresses (169.254.0.0/16, fe80::/10) are dropped without a warning, since they are never a peer's source.
When `record_multiaddrs` is present and its addresses differ from those of `multiaddrs`, the entry is a mismatch: both sets are allowed and `check` reports the key.

Fields the decision reads: `version`, `swarms[].network`, `available`, `tracked_epoch`, `admission.epoch`, `admission.fallback`, `entries[].bls_pubkey`, `slots`, `multiaddrs` and `record_multiaddrs`.
No other field is read: `worker_id`, `peer_id`, `network_pubkey`, `record_timestamp`, `source`, `admitted`, `admission.configured`, `admission.effective`, the admission counts and the top-level `epoch` may be absent, null or of any type; the admission mode never matters, because the firewall is a cost filter independent of the node's gate.
A field the decision does not read cannot freeze the table: a node release that drops or retypes one changes nothing here.
`tracked_epoch`, `admission`, `admission.epoch` and `admission.fallback` are present, possibly null.
`record_multiaddrs` may be null or absent; the node sends it only for a `stub` entry whose signed record lists other addresses.

After a snapshot that validated and folded into memory, the tool calls `tn_getCurrentEpochInfo` best effort and stores its `epochDuration` as `EPOCH_DURATION`.
A failure there logs `epoch-info-failed reason=<token>`, with the token of the RPC failure (`snapshot-malformed` when the body is not JSON, holds no `result` or its `result` is not an object, as for the snapshot) or `no-epoch-duration` when the answer holds no positive integer `epochDuration`, and never makes the run stale; the default is 21600 until a value is learned.

## The state dir

The scripts create the state dir as root with mode 0700; the tool never creates it.
Every run checks it first and refuses, with `state-dir-invalid` and exit 2 before touching anything, a path that is missing, a symlink, not a directory, owned by a uid other than the effective one (read from `/proc/self/status`) or not exactly mode 0700.
It also refuses a path whose last component is empty (a trailing `/`), `.` or `..`, with `does not end in a name; a trailing /, . or .. would follow a symlink`; the command line never passes one (see [Command line](#command-line)).

| File | Written by | Format | When |
|---|---|---|---|
| `config` | the scripts | [The config file](#the-config-file) | every verb and resync |
| `floor` | `capture-floor` | [The floor file](#the-floor-file) | `on` and every resync |
| `current.nft` | `sync` | [The program](#the-program) | renamed from `.current.nft.new` only after `nft -f` loaded it |
| `state.json` | `sync` | [Memory](#memory) | whenever its canonical bytes change, after the program is loaded or found loaded |
| `status` | `sync` | [The status file](#the-status-file) | every run that reached a decision |
| `lock` | every locking run | empty, mode 0600, never deleted | created on the first locked run |
| `busy` | a busy `sync`, without the lock | [The lock](#the-lock) | every run that found the lock held; removed by the next run that takes it |

Every file the tool writes has mode 0600 whatever the umask; a `lock` found with another mode is set to 0600 by the next locked run.
The directory is checked once, with `lstat`, when the run starts, and then held by its path: every later file open is by path, each with `O_NOFOLLOW`, which guards the last component only.
Each sync of the directory opens it with `O_NOFOLLOW|O_DIRECTORY`, so a sync never follows a symlink swapped in for it.
`state.json`, `status` and `floor` are written atomically: the bytes go to `.<name>.new`, created with `O_CREAT|O_EXCL|O_NOFOLLOW` and synced, then renamed into place, then the directory is synced.
The program is staged the same way in `.current.nft.new`.
A leftover `.<name>.new` from a run that died is removed by the next writer, which holds the lock; `.busy.new` is written without it and is the exception, see [The lock](#the-lock).
An empty directory at that name is removed too; one with anything in it is never emptied, and the write is `state-io-failed` with a detail ending `cannot remove the leftover: a directory is in the way: <os error>`.
Every file is opened without following symlinks, and every read also with `O_NONBLOCK`, so a FIFO is refused, never waited on.
Reads have no size cap, since every file is in the euid-owned 0700 dir.
Every temporary file lives in the state dir, never in `/tmp`.

### The lock

The lock is an exclusive `flock` on `lock`.

- `sync` without `--wait` exits 4 at once when the lock is held; with `--wait SECS` it retries every 200 ms for up to that long.
  The timer runs without `--wait`; the verbs that run the binary pass `--wait 30`.
- `capture-floor` waits up to 30 s.
- `check`, `status` and `render` take no lock and write nothing, so they answer while a sync runs.
- A busy `sync` writes nothing under the lock, not even `status`; it counts itself in `busy` instead, without the lock: `BUSY_SINCE=<unix seconds>`, when the first busy run of the series started, and `BUSY_RUNS=<count>`, the busy runs in a row so far, the current one included.
  The bytes go to `.busy.new`, created with `O_CREAT|O_EXCL|O_NOFOLLOW` and synced, then renamed into place.
  A `.busy.new` already there may belong to a busy run still writing, so it is never removed unless it is older than 60 s, left by a run that died; otherwise the mark is skipped with a `busy-mark-skipped` warning and the run still exits 4.
  The third busy run in a row exits 2 with `error reason=lock-stuck` instead of 4, so a lock held across three timer runs (about 15 minutes) fails the unit, which `check-node.sh` reports; `status` shows the series as `BUSY_SINCE` and `BUSY_RUNS` meanwhile.
  The next run that takes the lock, `capture-floor` included, removes `busy` and `.busy.new` before anything else; a removal that fails is a `busy-mark-stuck` warning.
- Any other failure to take the lock is `state-io-failed`, exit 2, with nothing written.
- `lock` itself is created by the first run that takes the lock, a refused one included.

Bash never holds `lock` while the binary runs, since a second open file description conflicts with the tool's own attempt.
`off` never runs the binary: it stops the timer, the sync service and the boot unit, whose `ExecStop=-/usr/sbin/nft delete table inet tn_p2p_allow` deletes the table once outside the lock, then holds `flock -w 30` on `lock` itself around the table delete and the removal of the state dir.

## Memory

Memory is keyed by `(bls_pubkey, swarm, ip)` and holds `seen`, the epoch the address was last listed.
Each validated snapshot of epoch E is folded in:

1. Every address of every entry in every swarm gets `seen = E`, and the key's absent count in that swarm goes back to 0.
2. A remembered address stays while `E - seen` is below 3: a key listed as `unresolved` or without addresses keeps its last-known addresses at E, E+1 and E+2 and loses them at E+3.
3. When an authoritative swarm that skipped no entry no longer lists a key, the key gets one absent strike for that swarm, and its memory for that swarm is removed on the second consecutive strike.
   Strikes count such runs, not epochs, so a key missing from two consecutive 5-minute runs is removed.
4. A swarm that is absent, not authoritative, or that skipped an entry (a bad key) is additions-only: its entries refresh `seen` and clear strikes, the keys it omits get no strike and keep their strike count, and its memory is kept subject only to the TTL.
5. Empty maps are pruned and the state's epoch becomes E.

A stale run never reaches memory, so it neither strikes nor refreshes.
The dynamic set is every address memory holds; when it is empty the run is stale with `empty-set` (the same guard `on` applies), so a floor-only table is never built.

`state.json` is compact JSON and a newline:

```json
{"version":1,"epoch":42,"keys":{"0x<192 lowercase hex>":{"primary":{"absent":0,"ips":{"192.0.2.10":42}}}}}
```

Keys sort by their lowercase hex, swarms by name, and addresses IPv4 first and numerically within a family.
A missing file is the empty state at epoch 0, and a symlink or a special file at `state.json` is `state-io-failed`.
The file must be exactly what the tool writes for a state it can reach: malformed JSON, another version, an unknown field, an uppercase or malformed key, a swarm name other than `primary` or `worker-N` as the snapshot spells them, a non-canonical address, a `seen` above the epoch or past the TTL, an absent count of 2 or more, an empty map, or any other spelling is `state-invalid`, exit 2.
The recovery is `firewall-setup.sh --p2p-committee off`, then `on`.

`state.json` is rewritten whenever its canonical bytes differ from the file, even when the program is unchanged and `nft -f` is skipped, because a first strike or a refreshed `seen` changes memory without changing any address.
An unchanged snapshot produces identical bytes, so the file and its mtime stay.

## The program

The sets of one program:

- `allow_v4` and `allow_v6`: the dynamic set, the floor and the host entries of `P2P_ALLOW_FROM`.
- `static_v4` and `static_v6`: the network entries of `P2P_ALLOW_FROM`.

The program for ports 49590 and 49594, two IPv4 addresses and one static network, byte for byte:

```text
# firewall-setup.sh: P2P committee allowlist, schema 1; loaded whole by nft -f (one transaction).
table inet tn_p2p_allow {
    set allow_v4 { type ipv4_addr; }
    set allow_v6 { type ipv6_addr; }
    set static_v4 { type ipv4_addr; flags interval; }
    set static_v6 { type ipv6_addr; flags interval; }
    counter tn_accept_p2p_listed { }
    counter tn_drop_p2p_unlisted { }
}
flush table inet tn_p2p_allow
flush set inet tn_p2p_allow allow_v4
flush set inet tn_p2p_allow allow_v6
flush set inet tn_p2p_allow static_v4
flush set inet tn_p2p_allow static_v6
table inet tn_p2p_allow {
    chain input {
        type filter hook input priority -20; policy accept;
        udp dport { 49590, 49594 } ip saddr @allow_v4 counter name "tn_accept_p2p_listed" accept
        udp dport { 49590, 49594 } ip saddr @static_v4 counter name "tn_accept_p2p_listed" accept
        udp dport { 49590, 49594 } ip6 saddr @allow_v6 counter name "tn_accept_p2p_listed" accept
        udp dport { 49590, 49594 } ip6 saddr @static_v6 counter name "tn_accept_p2p_listed" accept
        udp dport { 49590, 49594 } counter name "tn_drop_p2p_unlisted" drop
    }
}
add element inet tn_p2p_allow allow_v4 {
    192.0.2.10,
    198.51.100.7
}
add element inet tn_p2p_allow static_v4 { 203.0.113.0/24 }
```

`tests/golden/program-6.6.nft` pins this text, and further goldens pin the other shapes:

- The header comment is part of the contract; the host-metrics collector sums the two `tn_` counters by name.
- Ports are always written as `{ a, b }`, sorted and deduplicated, even for a single port: `{ 49590 }`.
- An `add element` block is left out when its set is empty.
- A set with one element is written inline, `{ X }`; a set with more has one element per line, indented 4 spaces, separated by commas.
- Addresses and networks are in numeric order; IPv6 is printed in the RFC 5952 compressed form; a network is printed as its masked network address and prefix.
- The text holds no time, epoch or count, so equal sets give byte-equal programs.
- No input string reaches the text, only formatted addresses, networks and ports, so nft syntax cannot be injected.

### Idempotence

`sync` skips `nft -f` and the write of `current.nft` only when all of these hold:

- the program equals `current.nft` byte for byte;
- the table exists, and its four sets hold exactly the desired elements;
- the table is not dormant: its `table` object carries no `flags` key;
- chain `input` exists with type `filter`, hook `input`, priority -20 and policy `accept`;
- it holds exactly the program's 5 rules in order, each with its `udp dport` ports, its `ip`/`ip6 saddr` set, its named counter and its verdict;
- both named counters exist.

Elements are compared as parsed values, never as text: a `/32` or `/128` prefix counts as its address, and a range that is exactly one CIDR block counts as that block (nft 1.0.2 lists a network reaching the top of the address space as a range).
Rules are compared as nft lists their expressions, so a single port printed as a number and a port set printed as an anonymous set both compare as ports, and any expression outside those forms makes the rule differ.
Anything else re-applies, which is how a sync heals an element, a set, a rule or a counter deleted by hand, a verdict, a policy or a port list changed by hand, and a table made dormant by hand.
The listing runs only when the table is present and the program equals `current.nft`, since either failing already re-applies; on such a run the check costs one `nft -j list table inet tn_p2p_allow`.
Re-applying the same program or a changed one keeps both counters: seen on nft 1.0.2 and 1.0.9, and checked on the Ubuntu 22.04 and 24.04 runner kernels by the real-kernel job.
Re-applying the program also wakes a dormant table, since the program declares the table without flags: seen on nft 1.0.2, 1.0.9 and 1.1.3.

Two hand edits are beyond a re-apply, and the recovery from both is `off`, then `on`:

- An extra base chain in the table is invisible to the comparison, and `flush table` empties its rules but keeps the chain and its policy, so a `policy drop` there keeps dropping the host's whole input path.
- Chain `input` recreated with another priority or hook differs from the program, so the run re-applies, but the kernel refuses to change a base chain's hook or priority: every run is then `nft-apply-failed`.

### How nft is run

nft runs from `/usr/sbin/nft` (or `--nft`), never through a shell, with a cleared environment holding only `PATH=/usr/sbin:/usr/bin:/sbin:/bin` and `LC_ALL=C`:

| Call | Used by | For |
|---|---|---|
| `nft -j list tables inet` | `sync`, `check`, `status`, `render --check` | whether the table exists, and whether nft works at all |
| `nft -j list table inet tn_p2p_allow` | `sync` (when the program is unchanged), `check`, `status` | the table's flags, the elements of the four sets, the counters, and the chain's declaration and rules |
| `nft -f <state-dir>/.current.nft.new` | `sync` | applying the program, one transaction |
| `nft -f <state-dir>/current.nft` | the stale path of `sync` | reloading the last-good program into an absent table |
| `nft -c -f -` | `render --check` | checking the program without applying it |

Every `sync` lists the tables before it applies anything, so a missing CAP_NET_ADMIN is caught there; nft 1.0.2 prints nothing on a refused `-f`.
Any failure of either listing call is `nft-unavailable`, exit 2, with two exceptions in `sync`, which then applies the program:

- the table listing fails and a second tables listing shows the table gone, deleted while the node was being asked;
- nft prints the table listing but the tool cannot read it: the run logs one `listing-unreadable detail=…` warning and re-applies, since the comparison needs a listing it can read.

`check`, `status` and `render` touch nothing on `nft-unavailable`.
`sync` holds the lock by then, so it records the failure like every local error, `RESULT=error` with `STALE_REASON=nft-unavailable`, under the closing line `error reason=nft-unavailable action=none detail=…`; it never asks nft again in that run, and the table is left as it is.
Only the elements of the four sets are read, so a set or a map added by hand, whatever it holds, never makes the listing unreadable.
`check` and `status` report an unreadable listing as `nft-unavailable`.
The tool never deletes the table; `off` does.

Nothing caps the program itself.
The default 8 MiB body cap bounds one snapshot at roughly 440k addresses (about 6800 entries of 64 addresses each), a program of 9 to 20 MB, and memory adds only what the snapshots of the last 3 epochs listed; the 32 MiB maximum of `RPC_MAX_BODY_MIB` allows four times that.
The node's own limits, about 1024 tracked keys per swarm and at most 4 addresses in a signed record, put a realistic maximum near 65k addresses; the real-kernel job loads such a program in well under a second (0.2 to 0.6 s measured on nft 1.0.2, 1.0.9 and 1.1.3), far below the unit's 90 s.

## A sync run

In the order that decides what a run may touch:

1. The state dir passes its checks (`state-dir-invalid`) and the lock is free (busy, exit 4, or `lock-stuck`, exit 2, on the third busy run in a row); otherwise nothing is touched but the busy mark `busy`.
2. `config`, `floor` and `state.json` are read; an invalid one is a local error.
3. nft lists its tables (`nft-unavailable`, exit 2, a local error: `status` is written and the table is not touched).
4. The snapshot is fetched, validated and folded into memory; a snapshot that is not authoritative, a regressed epoch and an empty dynamic set are stale, and an epoch regressed by more than the TTL is a local error (exit 2).
5. The program is rendered and applied, or found already loaded ([Idempotence](#idempotence)).
6. `state.json` is written when its bytes changed, then `status`, then the stdout line.

### The stale path

Every stale reason and every local error after step 1 takes the stale path, `nft-unavailable` included: that one takes action `none` without asking nft again, writes `status` and exits 2.

- The tables are listed again first, unless the run has just loaded the program, so a table deleted while the node was being asked counts as absent.
  When that listing fails, the run logs one `nft-unavailable detail=…` warning, takes action `none` and goes on: it writes `status` and exits 3, or 2 for a local error.
- A present table is kept as it is and never re-applied, since it may be newer than `current.nft`.
  A table damaged or made dormant by hand therefore stays so until the next fresh run; `check` reports a dormant one as `dormant` meanwhile.
- An absent table is reloaded with `nft -f current.nft` when `current.nft` exists; with no `current.nft` nothing is loaded.
  The sets are never flushed and a floor-only table is never built.
- `state.json`, `current.nft` and `LAST_GOOD` are left untouched.
- `status` gets `RESULT=stale` (exit 3) or `RESULT=error` (exit 2), `STALE_REASON` the token, and `STALE_SINCE` only when it was empty.
- One log line `stale reason=<token> action=<action>` (warning) or `error reason=<token> action=<action> detail=…` (error), with action `kept`, `reloaded`, `none` (no `current.nft`, or the tables listing failed) or `reload-failed`.
- A failed reload overrides the run's reason: `STALE_REASON=reload-failed`, `RESULT=error`, exit 2, and the original reason stays in the first log line.

With `--require-authoritative` every exit-3 reason is refused instead: exit 1, nothing written (not `status`, `state.json`, `current.nft` or the table), and no reload.
Local errors under `--require-authoritative` still exit 2 and take the stale path.

### Reason tokens

Every token below appears as `STALE_REASON` in `status`, as `reason=` on the stdout line and as `reason=` in the log line, except where the table says otherwise.

| Token | Trigger | `sync` exit | `RESULT` |
|---|---|---|---|
| `rpc-unreachable` | connection refused, broken or closed before any response byte, or a connect, read or overall timeout | 3 | `stale` |
| `rpc-http-<code>` | an HTTP status other than 200, such as `rpc-http-503`; the first status line is the answer, so an interim 1xx, which the request never asks for, reads as its code | 3 | `stale` |
| `rpc-bad-http` | a response that breaks HTTP/1.1 framing | 3 | `stale` |
| `rpc-body-too-large` | a head over 16 KiB or a decoded body over `RPC_MAX_BODY_MIB` (8 MiB by default) | 3 | `stale` |
| `snapshot-malformed` | a body that is not JSON, no `result`, a `result` that is not an object, no valid `version`, a shape outside the v1 model, or an available primary with `admission: null` | 3 | `stale` |
| `rpc-method-missing` | JSON-RPC error -32601: the node lacks `tn_admissionSnapshot`, because its release predates the method or `tn` is not in its `--http.api` | 3 | `stale` |
| `rpc-error-<code>` | any other JSON-RPC error, its code written literally, so -32001 reads `rpc-error--32001`; an `error` member without an integer `code` is `snapshot-malformed` | 3 | `stale` |
| `snapshot-version-<n>` | `version` other than 1, such as `snapshot-version-2` | 3 | `stale` |
| `snapshot-swarms` | no swarm, more than 16, a bad name or a name listed twice | 3 | `stale` |
| `snapshot-entries` | more than 10000 entries in a swarm | 3 | `stale` |
| `snapshot-bls` | a swarm that lists entries and none has a `bls_pubkey` of `0x` and 192 hex digits | 3 | `stale` |
| `primary-unavailable` | no primary swarm, or `available: false` | 3 | `stale` |
| `pool-unpublished` | the primary's `tracked_epoch` is null, or below its `admission.epoch` | 3 | `stale` |
| `fallback-missing` | the primary's fallback is `Missing` | 3 | `stale` |
| `fallback-stale` | the primary's fallback is `Stale` | 3 | `stale` |
| `fallback-contradictory` | the primary's fallback is `Contradictory` | 3 | `stale` |
| `fallback-unknown` | the primary's fallback is a value this build does not know | 3 | `stale` |
| `epoch-regressed` | the snapshot's epoch is below the applied epoch; it clears by itself once the node's tracked epoch is back at or above the applied one, as after a node whose startup record sync failed replays old epochs; after a far-future `tracked_epoch` was accepted once, every honest snapshot regresses, it never clears, and the recovery is `off`, then `on`; a regression by more than 3 epochs is a local error instead, `RESULT=error` and exit 2 | 3 | `stale` |
| `empty-set` | memory holds no address after the snapshot | 3 | `stale` |
| `config-invalid` | `config` is missing, unreadable or breaks the grammar | 2 | `error` |
| `floor-invalid` | `floor` is unreadable or malformed; for `capture-floor`, an input it cannot read | 2 | `error` |
| `state-invalid` | `state.json` is not in the form the tool writes; recover with `off`, then `on` | 2 | `error` |
| `state-io-failed` | a read, write, rename, sync or lock failure in the state dir, or a symlink or special file where a file should be (at `config` or `floor` it is `config-invalid` or `floor-invalid` instead) | 2 | `error`, or no status when the lock itself failed |
| `nft-apply-failed` | `nft -f` did not confirm the load: it refused the program, and the transaction is atomic, so the live table is unchanged; or a signal ended it, maybe after it committed; `current.nft` is kept either way, so the next run applies the program again or finds it loaded | 2 | `error` |
| `reload-failed` | the stale path's `nft -f current.nft` failed | 2 | `error` |
| `state-dir-invalid` | the state dir failed its checks | 2 | no status written |
| `nft-unavailable` | nft is missing, failed a listing call, was refused it or was killed after 10 s; a table listing of `sync` that nft printed and the tool cannot read re-applies instead (`listing-unreadable`) | 2 | `error` from `sync`; no status written by `check`, `status` or `render` |
| `busy` | the lock is held (log line `busy`), fewer than 3 runs in a row | 4 | no status written; `busy` counts the run |
| `lock-stuck` | the lock is held for the third `sync` run in a row (log line `error reason=lock-stuck`) | 2 | no status written; `busy` counts the run |

Log-only tokens, never written to `status`: `usage` (a relative `--nft`), `snapshot-unreadable` (`render --snapshot` cannot read its file), `nft-check-failed` (`render --check` and nft rejected the program), `output-failed` (stdout could not be written, or `status --json` could not be serialised) and `no-epoch-duration` (the `epoch-info-failed` reason of an answer without a positive integer `epochDuration`).

The deployment's `on` maps exit 1 with `reason=rpc-method-missing` on the stdout line to "this node release lacks tn_admissionSnapshot, or tn is not in its --http.api; update the node or add tn to --http.api", and `check-node.sh` prints the same text for that reason.
`check-node.sh` reports at once: `rpc-method-missing`, `snapshot-version-*`, `epoch-regressed`, `state-invalid`, `snapshot-malformed`, `rpc-body-too-large`, `snapshot-swarms`, `snapshot-entries`, `snapshot-bls` and `fallback-unknown`, which can need the operator, since a healthy node keeps giving the same answer and none of them passes by itself; any `RESULT=error`; and a sync unit whose last run failed, by its `Result` and `ExecMainStatus` (exit 0, 3 and 4 are not failures).
It reports every other reason once `STALE_SINCE` is older than 2 epochs.
`firewall-setup.sh --p2p-committee status` warns at once on the same reasons, on any `RESULT=error`, and on a failed sync-unit result, with the same wording as check-node.

## Outputs

### The `sync` line

Every `sync` run that wrote `status`, tried to and failed, or was refused under `--require-authoritative`, prints exactly one line on stdout:

```text
result=applied reason= epoch=42 v4=3 v6=1 static=1 floor=2 keys=2 dns_skipped=0 unparsed=0
```

- `result` is `applied`, `unchanged`, `stale` or `error`, the `RESULT` written; a refusal prints `stale` and exits 1.
- `reason` is `STALE_REASON`, empty on a fresh run.
- `epoch` is `EPOCH`, empty before the first good run.
- `v4` and `v6` are `ALLOWED_V4` and `ALLOWED_V6`, `static` is `STATIC_V4` plus `STATIC_V6`, and `floor`, `keys`, `dns_skipped` and `unparsed` are `FLOOR`, `KEYS`, `DNS_SKIPPED` and `UNPARSED`.

The counts come from the status the run wrote, or tried to write.
A stale or error run keeps every count of the previous status, so its line shows the previous counts: a first run that goes stale prints `floor=0` even with a floor file, and a refusal prints the counts of the last status on disk.
A run whose write of `status` failed prints `result=error reason=state-io-failed` although no new status reached the disk, with the counts of the status it failed to write.
`nft-unavailable` in `sync` writes `status` like every local error, so it prints `result=error reason=nft-unavailable` with the previous counts.
No line is printed on a usage error, an unsafe state dir, busy, `lock-stuck` or a lock failure.

### `check`

`check` reads `config` for the RPC port, `status` for the applied `EPOCH` and `state.json` for the addresses the last good sync held, lists the table, then fetches the snapshot as `sync` does.
It reads `state.json` before the listing, because `sync` renames it into place only after the table holds it.
It takes no lock and writes nothing.
It prints up to 5 lines `missing <ip>`, then up to 5 lines `mismatch 0x<first 16 hex digits of the key>`, then one line:

```text
result=ok missing_total=0 mismatch_total=0
```

| Verdict | Meaning | Exit | Lines before it |
|---|---|---|---|
| `ok` | every current committee address of the primary swarm is in `allow_v4` or `allow_v6` | 0 | `mismatch` lines |
| `missing` | a current committee address is in neither allow set, and `state.json` holds one such address or cannot be read | 1 | `missing` and `mismatch` lines |
| `absent` | the table does not exist; the node is not asked | 1 | none |
| `dormant` | the table exists but is dormant, so it enforces nothing, whatever the snapshot says | 1 | `missing` and `mismatch` lines as for the table awake; none when the snapshot is not authoritative or its epoch is below `EPOCH` |
| `behind` | the snapshot's epoch is above `EPOCH`, no good sync has run yet, or every missing current address is one `state.json` does not hold yet: the next sync catches up | 3 | `missing` and `mismatch` lines, for information |
| `stale` | the snapshot is not authoritative, or its epoch is below `EPOCH` | 3 | none |

When more than one verdict applies, the first of these wins: an error (exit 2), `absent`, `dormant`, `stale`, `behind`, `missing`, `ok`.

- An address counts as present only as the very element, a full-length prefix included; a static network that covers it does not count.
- A mismatch is a key, in any swarm, whose `record_multiaddrs` give other addresses than its `multiaddrs`; both are allowed, so mismatches never change the verdict.
- The totals count every missing address and every mismatched key, past the 5 lines shown.
- A `state.json` that is absent, unreadable or invalid is no error for `check`: every missing address then counts as one it held, so a gap at the applied epoch is `missing` rather than `behind`.
- `stale` logs `stale reason=<token>`, and for a snapshot below `EPOCH` `stale reason=epoch-regressed snapshot_epoch=N applied_epoch=N`; `behind` logs `behind snapshot_epoch=N applied_epoch=N`, with `applied_epoch=` empty before the first good sync and both epochs equal when the missing addresses are ones `state.json` does not hold yet.
- `ok`, `missing`, `absent` and `dormant` log no closing line, so a `dormant` run logs no stale reason even when the snapshot is not authoritative.

### The status file

`<state-dir>/status` holds one `KEY=VALUE` line per key, in this order:

| Key | Value | Meaning |
|---|---|---|
| `STATUS_VERSION` | `1` | the format |
| `TOOL_VERSION` | `0.1.1` | the version of the build that wrote the file |
| `RESULT` | `applied`, `unchanged`, `stale`, `error` or empty | how the last run that reached a decision ended; empty before the first |
| `LAST_RUN` | unix seconds | when that run started, once it held the lock |
| `LAST_GOOD` | unix seconds or empty | when a run last applied the program or found it loaded |
| `EPOCH` | integer or empty | the epoch of the snapshot the loaded program was built from |
| `EPOCH_DURATION` | seconds | the node's `epochDuration`, 21600 until learned |
| `STALE_SINCE` | unix seconds or empty | when the current series of stale or failed runs began; empty while fresh |
| `STALE_REASON` | a [reason token](#reason-tokens) or empty | the reason of the last stale or failed run; empty while fresh |
| `ALLOWED_V4` | integer | elements of `allow_v4` |
| `ALLOWED_V6` | integer | elements of `allow_v6` |
| `STATIC_V4` | integer | networks of `static_v4` |
| `STATIC_V6` | integer | networks of `static_v6` |
| `FLOOR` | integer | addresses in the floor |
| `KEYS` | integer | BLS keys in memory |
| `DNS_SKIPPED` | integer | `dns*` multiaddrs in the snapshot, never resolved |
| `UNPARSED` | integer | other multiaddrs without a leading address |
| `UNKNOWN_SLOTS` | integer | slot names this build does not know |
| `BAD_KEYS` | integer | entries skipped for a bad key |

- Every value matches `[A-Za-z0-9._:-]*`, so a per-key regex read in bash is safe and nothing is ever unquoted.
  A value outside that grammar would be a bug in the writer; it is written as `invalid` with a `status-value-invalid key=<KEY>` warning.
- An empty value means not known yet.
- A good run writes every key, with `LAST_GOOD=LAST_RUN` and both `STALE_*` keys empty.
- A stale or failed run changes only `TOOL_VERSION`, `RESULT`, `LAST_RUN`, `STALE_SINCE` (when empty), `STALE_REASON` and `EPOCH_DURATION` (when learned in that run); every count, `EPOCH` and `LAST_GOOD` stay as the last good run left them.
- Busy and `lock-stuck` runs, usage errors, an unsafe state dir, a lock failure and refusals write no status; busy and `lock-stuck` runs write the busy mark `busy` instead, and `nft-unavailable` under the lock writes a status like any local error.
- Runs read the file back only to carry values forward: every value on the stale path, `EPOCH_DURATION` on a good run whose epoch info failed, and the applied `EPOCH` that `check` compares with.
  A file of another `STATUS_VERSION` reads as the status before the first run, and so does an unreadable one, with a `status-unreadable` warning.

### `status`

`status` prints the status file's 19 lines, then 9 live keys:

| Key | Value | Meaning |
|---|---|---|
| `LOADED` | `true`, `false` or empty | whether the table exists; empty when nft could not list it |
| `AGE_SECS` | integer or empty | now minus `LAST_GOOD`, 0 when the clock went back; empty before the first good run |
| `STALE` | `true`, `false` or empty | whether `AGE_SECS` is above 2 × `EPOCH_DURATION`; empty before the first good run |
| `BUSY_SINCE` | unix seconds or empty | when the current series of busy `sync` runs began, from the busy mark `busy`; empty while there is none |
| `BUSY_RUNS` | integer or empty | how many `sync` runs in a row found the lock held; empty while there is none |
| `COUNTER_ACCEPT_PACKETS`, `COUNTER_ACCEPT_BYTES` | integer or empty | counter `tn_accept_p2p_listed` |
| `COUNTER_DROP_PACKETS`, `COUNTER_DROP_BYTES` | integer or empty | counter `tn_drop_p2p_unlisted` |

The counters are empty when nft could not list the table, the table is absent or the counter is gone.
`LOADED` is `true` for a dormant table too; `check` is what reports it.
The 9 live keys are computed on every call and never written to the status file, which has no `STALE` key.
`status` takes no lock and writes nothing; it reads `busy` without the lock, and a mark it cannot read leaves both `BUSY_*` keys empty with a `busy-mark-unreadable` warning.

### `status --json`

`status --json` prints exactly one line, a JSON object, with these keys in this order:

| Key | Type | Source |
|---|---|---|
| `loaded` | bool or null | `LOADED` |
| `epoch` | integer or null | `EPOCH` |
| `allowed_v4` | integer | `ALLOWED_V4` |
| `allowed_v6` | integer | `ALLOWED_V6` |
| `static` | integer | `STATIC_V4` plus `STATIC_V6` |
| `floor` | integer | `FLOOR` |
| `keys` | integer | `KEYS` |
| `dns_skipped` | integer | `DNS_SKIPPED` |
| `bad_keys` | integer | `BAD_KEYS` |
| `last_good` | integer or null | `LAST_GOOD` |
| `age_secs` | integer or null | `AGE_SECS` |
| `stale` | bool or null | `STALE` |
| `stale_since` | integer or null | `STALE_SINCE` |
| `stale_reason` | string or null | `STALE_REASON`, null when empty |
| `busy_since` | integer or null | `BUSY_SINCE` |
| `busy_runs` | integer or null | `BUSY_RUNS` |
| `counters` | object | `{"accepted": …, "dropped": …}`, the packet counts of the two counters, each an integer or null |

A value that is not known is `null`, never an empty string.
Before the first run, with the table loaded and nft working, it prints:

```json
{"loaded":true,"epoch":null,"allowed_v4":0,"allowed_v6":0,"static":0,"floor":0,"keys":0,"dns_skipped":0,"bad_keys":0,"last_good":null,"age_secs":null,"stale":null,"stale_since":null,"stale_reason":null,"counters":{"accepted":0,"dropped":0}}
```

The tool never emits the keys `enabled`, `persistent`, `timer` or `reason`.
The scripts own those facts and splice them in front with `printf` (`"${json#\{}"`); when the binary is missing or exits non-zero they emit only their four keys, with `reason` set to `tool-missing` or `tool-error`.

### `render`

`render [--snapshot FILE] [--check]` prints the program `sync` would load on stdout and one summary line on stderr, and writes nothing.
The summary is the run's closing line, so the log's cap never drops it.

- Memory comes from `state.json` and is updated in memory only; no lock is taken.
- `--snapshot FILE` reads a regular file of at most `RPC_MAX_BODY_MIB` (8 MiB by default) holding either the `result` object or a whole JSON-RPC response; without it the node is asked.
  A larger file is `rpc-body-too-large` and bytes that are not JSON are `snapshot-malformed`, both refused with exit 1 as from the node.
- A printed program has the summary `result=rendered reason= epoch=… v4=… …` and exit 0.
- A stale reason prints no program, the summary `result=stale reason=<token> …` and exit 1; its `epoch` and counts are those of memory as `state.json` holds it, epoch 0 and no keys when there is none.
- With `--check`, nft must list its tables once `config`, `floor` and `state.json` are read and before the snapshot is, and must accept the program with `nft -c -f -`, or the run exits 2 without printing it; this needs CAP_NET_ADMIN.

### Log lines

Every log line goes to stderr, one event per line: the event name, then `key=value` fields.

- Under systemd a line starts with `<3>` (error) or `<4>` (warning), which journald reads as its priority.
  The prefix appears only when `JOURNAL_STREAM` names the device and inode of fd 2, systemd's documented check, so interactive output stays plain.
- A value that is not plain printable ASCII is written quoted and escaped, so an event always stays on one line.
- A run writes at most 8 lines to stderr.
  Its closing line, the one that says how it ended (`error`, `stale`, `refused`, check's `behind`, `stale` or `error`, render's `result=` summary), is never dropped and is always the last line.
  The lines before it share the other 7 slots; when more than 7 arrive, 6 are written and the 7th slot becomes `log-capped dropped=N`, N counting every line before the closing line that was not written.
  A run with no closing line (a fresh or busy `sync`, a `check` that ends `ok`, `missing`, `absent` or `dormant`, or `status`) writes at most 7 lines.
- On the stale path, a failed reload closes the run with `error reason=reload-failed`, and a failed write of `status` with `error reason=state-io-failed`; the stale path's own line comes before it.
- The closing line is written when the run ends, after its stdout line.
- The events: `error`, `stale`, `refused`, `busy`, `busy-mark-skipped`, `busy-mark-unreadable`, `busy-mark-stuck`, `behind`, `nft-path`, `nft-unavailable`, `listing-unreadable`, `static-catch-all`, `static-covered`, `floor-missing`, `absorbed kind=<kind> count=N`, `epoch-info-failed`, `status-unreadable`, `status-value-invalid` and `log-capped`.
- `capture-floor` writes its single failure line without a prefix: `capture-floor: <token>: <detail>`.

The deployment reads exit codes, stdout lines and the status file, never the log lines.
One exception: the `result=` line of `check` carries no reason, so the deployment reads the `reason=` word of the `<3>error reason=…` and `<4>stale reason=…` lines `check` writes, and that word on those two events of `check` is part of this contract.
Either line is `check`'s closing line, so the cap never drops it; it reaches stderr after the stdout `result=` line, which matters only to a reader that merges the two streams.

## What the tool never does

- It never reads `/etc/telcoin`, `.node-meta` or the node's data dir; the scripts hand it `config` and `floor`, and only `capture-floor` (run outside the sandbox) and `render --snapshot` open files named on the command line.
- It reads no environment variable but `JOURNAL_STREAM`, and nft gets a cleared environment.
- It opens one kind of connection, to `127.0.0.1:RPC_PORT`, and never resolves a name; `dns*` multiaddrs are skipped.
- It runs no program but nft, never through a shell.
- It never creates the state dir, never writes outside it, and never deletes the table or flushes the sets on an error path.
- It never parses bash quoting, YAML or the deployment's own files.

The sync unit holds it to that: `InaccessiblePaths=/etc/telcoin` plus the data dir, `ReadWritePaths=` for the state dir with `ReadOnlyPaths=` for `config` and `floor` inside it, `IPAddressAllow=localhost`, `MemoryDenyWriteExecute=yes` and `CapabilityBoundingSet=CAP_NET_ADMIN`.

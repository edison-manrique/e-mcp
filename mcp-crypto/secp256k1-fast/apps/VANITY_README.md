# ⚡ Vanity Address Generator — secp256k1-zig

High-performance multi-threaded vanity address generator for Bitcoin and Ethereum, written in pure Zig with zero dependencies.

## Features

- **Blazing Fast**: Incremental point addition (`P += G`) instead of full scalar multiplication per key
- **Multi-Threaded**: Auto-detects CPU core count or manual thread configuration
- **Multi-Rule**: Search for multiple patterns simultaneously (first match wins)
- **Match Modes**: `prefix` (starts with), `suffix` (ends with), `contains`
- **Case Sensitivity**: Case-insensitive by default, or strict case-sensitive matching
- **Pattern Validation**: Pre-validates patterns against address charset before starting CPU work
- **Address Types**: P2PKH, P2SH-P2WPKH, P2WPKH (SegWit), P2TR (Taproot), ETH (EIP-55)
- **Lock-Free**: 100% atomic coordination between threads (no mutexes)
- **CLI + JSON Config**: Use command-line flags or a JSON configuration file

## Build

```bash
# Build the vanity CLI (release mode for max speed)
zig build -Doptimize=ReleaseFast

# The binary is located at:
./zig-out/bin/vanity-cli
```

## Usage

### Command-Line Flags

```bash
# Search for a BTC P2PKH address starting with "777"
vanity-cli --type p2pkh --prefix 777

# Search for an ETH address starting with "DEAD"
vanity-cli --type eth --prefix DEAD

# Search for a SegWit address ending with "zzz"
vanity-cli --type p2wpkh --suffix zzz

# Search with multiple rules (first match wins)
vanity-cli --type p2pkh --prefix 777 --contains btc --suffix ZZZ

# Specify thread count and case-sensitive matching
vanity-cli --type eth --prefix AbCd --threads 16 --sensitive

# Load rules from a JSON config file
vanity-cli --config vanity_example.json
```

### JSON Configuration File

Create a `.json` file with the following structure:

```json
{
  "address_type": "p2pkh",
  "threads": 8,
  "case_sensitive": false,
  "rules": [
    { "pattern": "777", "mode": "starts_with" },
    { "pattern": "btc", "mode": "contains" },
    { "pattern": "ZZZ", "mode": "ends_with" }
  ]
}
```

**Fields:**

| Field            | Type     | Default       | Description                              |
|------------------|----------|---------------|------------------------------------------|
| `address_type`   | string   | `"p2pkh"`     | `p2pkh`, `p2sh`, `p2wpkh`, `p2tr`, `eth`|
| `threads`        | integer  | auto-detect   | Number of CPU worker threads             |
| `case_sensitive` | boolean  | `false`       | Exact case matching                      |
| `rules`          | array    | required      | Array of search rules (see below)        |

**Rule object:**

| Field     | Type   | Description                                       |
|-----------|--------|---------------------------------------------------|
| `pattern` | string | Pattern to search for                             |
| `mode`    | string | `starts_with` / `ends_with` / `contains`          |

## Valid Characters by Address Type

Each address type uses a specific character set. Patterns **must only use valid characters**, or the tool will reject them before starting the search.

| Address Type       | Prefix  | Valid Characters                                    | Forbidden            |
|--------------------|---------|-----------------------------------------------------|----------------------|
| **P2PKH** (Legacy) | `1...`  | `1-9`, `A-Z` (no I,O), `a-z` (no l)                | `0`, `O`, `I`, `l`   |
| **P2SH**           | `3...`  | Same as P2PKH (Base58)                              | `0`, `O`, `I`, `l`   |
| **P2WPKH** (SegWit)| `bc1q...`| `qpzry9x8gf2tvdw0s3jn54khce6mua7l`                | `1`, `b`, `i`, `o`   |
| **P2TR** (Taproot) | `bc1p...`| Same as P2WPKH (Bech32)                            | `1`, `b`, `i`, `o`   |
| **ETH** (EIP-55)   | `0x...` | `0-9`, `a-f`, `A-F`                                | `g-z`, `G-Z`         |

### Validation Examples

```bash
# ERROR: '0' is not valid in Base58 (P2PKH)
vanity-cli --type p2pkh --prefix 0abc
# -> PATTERN VALIDATION ERROR: Pattern contains invalid Base58 chars

# ERROR: 'G' is not valid hex (ETH)
vanity-cli --type eth --prefix DEADG
# -> PATTERN VALIDATION ERROR: Pattern contains invalid Hex chars

# OK: valid Base58 characters
vanity-cli --type p2pkh --prefix 777

# OK: valid hex characters
vanity-cli --type eth --prefix DEAD
```

## Architecture

```
source/vanity/
  config.zig      — Types: AddressType, MatchMode, Rule, VanityConfig, VanityResult
  validator.zig   — Pre-search pattern validation (Base58, Bech32, Hex charsets)
  worker.zig      — Per-thread worker (lock-free, incremental P += G)
  root.zig        — Public API: search(), searchSingle()
apps/
  vanity_cli.zig  — CLI application with flag parsing + JSON config
```

### Speed Optimization Strategy

1. **One full `k * G` per thread** — done once at startup with a random `k`
2. **Incremental addition** — each subsequent key is `P += G` (cheap EC point addition)
3. **Lock-free coordination** — atomic CAS to claim results, no mutex contention
4. **Zero allocations** — all buffers are stack-allocated
5. **PRNG seed** — each thread starts at a different random point in the keyspace

## Library Usage (Zig API)

```zig
const secp = @import("secp256k1");
const vanity = secp.vanity;

const rules = [_]vanity.Rule{
    .{ .pattern = "777", .mode = .starts_with },
    .{ .pattern = "btc", .mode = .contains },
};

const config = vanity.VanityConfig{
    .address_type = .btc_p2pkh,
    .num_threads = 8,
    .case_sensitivity = .insensitive,
    .rules = &rules,
};

const result = try vanity.search(config, null);

// result.getAddress()       -> "1777..."
// result.getPrivateKeyHex() -> "abcdef..."
```

## Security Warning

> **NEVER share your private keys.** The private keys generated by this tool give full control over the associated address. Store them securely and never expose them to untrusted parties.

## License

Part of the secp256k1-zig library. MIT License.

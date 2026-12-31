# Migrations

There was a near complete re-write of the entire repo between version 5.9.3 and 6.0.0. The repo version as of this document is v6.4.5. These instructions help you migrate to the new format.

**Don't want to migrate?** See [Not Migrating](#not-migrating) for how to stay on the older versions.

## How to migrate to v6.9.5

Nothing must be done to your data. The statements cache now keeps one file per account per block instead of one per transaction (#4194). Older statement files are never read: each one is removed the first time `chifra export --statements` meets its block, and `chifra export --decache` or `chifra monitors --decache` removes them all.

## How to migrate to v6.9.3

Nothing must be done to your data: transactions and slurp records cached by v6.9.2 or earlier are still read correctly.

The `hasToken` field is gone from transactions and from `chifra slurp` records (#4098). It looked only at the top-level call, so it missed most token activity, and nothing in TrueBlocks used it. If a script reads it:

- **JSON**: the `hasToken` key no longer appears.
- **Text and csv**: the `hasToken` column is gone from `chifra slurp` output, so the columns after it move one place left. Read columns by header name.
- **Go SDK**: `Transaction.HasToken` and `Slurp.HasToken` are removed, as is `types.IsTokenFunction`, and `hasToken` is no longer a sort field for transactions.

If you need the field, stay on v6.9.2 (see [Not Migrating](#not-migrating)).

## How to migrate to v6.9.0

Nothing must be done to your data: the cache is brought up to date on its own (see the v6.9.0 section of CHANGES.md). Only scripts and programs that use chifra may need changes.

### Text and csv output

New columns sit in the middle of the rows of four types. If a script reads columns by position, read them by header name instead, or move its positions:

- **blocks**: `blobGasUsed`, `excessBlobGas` follow `gasUsed`.
- **receipts**: `blobGasUsed`, `blobGasPrice` follow `gasUsed`.
- **transactions**: `blobGasPrice`, `blobGasUsed`, `blobGasCost` follow `gasCost`.
- **statements**: `withdrawalIn` follows `prefundIn`, `blobGasOut` follows `gasOut` (with `--ether`, `withdrawalInEth` and `blobGasOutEth` likewise).

JSON is unaffected for blocks before Dencun: the new fields appear only when they are not zero.

### Commands and options

| If your script uses | Change it to |
| --- | --- |
| `chifra status maps` | `chifra status reverse` |
| `--articulate` and counts on it caching | add `--cache` |
| `chifra chunks manifest --remote` to save the manifest | add `--rewrite` |
| `chifra abis --decache` unattended | answer its "are you sure?" question, or call it through the API, which does not ask |
| `chifra when --timestamps --truncate` unattended | answer its question; it is refused through the API |
| `chifra init` while khedra runs | stop khedra first |
| `chifra export --accounting` | `--statements` (`--accounting` still works, but is removed in the next release) |
| `chifra export --flow` or `--relevant` | remove them (they still work, but are removed in the next release) |

Some combinations of options for `chifra monitors`, `chifra names` and `chifra chunks` are now refused, with new error messages. `chifra export --assets` reports `isErc20` as false for ETH.

### Go SDK

- `StatusMaps` is now `StatusReverse`.
- The export options `Flow` and `Relevant` are removed.

## How to migrate to v6.4.5

### Update Import Paths and Dependencies

The repository structure has been completely reorganized with proper Go module versioning. You'll need to update all import paths and `go.mod` dependencies as follows:

#### 1. Chifra Core Application

**Old import path:**
```go
github.com/TrueBlocks/trueblocks-core/chifra
```

**New import path:**
```go
github.com/TrueBlocks/trueblocks-chifra/v6
```

Update this in all locations including:
- Go source file imports
- `go.mod` files
- Any scripts or configuration that reference the old path

#### 2. TrueBlocks SDK

**Old import path:**
```go
github.com/TrueBlocks/trueblocks-sdk/v5
```

**New import path:**
```go
github.com/TrueBlocks/trueblocks-sdk/v6
```

#### 3. Khedra Extension System

**Old import path:**
```go
github.com/TrueBlocks/trueblocks-khedra/v5
```

**New import path:**
```go
github.com/TrueBlocks/trueblocks-khedra/v6
```

### Development Tools Notice

The development tools (goMaker, testRunner, etc.) were internal-only tools and are now managed as separate repositories. We recommend using them at your own risk. **We do not provide migration paths for internal-use-only tools.**

### Migration Example

If you have a `go.mod` file that looks like this:
```go
module your-project

go 1.21

require (
    github.com/TrueBlocks/trueblocks-core/chifra v0.0.0
    github.com/TrueBlocks/trueblocks-sdk/v5 v5.9.3
)
```

Update it to:
```go
module your-project

go 1.21

require (
    github.com/TrueBlocks/trueblocks-chifra/v6 v6.4.5
    github.com/TrueBlocks/trueblocks-sdk/v6 v6.4.5
)
```

And then make sure to update the import paths in your `.go` files.

## Reason for this change

The radical modifications to the codebase between version 5.9.3 and 6.4.5 were driven by three fundamental issues that required breaking changes:

### 1. Repository Versioning and Management

Chifra was previously unversioned, which made proper management of the repositories nearly impossible, especially when used in the mini-dApps. We always knew that at some point we would have to make this radical a change. We tried to implement a lesser change initially, but it became impossible at a certain point, thus necessitating the major breaking changes.

### 2. Branch Structure Modernization

The 5.9.3 and earlier releases used `master` as the main branch. They now use `main` as most other modern repos do. This was a long-ago naming convention that we knew we would one day have to fix to align with modern Git practices. Rather than making incremental changes, we decided to break everything all at once and migrate to `main` as the default branch.

### 3. Idiomatic Go Development

This repo was originally born as a C++ project. The new format is much more idiomatic GoLang. Our hope is to spend much less time managing what was essentially borken. All our development tools (testRunner, goMaker, scripts) are now much easier to manage, and our CI/CD processes are significantly improved.

## Not Migrating

If you prefer not to migrate to the new v6.x.x format, you can continue using the older versions. However, **please note that continuing changes and bug fixes will not be back-ported to the older versions.**

To avoid migrating, stay with these versions:

- **TrueBlocks Core**: Use version `v5.9.3`
- **TrueBlocks SDK**: Use `github.com/TrueBlocks/trueblocks-sdk/v5`
- **TrueBlocks Khedra**: Use `github.com/TrueBlocks/trueblocks-khedra/v5`

### Example go.mod for non-migrating projects:

```go
module your-project

go 1.21

require (
    github.com/TrueBlocks/trueblocks-core/chifra v5.9.3
    github.com/TrueBlocks/trueblocks-sdk/v5 v5.9.3
    github.com/TrueBlocks/trueblocks-khedra/v5 v5.9.3
)
```

**Important:** By choosing not to migrate, you will miss out on:
- New features and improvements
- Security updates
- Bug fixes
- Performance optimizations
- Community support for newer versions


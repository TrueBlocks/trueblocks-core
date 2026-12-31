---
title: "Accounts"
description: "Access and cache transactional data"
lead: ""
draft: false
menu:
  data:
    parent: collections
weight: 11000
toc: true
---

<!-- markdownlint-disable MD012 MD034 -->
The primary tool of TrueBlocks is `chifra export`. This tool extracts, directly from the chain,
entire transactional histories for one or more addresses and presents that information for use
outside the blockchain. The results of this extraction is stored in a data structure called a
[Monitor](/data-model/accounts/#monitor).

Monitors collect together [Appearances](/data-model/accounts/#appearance) (`blknum.tx_id` pairs)
along with additional information such as [Reconciliations](/data-model/accounts/#reconciliation)
(18-decimal place accurate accounting for each asset transfer), [Names](/data-model/accounts/#names)
(associations of human-readable names with addresses), and [Abis](/data-model/accounts/#abis)
which track the "meaning" of each transaction through its [Functions](/data-model/accounts/#function)
and [Parameters](/data-model/accounts/#parameters).

Each data structure is created by one or more tools which are detailed below.

## Appearance

An appearance is a pointer (`blknum, tx_id` pair) into the blockchain indicating where a
particular address appears. This includes obvious locations such as `to` or `from` as well
as esoteric locations such as deep inside a tenth-level trace or as the miner of an uncle block.
The primary goal of TrueBlocks is to identify every appearance for any address on the chain.

The TrueBlocks [index of appearances](/data-model/the-index/) (created by [chifra scrape](/chifra/admin/#chifra-scrape))
makes the production of such a list possible. Appearances are stored in [Monitors](/data-model/accounts/#monitor).

The following commands produce and manage Appearances:

- [chifra list](/chifra/accounts/#chifra-list)
- [chifra export](/chifra/accounts/#chifra-export)
- [chifra blocks](/chifra/chaindata/#chifra-blocks)
- [chifra chunks](/chifra/admin/#chifra-chunks)
- [chifra slurp](/chifra/other/#chifra-slurp)
- [chifra transactions](/chifra/chaindata/#chifra-transactions)

Appearances consist of the following fields:

| Field            | Description                                             | Type      |
| ---------------- | ------------------------------------------------------- | --------- |
| address          | the address of the appearance                           | address   |
| blockNumber      | the number of the block                                 | uint32    |
| transactionIndex | the index of the transaction in the block               | uint32    |
| traceIndex       | the zero-based index of the trace in the transaction    | uint32    |
| reason           | the location in the data where the appearance was found | string    |
| timestamp        | the timestamp for this appearance                       | timestamp |
| date             | the timestamp as a date (calculated)                    | datetime  |

## Monitor

A Monitor is a list of [Appearances](/data-model/accounts/#appearance) associated with a given
address along with various details about those appearances. A monitor is created when a user
expresses interest in an address by calling either [chifra list](/chifra/accounts/#chifra-list)
or [chifra export](/chifra/accounts/#chifra-export) tool (or querying thier associated APIs).

Once created, a monitor may be periodically *freshened* by calling either `chifra list` or `chifra
export`, however, it is also possible to freshen a monitor continually with
[chifra scrape --monitors](/chifra/admin/#chifra-scrape). This tool watches the front of the
chain and repeatedly calls `chifra list`.

The following commands produce and manage Monitors:

- [chifra monitors](/chifra/accounts/#chifra-monitors)
- [chifra list](/chifra/accounts/#chifra-list)
- [chifra export](/chifra/accounts/#chifra-export)
- [chifra slurp](/chifra/other/#chifra-slurp)

Monitors consist of the following fields:

| Field       | Description                                                   | Type    |
| ----------- | ------------------------------------------------------------- | ------- |
| address     | the address of this monitor                                   | address |
| name        | the name of this monitor (if any)                             | string  |
| nRecords    | the number of appearances for this monitor                    | int64   |
| fileSize    | the size of this monitor on disc                              | int64   |
| lastScanned | the last scanned block number                                 | uint32  |
| isEmpty     | `true` if the monitor has no appearances, `false` otherwise   | bool    |
| isStaged    | `true` if the monitor file in on the stage, `false` otherwise | bool    |
| deleted     | `true` if this monitor has been deleted, `false` otherwise    | bool    |

## Name

TrueBlocks allows you to associate a human-readable name with an address. This feature goes a long
way towards making the blockchain data one extracts with a [Monitor](/data-model/accounts/#monitor)
much more readable.

Unlike the blockchain data itself, which is globally available and impossible to censor, the
association of names with addresses is not on chain (excepting ENS, which, while fine, is incomplete).
TrueBlocks allows you to name addresses of interest to you and either share those names (through
an on-chain mechanism) or keep them private if you so desire.

Over the years, we've paid careful attention to the 'airwaves' and have collected together a
'starter-set' of named addresses which is available through the [chifra names](/chifra/accounts/#chifra-names)
command line. For example, every time people say "Show me your address, and we will airdrop some
tokens" on Twitter, we copy and paste all those addresses. We figure if you're going to DOX
yourselves, we might as well take advantage of it. Sorry...not sorry.

The following commands produce and manage Names:

- [chifra names](/chifra/accounts/#chifra-names)

Names consist of the following fields:

| Field      | Description                                                                                           | Type    |
| ---------- | ----------------------------------------------------------------------------------------------------- | ------- |
| tags       | colon separated list of tags                                                                          | string  |
| address    | the address associated with this name                                                                 | address |
| name       | the name associated with this address (retrieved from on-chain data if available)                     | string  |
| symbol     | the symbol for this address (retrieved from on-chain data if available)                               | string  |
| source     | user supplied source of where this name was found (or on-chain if name is on-chain)                   | string  |
| decimals   | number of decimals retrieved from an ERC20 smart contract, defaults to 18                             | uint64  |
| deleted    | `true` if deleted, `false` otherwise                                                                  | bool    |
| isCustom   | `true` if the address is a custom address, `false` otherwise                                          | bool    |
| isPrefund  | `true` if the address was one of the prefund addresses, `false` otherwise                             | bool    |
| isContract | `true` if the address is a smart contract, `false` otherwise                                          | bool    |
| isErc20    | `true` if the address is an ERC20, `false` otherwise                                                  | bool    |
| isErc721   | `true` if the address is an ERC720, `false` otherwise                                                 | bool    |
| notes      | facts about the address, such as its history (for example self-destructed, 7702), separated by commas | string  |

## Bounds

The Bounds data model displays information about a given address including how many times it's appeared on the chain and when the first and most recent blocks, timestamps, and dates are.

The following commands produce and manage Bounds:

- [chifra list](/chifra/accounts/#chifra-list)

Bounds consist of the following fields:

| Field      | Description                                                                  | Type                                           |
| ---------- | ---------------------------------------------------------------------------- | ---------------------------------------------- |
| count      | the number of appearances for this address                                   | uint64                                         |
| firstApp   | the block number and transaction id of the first appearance of this address  | [Appearance](/data-model/accounts/#appearance) |
| firstTs    | the timestamp of the first appearance of this address                        | timestamp                                      |
| firstDate  | the first appearance timestamp as a date (calculated)                        | datetime                                       |
| latestApp  | the block number and transaction id of the latest appearance of this address | [Appearance](/data-model/accounts/#appearance) |
| latestTs   | the timestamp of the latest appearance of this address                       | timestamp                                      |
| latestDate | the latest appearance timestamp as a date (calculated)                       | datetime                                       |

## Statement

When exported with the `--accounting` option from `chifra export`, each transaction will have field
called `statements`. Statements are an array for reconciliations. All such exported transactions
will have at least one reconciliation (for ETH), however, many will have additional reconciliations
for other assets (such as ERC20 and ERC721 tokens).

Because DeFi is essentially swaps and trades around ERC20s, and because and 'programmable money'
allows for unlimited actions to happen under a single transaction, many times a transaction has
four or five reconciliations.

Reconciliations are relative to an `accountedFor` address. For this reason, the same transaction
will probably have different reconciliations depending on the `accountedFor` address. Consider a
simple transfer of ETH from one address to another. Obviously, the sender's and the recipient's
reconciliations will differ (in opposite proportion to each other). The `accountedFor` address
is always present as the `asset` in the first reconciliation of the statements array.

The following commands produce and manage Statements:

- [chifra export](/chifra/accounts/#chifra-export)

Statements consist of the following fields:

| Field               | Description                                                                                                                           | Type      |
| ------------------- | ------------------------------------------------------------------------------------------------------------------------------------- | --------- |
| blockNumber         | the number of the block                                                                                                               | blknum    |
| transactionIndex    | the zero-indexed position of the transaction in the block                                                                             | txnum     |
| logIndex            | the zero-indexed position the log in the block, if applicable                                                                         | lognum    |
| transactionHash     | the hash of the transaction that triggered this reconciliation                                                                        | hash      |
| timestamp           | the Unix timestamp of the object                                                                                                      | timestamp |
| date                | the timestamp as a date (calculated)                                                                                                  | datetime  |
| asset               | 0xeeee...eeee for ETH reconciliations, the token address otherwise                                                                    | address   |
| symbol              | either ETH, WEI, or the symbol of the asset being reconciled as extracted from the chain                                              | string    |
| decimals            | the value of `decimals` from an ERC20 contract or, if ETH or WEI, then 18                                                             | value     |
| spotPrice           | the on-chain price in USD (or if a token in ETH, or zero) at the time of the transaction                                              | float     |
| priceSource         | the on-chain source from which the spot price was taken                                                                               | string    |
| accountedFor        | the address being accounted for in this reconciliation                                                                                | address   |
| sender              | the initiator of the transfer (the sender)                                                                                            | address   |
| recipient           | the receiver of the transfer (the recipient)                                                                                          | address   |
| begBal              | the on-chain or running beginning balance prior to the transaction (see notes about intra-block reconciliations)                      | int256    |
| amountNet           | totalIn - totalOut (calculated)                                                                                                       | int256    |
| endBal              | the on-chain or running balance after the transaction (see notes about intra-block reconciliations)                                   | int256    |
| reconciled          | true if `endBal === endBalCalc` and `begBal === prevBal`. `false` otherwise. (calculated)                                             | bool      |
| totalIn             | the sum of the following `In` fields (calculated)                                                                                     | int256    |
| amountIn            | the top-level value of the incoming transfer for the accountedFor address                                                             | int256    |
| internalIn          | the internal value of the incoming transfer for the accountedFor address                                                              | int256    |
| selfDestructIn      | the incoming value of a self-destruct if recipient is the accountedFor address                                                        | int256    |
| minerBaseRewardIn   | the base fee reward if the miner is the accountedFor address                                                                          | int256    |
| minerNephewRewardIn | the nephew reward if the miner is the accountedFor address                                                                            | int256    |
| minerTxFeeIn        | the transaction fee reward if the miner is the accountedFor address                                                                   | int256    |
| minerUncleRewardIn  | the uncle reward if the miner who won the uncle block is the accountedFor address                                                     | int256    |
| correctBegBalIn     | for unreconciled transfers, increase in beginning balance need to match previous balance                                              | int256    |
| correctAmountIn     | for unreconciled transfers, increase in the amount of a transfer                                                                      | int256    |
| correctEndBalIn     | for unreconciled transfers, increase in ending balance need to match running balance or block balance                                 | int256    |
| prefundIn           | at block zero (0) only, the amount of genesis income for the accountedFor address                                                     | int256    |
| withdrawalIn        | the amount of staking withdrawals (post Shanghai) received by the accountedFor address in this block                                  | int256    |
| totalOut            | the sum of the following `Out` fields (calculated)                                                                                    | int256    |
| amountOut           | the amount (in units of the asset) of regular outflow during this transaction                                                         | int256    |
| internalOut         | the value of any internal value transfers out of the accountedFor account                                                             | int256    |
| correctBegBalOut    | for unreconciled transfers, decrease in beginning balance need to match previous balance                                              | int256    |
| correctAmountOut    | for unreconciled transfers, decrease in the amount of a transfer                                                                      | int256    |
| correctEndBalOut    | for unreconciled transfers, decrease in ending balance need to match running balance or block balance                                 | int256    |
| selfDestructOut     | the value of the self-destructed value out if the accountedFor address was self-destructed                                            | int256    |
| gasOut              | if the transaction's original sender is the accountedFor address, the amount of gas expended                                          | int256    |
| blobGasOut          | if the transaction's original sender is the accountedFor address, the amount spent on blob gas (post Dencun)                          | int256    |
| nullTransfer        | the amount of a transfer the token announced that moved no balance (spam or a fake airdrop); not part of totalIn or totalOut          | int256    |
| prevBal             | the account balance for the given asset for the previous reconciliation (calculated)                                                  | int256    |
| begBalDiff          | difference between expected beginning balance and balance at last reconciliation, if non-zero, the reconciliation failed (calculated) | int256    |
| endBalDiff          | endBalCalc - endBal, if non-zero, the reconciliation failed (calculated)                                                              | int256    |
| endBalCalc          | begBal + amountNet (calculated)                                                                                                       | int256    |
| correctingReasons   | for unreconciled transfers, the reasons for the correcting entries, if any                                                            | string    |

## Transfer

The Transfer type is used by the Reconcilation type to represent any transfer of an asset from one account to another.

The following commands produce and manage Transfers:

- [chifra export](/chifra/accounts/#chifra-export)

Transfers consist of the following fields:

| Field               | Description                                                                                            | Type                                              |
| ------------------- | ------------------------------------------------------------------------------------------------------ | ------------------------------------------------- |
| blockNumber         | the number of the block                                                                                | blknum                                            |
| transactionIndex    | the zero-indexed position of the transaction in the block                                              | txnum                                             |
| logIndex            | the zero-indexed position the log in the block, if applicable                                          | lognum                                            |
| holder              | the address of the holder of the asset                                                                 | address                                           |
| asset               | 0xeeee...eeee for ETH transfers, the token address otherwise                                           | address                                           |
| decimals            | the number of decimal places in the asset units                                                        | uint64                                            |
| sender              | the initiator of the transfer (the sender)                                                             | address                                           |
| recipient           | the receiver of the transfer (the recipient)                                                           | address                                           |
| amountIn            | the top-level value of the incoming transfer for the holder address                                    | int256                                            |
| internalIn          | the internal value of the incoming transfer for the holder address                                     | int256                                            |
| minerBaseRewardIn   | the base fee reward if the miner is the holder address                                                 | int256                                            |
| minerNephewRewardIn | the nephew reward if the miner is the holder address                                                   | int256                                            |
| minerTxFeeIn        | the transaction fee reward if the miner is the holder address                                          | int256                                            |
| minerUncleRewardIn  | the uncle reward if the miner who won the uncle block is the holder address                            | int256                                            |
| prefundIn           | at block zero (0) only, the amount of genesis income for the holder address                            | int256                                            |
| withdrawalIn        | the amount of staking withdrawals (post Shanghai) received by the holder address in this block         | int256                                            |
| selfDestructIn      | the incoming value of a self-destruct if recipient is the holder address                               | int256                                            |
| amountOut           | the amount (in units of the asset) of regular outflow during this transaction                          | int256                                            |
| internalOut         | the value of any internal value transfers out of the holder account                                    | int256                                            |
| gasOut              | if the transaction's original sender is the holder address, the amount of gas expended                 | int256                                            |
| blobGasOut          | if the transaction's original sender is the holder address, the amount spent on blob gas (post Dencun) | int256                                            |
| selfDestructOut     | the outgoing value of a self-destruct if sender is the holder address                                  | int256                                            |
| transaction         | the transaction that triggered the transfer (calculated)                                               | [Transaction](/data-model/chaindata/#transaction) |
| log                 | if a token transfer, the log that triggered the transfer (calculated)                                  | [Log](/data-model/chaindata/#log)                 |

## Approval

An Approval represents an ERC-20 token spending permission granted by a token owner to a spender address. This data structure captures the essential elements of the `approve()` function call, including the token contract address, the owner granting permission, the spender receiving permission, and the approved amount.

Approvals are fundamental to ERC-20 token interactions, enabling decentralized exchanges, automated market makers, and other DeFi protocols to spend tokens on behalf of users. By tracking these permissions, users can monitor and analyze token spending authorizations across their addresses.

The following commands produce and manage Approvals:

- [chifra tokens](/chifra/chainstate/#chifra-tokens)

Approvals consist of the following fields:

| Field        | Description                                            | Type      |
| ------------ | ------------------------------------------------------ | --------- |
| allowance    | the amount of tokens approved for spending             | wei       |
| blockNumber  | the current block number when the report was generated | blknum    |
| timestamp    | the current timestamp when the report was generated    | timestamp |
| date         | the timestamp as a date (calculated)                   | datetime  |
| owner        | the address of the owner of the token (the approver)   | address   |
| spender      | the address being granted approval to spend tokens     | address   |
| token        | the address of the ERC-20 token being approved         | address   |
| lastAppBlock | the block number of the last approval event            | blknum    |
| lastAppTs    | the timestamp of the last approval event               | timestamp |
| lastAppTxID  | the transaction index of the last approval event       | txnum     |
| lastAppLogID | the log index of the last approval event               | lognum    |

## AppearanceTable

The `appearanceTable` data model carries an address and all appearances for that address found in any given chunk.

The following commands produce and manage AppearanceTables:

- [chifra chunks](/chifra/admin/#chifra-chunks)

AppearanceTables consist of the following fields:

| Field         | Description                              | Type        |
| ------------- | ---------------------------------------- | ----------- |
| AddressRecord | the address record for these appearances | AddrRecord  |
| Appearances   | all the appearances for this address     | AppRecord[] |

## NeighborCount

Shows, for each address that appears in the same transactions as the export address, how many times it appears. With `--verbose`, the counts are split by role: how the neighbor took part in those transactions (for example `from`, `to`, or `log_0_generator`).

The following commands produce and manage NeighborCounts:

- [chifra export](/chifra/accounts/#chifra-export)

NeighborCounts consist of the following fields:

| Field      | Description                                                                             | Type    |
| ---------- | --------------------------------------------------------------------------------------- | ------- |
| role       | how the neighbor took part in the transactions (with --verbose only)                    | string  |
| address    | the address of the neighbor                                                             | address |
| count      | the number of times the neighbor appears with the export address (in this role, if any) | uint64  |
| neighborOf | with several export addresses, the export address whose neighbors are counted           | address |

## Neighbor

A neighbor is an address that appears in the same transaction as the export address. With `--verbose`, each row also shows the transaction's timestamp and how the neighbor took part in it (for example `from`, `to`, or `log_0_generator`).

The following commands produce and manage Neighbors:

- [chifra export](/chifra/accounts/#chifra-export)

Neighbors consist of the following fields:

| Field            | Description                                                                   | Type      |
| ---------------- | ----------------------------------------------------------------------------- | --------- |
| address          | the address of the neighbor                                                   | address   |
| blockNumber      | the number of the block                                                       | uint32    |
| transactionIndex | the index of the transaction in the block                                     | uint32    |
| traceIndex       | always empty: neighbors are found per transaction, not per trace              | uint32    |
| reason           | how the neighbor took part in the transaction (with --verbose only)           | string    |
| timestamp        | the timestamp of the transaction (with --verbose only)                        | timestamp |
| date             | the timestamp as a date (with --verbose only) (calculated)                    | datetime  |
| neighborOf       | with several export addresses, the export address this neighbor appeared with | address   |

## Base types

This documentation mentions the following basic data types.

| Type      | Description                            | Notes          |
| --------- | -------------------------------------- | -------------- |
| address   | an '0x'-prefixed 20-byte hex string    | lowercase      |
| blknum    | an alias for a uint64                  |                |
| bool      | either `true`, `false`, `1`, or `0`    |                |
| datetime  | a JSON formatted date                  | as a string    |
| hash      | an '0x'-prefixed 32-byte hex string    | lowercase      |
| int256    | a signed big number                    | as a string    |
| int64     | a 64-bit signed integer                |                |
| lognum    | an alias for a uint64                  |                |
| string    | a normal character string              |                |
| timestamp | a 64-bit unsigned integer              | Unix timestamp |
| txnum     | an alias for a uint64                  |                |
| uint32    | a 32-bit unsigned integer              |                |
| uint64    | a 64-bit unsigned integer              |                |
| value     | an alias for a 64-bit unsigned integer |                |
| wei       | an unsigned big number                 | as a string    |

*Copyright (c) 2024, TrueBlocks, LLC. All rights reserved. Generated with goMaker.*

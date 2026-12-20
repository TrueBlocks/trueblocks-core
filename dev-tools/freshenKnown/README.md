# freshenKnown

Rebuilds the tool-made part of the known ABI set in `src/other/install/abis/`. Meant to be rerun every year or two.

## 1. Collect a sample

On a machine with a mainnet archive node and chifra, inside tmux:

```
./sample.sh <head-block> [out-folder]
```

It reads the logs and calls of about 23,500 blocks: every 2,000th block of history, plus every 400th block of the last two years, so recent use counts for more. It takes hours and writes about 5 GB (`logs.tsv`, `traces.tsv`). It can be stopped and restarted. Copy the out-folder to the machine where you run step 2. Keep the sample out of git.

## 2. Rebuild the known files

```
cd dev-tools/freshenKnown
GOWORK=off go run . <sample-folder>
```

It rewrites two folders and touches nothing else:

- `known-020/`: the full ABI of every contract in `history.csv`. Edit that list to add or drop contracts.
- `known-025/freshened.json`: the functions and events in the sample that the rest of the set lacks, each taken from a verified contract that uses it. For each kind it takes the 500 most used, then up to 100 more of those used by the most contracts. The first list names the most activity; the second catches standards used a little on each of many contracts, such as smart wallets, which rank low by use. Ranking by contracts alone would miss the busiest single contracts (Uniswap V4 keeps every pool in one).

For each missing function or event it tries the contracts that use it most, up to 10, and keeps the first verified one. Items found on no verified contract (mostly bots) are left out.

ABIs come from Sourcify; a history contract Sourcify lacks is fetched from Etherscan with chifra's configured key. Every answer is kept in `<sample-folder>/sourcify/`, so a rerun asks only about contracts it has not seen.

Review the diff before committing. Expect the articulation gold files to change.

## 3. Rebuild the guesses

```
cd dev-tools/freshenKnown
GOWORK=off go run . guesses <sample-folder>
```

Run it after step 2. It reads the sample, the known files and the ABIs step 2 already fetched; it asks no service. It writes `guesses/guesses.tsv` and touches nothing else.

A guess is a bare signature (a name and input types, no parameter names) for a four-byte or event topic the sample saw and the known set does not cover. It crosses every name it has (the repo's name lists, the known set, the fetched ABIs) with every type list the known set uses, and keeps a signature only if:

- its hash is a code the sample saw and the known set lacks, and
- it fits the data seen for that code: a call's input (its most common length) or one of the shapes the sample saw for an event (indexed topics and data length).

Each line is the kind, the code, the signature and how many times the sample saw the code. A code can have more than one line. chifra builds `guesses.bin` from it in the ABI cache and uses a guess only when nothing else decodes a record, and only when exactly one guess fits the record exactly. Such a record is marked `"source": "guess"`.

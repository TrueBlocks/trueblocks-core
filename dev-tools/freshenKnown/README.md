# freshenKnown

Rebuilds the tool-made part of the known ABI set in `src/other/install/abis/`. Meant to be rerun every year or two.

## 1. Collect a sample

On a machine with a mainnet archive node and chifra, inside tmux, collect a monthly sample: one folder per month (`2015-07`, `2015-08`, ...), each with `traces.tsv` and `logs.tsv`, sampled until the month stops turning up new codes (#4147). Copy the sample folder to the machine where you run step 2. Keep the sample out of git.

The older `sample.sh` (every 2,000th block of history, plus every 400th of the last two years, in one folder) still works: a folder with `traces.tsv` directly in it is read as a single month.

## 2. Rebuild the known files

```
cd dev-tools/freshenKnown
GOWORK=off go run . <sample-folder>
```

It rewrites two folders and touches nothing else:

- `known-020/`: the full ABI of every contract in `history.csv`. Edit that list to add or drop contracts.
- `known-025/freshened.json`: the functions and events in the sample that the rest of the set lacks, each taken from a verified contract that uses it. Codes are ranked with an equal vote per month: a code's score is its share of each month's calls (or events), averaged over the months, so a code that floods a few months cannot outrank one used steadily for years (#4148). It asks about the top 5,000 missing codes of each kind and adds every one it can name, since a definition costs little in `known.bin`; then up to 100 more of those used by the most contracts, which catches standards used a little on each of many contracts, such as smart wallets.

For each missing function or event it tries the contracts that use it most, up to 3, and keeps the first verified one. It asks Sourcify at most once a second. If none of them is verified (mostly bots), it takes the same definition from any other verified contract already fetched, as long as it fits the data the sample saw: an event must have the same number of indexed inputs, and a function must fit the input length seen most for its code. Items found nowhere are left out.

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

## 4. Contract names

```
cd dev-tools/freshenKnown
GOWORK=off go run . names <sample-folder>
```

Step 2 writes this file at its end too; the command rebuilds it alone. It reads only the cached answers and asks no service. It writes `names/names.tsv` and touches nothing else, the names database included (#4113).

Sourcify (`fields=compilation`) and Etherscan (`getsourcecode`) return a verified contract's source-code name in the same answer as its ABI, so the names cost no extra requests. Answers cached before #4113 carry no name: only contracts fetched since then appear.

Each line gives the address, the source-code name, where it came from, how many contracts in the file share that name, whether the contract is a proxy and, if so, its implementation's name, and the tags and name `names.tab` has today. A name shared by many contracts (`GnosisSafeProxy`, `TransparentUpgradeableProxy`) names the plumbing, not the contract. Review the file and add to `names.tab` by hand: never replace a name someone entered, and record the source (Sourcify or Etherscan).

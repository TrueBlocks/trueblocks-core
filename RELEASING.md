# Making a release

A release is two commands and two reviews. Run `scripts/release.sh prepare`, which writes the release's section in `CHANGES.md` and opens it for you to review; test; then run `scripts/release.sh publish`. The scripts do everything else in every repo: the root and its six submodules (chifra, sdk, khedra, examples, dev-tools/testRunner, dev-tools/goMaker).

Every repo works on `develop`. `main` is the stable branch for users, and only `publish` moves it.

## 1. Before you start

- **Pick the version** `X.Y.Z`. A change to a cache file format needs a new version: `LibraryVersion` is stamped into every cache file, and that is how old caches are recognized.
- **Pick the release name and short name.** Names are Pennsylvania counties, used in alphabetical order. The list is [trueblocks-manage #85](https://github.com/TrueBlocks/trueblocks-manage/issues/85): take the first one not crossed off, and cross it off. The short name is a few words that say what the release is about. Together they make the title, for example `Luzerne - Faster Decoding`.
- **Consider a newer Go.** Every place that sets the Go version carries the words `Go Version`:

  ```shell
  grep -rn "Go Version" -I . | grep -v node_modules
  ```

- **Close what you can** of the open bugs, and look over the TODO comments.
- **Get every repo onto `develop`, clean and pulled.** `scripts/pull-all.sh` pulls them all.

## 2. Prepare

```shell
scripts/release.sh prepare X.Y.Z --dry-run    # shows what it would do
scripts/release.sh prepare X.Y.Z
```

It checks before it changes anything: the tools it needs (`git`, `gh` logged in, `claude`, `make`, `go`), that `X.Y.Z` is newer than the last tag, that every repo is on `develop`, clean, in step with GitHub, and has no `vX.Y.Z` tag yet, and that [scripts/clearvulns.sh](scripts/clearvulns.sh) finds no known vulnerability that blocks a release (any in a Go module, high or critical ones in npm, and every `go.mod` on the same `go` line as chifra's).

Then it:

1. writes the `## vX.Y.Z` section of `CHANGES.md` if there is none. `claude -p` follows [scripts/release-changes-prompt.md](scripts/release-changes-prompt.md): it reads every commit since the last tag in every repo, the issues closed since then, and the data model, option and cache changes, and writes the section straight into `CHANGES.md` (and an entry in `MIGRATIONS.md` if anything must be done by hand). Its open questions go to `ai/changes-vX.Y.Z-questions.md`, which is not committed. It never changes older sections, and writes nothing if it finds a section for an untagged version. `prepare` then opens `CHANGES.md` and the questions file side by side (and `MIGRATIONS.md`, if it changed) and waits while you review and edit it; the release notes below are made from what you leave. A section already there is kept, and opened for review the same way. To change what the section says, change the prompt;
2. writes `X.Y.Z` to `VERSION`, the only version number edited by hand;
3. runs `make -j 12 && make generate && make generate && make -j 12 && make generate` in `build/` (this exact order builds everything properly), which carry the version into the other files (table below), and checks that they all agree;
4. writes the GitHub release notes to `docs/releases/vX.Y.Z.md`: a short summary of the `CHANGES.md` section made by `claude -p`, a link to the full section, and thanks to everyone whose pull request was merged since the last tag (bots and the person releasing are left out). It then opens the notes and waits while you review and edit them; they are published word for word. The link to CHANGES.md points at the new tag, so it works only after `publish`. A notes file already there is kept, and opened for review the same way;
5. shows every changed file, asks once, then commits and pushes each changed submodule, then the root.

| File | How it follows `VERSION` |
| --- | --- |
| `chifra/pkg/version/string.go` (`LibraryVersion`) | `make generate` |
| `docs/content/api/openapi.yaml` | `make generate` |
| `sdk/typescript/package.json` | `make generate` |
| `dev-tools/goMaker/VERSION` | `make` |
| the `go.mod` files' requirements on chifra and the sdk | `publish` |

## 3. Review and test

- **Run the tests** in `build/`: `make test-all`. Review the gold-file differences (the version shows up in a few), copy working to gold only after reviewing, then commit and push.

## 4. Publish

```shell
scripts/release.sh publish X.Y.Z "Release Name - Short Name" --dry-run
scripts/release.sh publish X.Y.Z "Release Name - Short Name"
```

It checks before it changes anything: every version file says `X.Y.Z`; the notes file exists and is committed; every repo is on `develop`, clean and in step with GitHub; no repo's `main` has commits that its `develop` lacks; no stray `vX.Y.Z` tag exists. It prints the plan and asks whether the tests passed, then whether to publish.

Then, in this order: chifra, sdk, khedra, examples, testRunner, goMaker, and the root last. For each repo it:

1. points every `go.mod` at the tags made earlier in this run (the sdk at chifra's, khedra at both, and so on), so every tagged repo asks for the matching release of the others;
2. builds every Go module on its own, without `go.work`; a repo that does not build is never tagged;
3. commits on `develop` and pushes;
4. moves `main` forward to `develop`. Git refuses anything but a forward move, and nothing is ever forced;
5. tags `main` with `vX.Y.Z`, an annotated tag whose message is the title, and pushes the tag.

For the root, step 1 points its own go.mod files (such as `dev-tools/freshenKnown`) at the new tags and records the new submodule commits. Pushing the root's tag starts the GitHub release.

**If it stops**, it says which repo it stopped at and why. Fix the problem and run the same command again: repos already tagged are skipped, and anything left half done (a commit not pushed, a tag not pushed) is finished.

## 5. Check the release

- `publish` opens the GitHub run that builds the release, waits for it, and then opens the release page (Ctrl-C only stops the waiting). If it cannot find the run, it opens the list of release runs instead. The run uses GoReleaser, which builds chifra for Linux, macOS and Windows on amd64 and arm64.
- On the [releases page](https://github.com/TrueBlocks/trueblocks-core/releases), check the title (`vX.Y.Z - Release Name - Short Name`), the notes (from `docs/releases/vX.Y.Z.md`) and the six downloads, each holding a `chifra` program.
- Optional: publish the TypeScript SDK to npm with `cd sdk && make publish`. Decide first; it is public and not easily undone.

## What goes wrong, and what to do

| Message | What to do |
| --- | --- |
| `known vulnerabilities block the release` | Run `scripts/clearvulns.sh` to see them, `scripts/clearvulns.sh --fix` to upgrade every Go module and clear them, then `make test-all`, commit and push, and run `prepare` again. GitHub's own alerts follow `main`, so they clear only after `publish`. |
| `... is on 'main', not 'develop'` | `git checkout develop` in that repo |
| `... has uncommitted or untracked files` | commit, or set aside, what is there |
| `... is not in step with origin/develop` | pull (or push) that repo |
| `claude did not write a '## vX.Y.Z' section` | read `ai/changes-vX.Y.Z-questions.md` for why (usually a section for an untagged version); fix that, run `prepare` again |
| `... main has commits that develop lacks` | merge `main` into `develop`, push, test again |
| `... has a vX.Y.Z tag ... not at its develop` | a tag with this version already exists elsewhere; look before doing anything |
| `... does not build on its own` | fix the build; the `go.mod` changes are left uncommitted to look at |
| `could not push ...` | fix the cause and run `publish` again |

## Rules

- **Never move or delete a pushed tag.** Go's module proxy records every tag the first time anyone asks for it and keeps that copy forever. A moved tag leaves GitHub and the proxy disagreeing, and anyone fetching from GitHub gets a checksum error. To fix a bad release, make a new one.
- **The tag must match `VERSION`.** Both scripts check this.
- **Nothing is forced.** If a script cannot move a branch forward or finds an unexpected tag, it stops.

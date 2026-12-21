# Making a release

A release is two commands and two reviews. Run `scripts/release.sh prepare`, which writes the release's section in `CHANGES.md` and opens it for you to review; test; then run `scripts/release.sh publish`. The scripts do everything else in every repo: the root and its six submodules (chifra, sdk, khedra, examples, dev-tools/testRunner, dev-tools/goMaker).

Every repo works on `develop`. `main` is the stable branch for users, and only `publish` moves it.

**Full release or tag only.** A version that raises the first or second number (`6.10.0`, `7.0.0`) is a **full release**: it gets a `CHANGES.md` section, release notes and a GitHub release with downloads. It must end in `.0`; `prepare` refuses `6.10.1` straight after `6.9.x`. A version that raises only the last number (`6.9.1`) is **tag only**: every repo is tagged and `main` moves forward, but there is no `CHANGES.md` section, no notes and no GitHub release. The next full release covers it: its section, notes and thanks start from the last full release, not the last tag. In that section, each change that first shipped in a tag-only release ends with a space and its version after the last period, as in `Fixes the retry loop in chifra blocks (#1234). (v6.9.1).`; the release notes leave these markers out. [.github/workflows/release.yml](.github/workflows/release.yml) runs only on `vX.Y.0` tags, to match.

## 1. Before you start

- **Pick the version** `X.Y.Z`. A change to a cache file format needs a new version: `LibraryVersion` is stamped into every cache file, and that is how old caches are recognized.
- **For a full release, pick the release name and short name.** Names are Pennsylvania counties, used in alphabetical order. The list is [trueblocks-manage #85](https://github.com/TrueBlocks/trueblocks-manage/issues/85): take the first one not crossed off, and cross it off. The short name is a few words that say what the release is about. Together they make the title, for example `Luzerne - Faster Decoding`.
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

It checks before it changes anything: the tools it needs (`git`, `gh` logged in, `claude`, `make`, `go`), that `X.Y.Z` is newer than the last tag, that every repo is on `develop`, clean, in step with GitHub, and has no `vX.Y.Z` tag yet, and that [scripts/clearvulns.sh](scripts/clearvulns.sh) finds no known vulnerability in a Go module, and that every `go.mod` is on the same `go` line as chifra's.

Then it:

1. for a full release, writes the `## vX.Y.Z` section of `CHANGES.md` if there is none. `claude -p` follows [scripts/release-changes-prompt.md](scripts/release-changes-prompt.md): it reads every commit since the last full release in every repo, the issues closed since then, and the data model, option and cache changes, and writes the section straight into `CHANGES.md` (and an entry in `MIGRATIONS.md` if anything must be done by hand). Its open questions go to `ai/changes-vX.Y.Z-questions.md`, which is not committed. It never changes older sections, and writes nothing if it finds a section for an untagged version. `prepare` then opens `CHANGES.md` and the questions file side by side (and `MIGRATIONS.md`, if it changed) and waits while you review and edit it; the release notes below are made from what you leave. A section already there is kept, and opened for review the same way. To change what the section says, change the prompt;
2. writes `X.Y.Z` to `VERSION`, the only version number edited by hand, and puts the new version in place of the old one in the gold files that print it (only `tools/ethNames/ethNames_show_version.txt` today). This is the one gold change made without copying working to gold by hand; it changes only that text, and you see the file before the commit;
3. runs `make -j 12 && make generate && make generate && make -j 12 && make generate` in `build/` (this exact order builds everything properly), which carry the version into the other files (table below), and checks that they all agree;
4. for a full release, writes the GitHub release notes to `docs/releases/vX.Y.Z.md`: a short summary of the `CHANGES.md` section made by `claude -p`, a link to the full section, and thanks to everyone whose pull request was merged since the last full release (bots and the person releasing are left out). It then opens the notes and waits while you review and edit them; they are published word for word. The link to CHANGES.md points at the new tag, so it works only after `publish`. A notes file already there is kept, and opened for review the same way;
5. shows every changed file, asks once, then commits and pushes each changed submodule, then the root.

| File | How it follows `VERSION` |
| --- | --- |
| `chifra/pkg/version/string.go` (`LibraryVersion`) | `make generate` |
| `docs/content/api/openapi.yaml` | `make generate` |
| `dev-tools/goMaker/VERSION` | `make` |
| the `go.mod` files' requirements on chifra and the sdk | `publish` |

## 3. Review and test

- **Run the tests** in `build/`: `make test-all`. `prepare` already put the new version in gold, so a version change alone leaves no differences. Review any others, copy working to gold only after reviewing, then commit and push.

## 4. Publish

```shell
scripts/release.sh publish X.Y.Z "Release Name - Short Name" --dry-run
scripts/release.sh publish X.Y.Z "Release Name - Short Name"
scripts/release.sh publish X.Y.Z               # tag only: no name needed
```

It checks before it changes anything: every version file says `X.Y.Z`; for a full release, the notes file exists and is committed; every repo is on `develop`, clean and in step with GitHub; no repo's `main` has commits that its `develop` lacks; no stray `vX.Y.Z` tag exists. It prints the plan and asks whether the tests passed, then whether to publish.

Then, in this order: chifra, sdk, khedra, examples, testRunner, goMaker, and the root last. For each repo it:

1. points every `go.mod` at the tags made earlier in this run (the sdk at chifra's, khedra at both, and so on), so every tagged repo asks for the matching release of the others;
2. builds every Go module on its own, without `go.work`; a repo that does not build is never tagged;
3. commits on `develop` and pushes;
4. moves `main` forward to `develop`. Git refuses anything but a forward move, and nothing is ever forced;
5. tags `main` with `vX.Y.Z`, an annotated tag whose message is the title, and pushes the tag.

For the root, step 1 points its own go.mod files (such as `dev-tools/freshenKnown`) at the new tags and records the new submodule commits. For a full release, pushing the root's tag starts the GitHub release. For a tag-only version nothing more happens: `main` has moved forward and every repo is tagged.

**If it stops**, it says which repo it stopped at and why. Fix the problem and run the same command again: repos already tagged are skipped, and anything left half done (a commit not pushed, a tag not pushed) is finished.

## 5. Check the release (full releases only)

- `publish` opens the GitHub run that builds the release, waits for it, and then opens the release page (Ctrl-C only stops the waiting). If it cannot find the run, it opens the list of release runs instead. The run uses GoReleaser, which builds chifra for Linux, macOS and Windows on amd64 and arm64.
- On the [releases page](https://github.com/TrueBlocks/trueblocks-core/releases), check the title (`vX.Y.Z - Release Name - Short Name`), the notes (from `docs/releases/vX.Y.Z.md`) and the six downloads, each holding a `chifra` program.

## What goes wrong, and what to do

| Message | What to do |
| --- | --- |
| `... raises the first or second number, so it is a full release and must end in .0` | use `X.Y.0` |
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

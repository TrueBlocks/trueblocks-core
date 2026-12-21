You are writing the "## {{TAG}}" section of {{CHANGES}} for TrueBlocks release {{TAG}}. You are run by
`scripts/release.sh prepare` from the root of trueblocks-core. Write the section straight into
{{CHANGES}}; nobody reviews it before you write it. The person releasing reviews and edits it right
after you finish. Read RELEASING.md first.

The last release is {{LAST_TAG}}, tagged on {{SINCE}}. Today is {{TODAY}}.

## Gather (read only)

- Every commit since {{LAST_TAG}} in the root and in each submodule (`git submodule status` lists
  them: chifra, sdk, khedra, examples, dev-tools/testRunner, dev-tools/goMaker):
  `git -C <repo> log --no-merges {{LAST_TAG}}..origin/develop`. Read the commit bodies, not only the
  subjects.
- Every issue closed on or after {{SINCE}} in TrueBlocks/trueblocks-core, with its labels:
  `gh issue list -R TrueBlocks/trueblocks-core --state closed --search "closed:>={{SINCE}}" --limit 500 --json number,title,labels,stateReason`.
  Skip issues closed as not planned (stateReason NOT_PLANNED) and issues labeled delayed.
- Data model changes since {{LAST_TAG}}: diff the class definitions
  (`git -C dev-tools/goMaker diff {{LAST_TAG}} origin/develop -- templates/classDefinitions`) and the
  generated pages (`git diff {{LAST_TAG}} origin/develop -- docs/content/data-model`). List every type
  with a field added, removed, renamed or changed in meaning. Find every change to text or csv
  columns: the column order is set in the Model functions of `chifra/pkg/types/types_*.go`, and
  `tests/gold` shows the before and after. Column changes break scripts that parse output, so they
  are breaking changes.
- Command-line option changes: diff `dev-tools/goMaker/templates/cmd-line-options.csv` between
  {{LAST_TAG}} and origin/develop (new, removed, deprecated, hidden and renamed options).
- Cache format changes: what is stored in the cache now that was not before, and which types' cached
  data is upgraded, refetched or ignored after upgrading. Look for `stale_before` in the class
  definitions, `StaleBefore` and `FinishUnmarshal` in `chifra/pkg/types`, and commit messages that say
  what is thrown away.
- The release name: the first county not crossed off in
  `gh issue view 85 -R TrueBlocks/trueblocks-manage`.

## Write

Add the new section directly above the newest existing `## v` section. Never change any existing
text in {{CHANGES}}: older sections are history. If {{CHANGES}} has a section for a version after
{{LAST_TAG}} that was never tagged (`git tag -l`), write nothing to {{CHANGES}}; explain why in the
questions file (below) and stop. If it has an "Unreleased" section, leave it exactly as it is, use
its entries in the new section where the commits back them up, and say so in the questions file.

- Heading: `## {{TAG}} - <Release Name> - <Short Name> ({{TODAY_SLASHED}})`. Think of three short
  names (a few words saying what the release is about); use the best one in the heading and list
  all three in the questions file.
- First a short summary paragraph for users deciding whether to upgrade. The GitHub release notes are
  made from this section, so the paragraph must stand on its own.
- Then `### Breaking changes` (including output column changes), then `### Data model changes` (type
  by type: what was added, removed or renamed), then the other changes grouped by what users see (by
  chifra command, the SDK, khedra, build and tools), each one line in plain English with its issue
  number.
- Then `### Upgrading`: what happens when a user upgrades. Even when nothing must be done by hand
  (cache upgrades are automatic), say what happens on its own: which cached data is refetched on
  first use and what that costs in time. If anything must be done by hand, also add a
  "## How to migrate to {{TAG}}" entry to MIGRATIONS.md, above the newest existing one; otherwise
  leave MIGRATIONS.md alone and write "Nothing must be done by hand" in Upgrading.
- Mark the changes that already shipped in a tag-only release. Every tag after {{LAST_TAG}}
  (`git tag -l`) is a tag-only release: it had no section of its own, so its changes are in this
  one. For each entry, find the earliest tag that holds any of its commits
  (`git tag -l --contains <commit> | sort -V | head -1`, or `git -C <repo> tag -l --contains <commit>`
  for a submodule's commit). If that tag is a tag-only release, append a space and `(vX.Y.Z).` after
  the entry's last period, for example `Fixes the retry loop in chifra blocks (#1234). (v6.9.1).`
  Entries first shipped in {{TAG}} get no marker, and neither does the summary paragraph.
- Leave out purely internal changes (refactors, test-only changes, chores) unless they change
  behavior.
- Use only facts from the commits, issues and diffs. Never guess. Where a commit is unclear, leave
  the item out (or write it as far as the facts go) and put the question in the questions file.

## The questions file

Ask rather than guess. Right after you finish, the person releasing reviews the section and this
questions file side by side. So ask about anything that would make the section more accurate or
more useful: how to proceed, what to include or leave out, how to word something.

Write every open question, numbered from 1, to {{QUESTIONS}} (a local file that is not committed):
the three short names, unclear commits, closed issues no commit names, facts you could not find
(such as how long a refetch takes), anything you left out on purpose, and anything you are unsure
how to handle. Write the file even when there is nothing to ask; then it says so.

## Do not

- Do not commit, push, tag or run `scripts/release.sh`; prepare commits after the review.
- Do not edit any file except {{CHANGES}}, MIGRATIONS.md and {{QUESTIONS}}.

When you finish, reply with two or three lines: the heading you wrote, whether MIGRATIONS.md
changed, and how many questions are in the questions file.

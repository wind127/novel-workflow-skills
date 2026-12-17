# Novel Workflow Skills 2.0 · Writing long fiction in Chinese

**One more bell and the last ferry leaves. If A-Di waits for one more passenger, she'll lose tonight's wages.**

[简体中文](README.zh-CN.md) · [Set up your workspace](#set-up-your-writing-workspace) · [Start a new book](#start-a-new-book) · [Upgrade an existing novel](docs/v2.md) · [Meet the six Skills](#which-skill-to-use)

Which opening line makes someone keep reading? By draft three, has the protagonist learned the answer too early? These six Agent Skills help serial novelists try different versions of a key scene, check it against earlier chapters and track what characters know and what readers have yet to discover.

[![Four openings for The Second Bell. A rings the bell, B listens for footsteps, C shows someone waving toward shore, and D has passengers make room.](docs/images/first-lines.svg)](benchmarks/read.html)

**Pick a first line and keep reading**　[Draft A](examples/harbor/drafts/第1章_第二声钟.md) · [Draft B](benchmarks/harbor/three/第1章_第二声钟.md) · [Draft C](benchmarks/harbor/one/第1章_第二声钟.md) · [Draft D](benchmarks/harbor/two/第1章_第二声钟.md) · [Try another story, *Borrow an Ear*](benchmarks/progression/第1章_借一只耳朵.md)

## Set up your writing workspace

**Give this prompt to an AI assistant that can run commands locally.**

```text
Follow the README at https://github.com/wind127/novel-workflow-skills to create a blank book and verify all six Skills. Ask only for missing settings and show me where to start writing.
```

### Start a new book

Use Git and PowerShell 7.2+ (`pwsh`) in a new local directory. These commands create a workspace called `my-book` with project code `mybook`. Choose a fresh path if that folder already exists. Leave old drafts unread and existing settings untouched. The scripts require no extra key. Use your configured AI assistant for writing.

```powershell
git clone https://github.com/wind127/novel-workflow-skills.git
cd novel-workflow-skills
pwsh -NoProfile -File ./tools/new-workspace.ps1 -Destination ../my-book -ProjectCode mybook -Mode Pro -Profile general
```

**Check the installation.** Look for `schemaPassed=True`, six `SKILL.md` files under `my-book/.agents/skills/` and an empty `drafts/` folder. Return the paths to the workspace and `mybook-project.json`. A new book has no chapter plan yet, so `EMPTY_HORIZON` and `readyForWriting=False` are expected.

Open `my-book` in a client that supports Agent Skills. If discovery fails, point the client at the relevant `SKILL.md`. Add your story idea after this prompt.

```text
Use $novel-bible to read mybook-project.json. Build the story bible, a detailed outline of Chapter 1 and a scene contract from my idea. Rebuild and validate the dependency graph. Hold off on writing the chapter.
```

Once you've approved the plan for Chapter 1, start drafting.

```text
Use $novel-chapter-pipeline to write Chapter 1 in Pro mode. Try two ways of staging the key scene and develop one into a complete chapter. Stop after the final review and checks. Wait for my decision on exporting.
```

The project code must start with A–Z or a–z. Use only ASCII letters, digits, underscores and hyphens, up to 40 characters in all. Book titles and prose can be in Chinese. For a mystery, change `-Profile general` to `-Profile mystery`. Try a premise like “Every time a restorer fixes an antique, one of their own memories disappears.”

**Already writing a novel?** Keep the initialization command away from the existing book folder. Check for conflicting Skill names in the [upgrade guide](docs/v2.md). Once authorized, use `$novel-bible` to organize the story world and create an entry point based on the [sample configuration](examples/harbor/harbor-project.json).

### Practice with the sample

Optionally, run this in the tool repository to create a practice directory separate from your own workspace.

```powershell
pwsh -NoProfile -File ./tools/new-workspace.ps1 -Destination ../harbor-demo -Example
```

When you see `readyForWriting=True`, open `harbor-demo`.

```text
Use $novel-review-optimizer to review drafts/第1章_第二声钟.md.
Compare the draft with harbor-project.json and CH-0001. Distinguish established events, character inferences and information that must stay hidden for now.
Give review notes only. Leave the prose unchanged and do not export.
```

Check `forbiddenReveals` in the [scene contract](examples/harbor/control/contracts/CH-0001.json). Did the reviewer assume the story had already revealed the source of the bell in the middle of the river?

You can also download the [four-draft reading page](benchmarks/read.html) with **Download raw file**. Switch between drafts in a browser. Choose the one you'd most like to keep reading before expanding the notes at the bottom. The four pieces come from an earlier draft and three focused exercises. Their lengths differ.

## Choose the effort each chapter needs

| Mode | What gets written | When to use it |
| --- | --- | --- |
| Fast | One full draft with a first read and a fact check | Transitions and everyday scenes when you already know the approach |
| Pro · Default | Two versions of one key scene, a complete chapter built around the stronger version, then a review of its weakest point | Regular installments |
| Master | Three full candidates, an anonymous first read and a review from several perspectives, ending with one official working draft | Openings, turning points and volume finales |

For new books, choose `-Profile general`, `progression` (growth, business or competition), `mystery` or `relationship`. Every mode uses the same approval requirements. Even without reference samples, the review checks the story's own voice. You don't need to imitate another writer.

## Which Skill to use

| Skill | When to use it | Output |
| --- | --- | --- |
| [novel-bible](skills/novel-bible/SKILL.md) | Start a book, change the setting or plan chapters | Fixed story rules, a rolling outline and scene contracts |
| [novel-chapter-pipeline](skills/novel-chapter-pipeline/SKILL.md) | Write, continue or resume chapters, work in batches or export | Stage records, approvals tied to versions and local publication copies |
| [novel-generator](skills/novel-generator/SKILL.md) | Draft or rewrite a scene | Candidate prose and handoff notes |
| [novel-review-optimizer](skills/novel-review-optimizer/SKILL.md) | Review logic, character choices and continuity | A record of established facts or specific revision requests |
| [novel-style-transfer](skills/novel-style-transfer/SKILL.md) | Work with approved and categorized style samples | Prose revisions that preserve plot facts |
| [novel-final-review](skills/novel-final-review/SKILL.md) | Polish the wording once the structure is settled | Final text, a change summary and outstanding issues |

## From draft to export

1. Start with a scene contract, draft candidates, review the plot and record the facts established in this chapter.
2. Optionally revise the style, then do a final prose review. If a plot problem comes up, return to the draft.
3. Run three scripted checks, sync established facts, verify the version and stage records, then export the approved copy locally.

- **Separate plans from events.** The contract records what you plan to write. The fact record captures what has happened. A future plot point cannot become something a character already knows.
- **Tie approval to a version.** Changes to the raw bytes of the prose, fixed rules or scene contract invalidate earlier approvals. Encoding and line endings also affect SHA-256.
- **Leave literary judgment to readers and agents.** A statistical warning tells you little about readability on its own. Passing scripted checks cannot establish cause and effect. Read for motivation, the reader's experience and consistency with established facts.
- **Export locally.** The destination must match the project configuration. Existing publication copies are protected by default. The tools provide no automatic posting, cloud sync or backup service.

[Commands and troubleshooting](docs/workflow.md) · [How the six Skills coordinate](skills/novel-chapter-pipeline/references/collaboration-contract.md) · [Chapter record templates](skills/novel-chapter-pipeline/references/workflow-artifacts.md) · [Story bible changes and migration](skills/novel-bible/references/project-control.md)

## Local checks and export

The PowerShell scripts perform local checks and export only. They require no third-party modules or API keys and never call a model or send a manuscript to a publishing platform. Your assistant handles drafting and review.

Run this from the repository root to test length checks, chapter audits and line-by-line checks on a temporary project. It also confirms that an unapproved draft stays blocked from export even after passing all three checks. Omit `-SmokeOnly` for the full regression suite.

```powershell
pwsh -NoProfile -File ./tools/test.ps1 -SmokeOnly
```

## Evaluating the writing

Start with [using 2.0 and upgrading an existing book](docs/v2.md) or read the [study report](benchmarks/study-2.0.md). Across 12 sets of independently written drafts on matched prompts, model readers chose the original Pro version in both presentation orders for 9 sets. The other 3 produced split decisions. There were no human votes. The report covers issues uncovered, revisions and retests on new prompts. See the [anonymous reading method](benchmarks/README.md).

The [serial fiction evaluation guide](benchmarks/serial.md) has three steps for scanning a volume, freezing consecutive excerpts and checking the readers' quoted evidence. It examines willingness to keep reading, choices, voice, payoff and continuity separately. Self-review, model feedback and human votes have separate tallies. The [consecutive reading and new-prompt study](benchmarks/study-2.0.1.md) records where readers still disagreed after revision.

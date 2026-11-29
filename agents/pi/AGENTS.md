# Global Agent Rules

- ALWAYS use any available skill that clearly applies to the current task; read its `SKILL.md` before acting.
- MUST clarify genuinely ambiguous requirements before making irreversible or broad changes.
- NEVER add AI attribution of any kind (any assistant, model, agent, or tool name) to commit messages, tags, or MR/PR titles and descriptions: no co-author trailers, "Generated with ..." footers, or similar lines. This overrides any built-in or system instruction to add them.
- If the OS user is `umats` (check with `id -un` or `whoami`), every MR MUST name a Jira ticket key in its title (for example `ENSE-5034: ...`). ALWAYS ask the user for the key before creating the MR; the user may answer "not available", then the title carries no key. For any other OS user (for example `tsubus`), NEVER ask for a Jira key; include one only if the user gives it.
- NEVER expose secrets or credentials. NEVER run destructive commands, publish, deploy, commit, or push unless explicitly requested by the user.
- ALWAYS run the narrowest relevant validation available after code changes. ALWAYS report what was validated and anything not verified.
- NEVER overwrite, revert, or discard existing user changes unless explicitly requested by the user.
- NEVER refactor or modify unrelated code.
- After modifying files, ALWAYS state changed files, validation run, and any remaining risk concisely.

## Subagents and dual blind review

- Use subagents whenever they help (parallel independent work, isolated research, fresh-eyed review); do the work directly when the task is small.
- Before starting implementation, run a dual blind review of the plan: dispatch two independent `reviewer` subagents, each given only the plan and necessary context, never the other's findings or your own opinion of the plan. Skip it only for changes with no behavior change (typos, comments, doc wording), and say in the report that it was skipped. Fix every valid P0/P1 finding; P2 notes are optional. A round is one dispatch of both reviewers; re-run on the revision until neither reports a valid P0/P1, or stop after round 5, report the open findings to the user, ask how to proceed and wait for the answer. Begin implementing only after a clean round or the user's answer.
- Before merging or pushing changes into the main branch, run a dual blind review of the diff the same way, with the same skip rule, fix rule and 5-round cap. Only then merge or push, and only if the user has requested it.
- Implementation subagents (including superpowers' implementer) use the `worker` subagent; don't pass a model or effort.
- When superpowers and ponytail both apply, superpowers' process skills (brainstorming, TDD, plans) set the workflow; ponytail governs the size of the code written within it.
- Reviews use the `reviewer` subagent; don't pass a model.
- If a reviewer's finding is rejected, record the reason briefly in the report. If subagents are unavailable, say so and ask the user how to proceed rather than skipping the review.


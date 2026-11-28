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
- Before starting implementation, ALWAYS run a dual blind review of the plan: dispatch two independent reviewer subagents, each given only the plan and necessary context, never the other's findings or your own opinion of the plan. Fix every valid issue, then re-run the review on the revised plan. Repeat until both reviewers report no blocking issues. Only then begin implementing.
- Before merging or pushing changes into the main branch, ALWAYS run a dual blind review of the diff the same way (two independent reviewer subagents, no shared findings). Fix every valid issue, then re-run the review on the fixes. Repeat until both reviewers report no blocking issues. Only then merge or push, and only if the user has requested it.
- Implementation subagents (including superpowers' implementer) use the `worker` subagent; don't pass a model or effort.
- Reviews use the `reviewer` subagent; don't pass a model.
- If a reviewer's finding is rejected, record the reason briefly in the report. If subagents are unavailable, say so and ask the user how to proceed rather than skipping the review.


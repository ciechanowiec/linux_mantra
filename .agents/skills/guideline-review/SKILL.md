---
name: guideline-review
description: Reviews an AsciiDoc document against its writing guideline with a separate check for each rule and corrects the violations found. Use when asked to review a document, or its uncommitted changes, for compliance with README-guideline-writing.adoc or README-guideline-writing.pl.adoc.
---

# Guideline Review

This skill reviews one AsciiDoc document of an adocent writing project against the writing guideline the project selects and corrects the violations found. The writer starts it with a request such as `Run guideline-review on README.adoc`.

## Scope

- **Diff:** by default, review the document's uncommitted changes, staged or not, as `git diff HEAD -- <document>` shows them. A document that Git doesn't track yet counts as changed in full, so review all of it. If the document has no uncommitted changes, stop and tell the writer instead of reviewing the whole document.
- **Full:** review the whole document when the writer asks for the full document or passes `--full`.

## Rules

The rule lists stand beside this file. `rules.md` belongs to `README-guideline-writing.adoc` and `rules.pl.md` to `README-guideline-writing.pl.adoc`. Use the list that exists, and when both exist, the one whose guideline matches the document's language. Each list item names one or more anchors of its guideline. When the writer names rules in the request, check those rules instead of the listed checks.

## Steps

1. **Detect.** Start one independent subagent per check, all of them in parallel. In the full scope, split a long document at its top-level sections and start one subagent per check and part. Tell each subagent to:
   - read its rule from the guideline, from each anchor to the next heading of the same or a higher level, together with the related text: what the rule links to directly or indirectly, and the surrounding text needed to understand it
   - read its scope: the diff together with the related text in the document, meaning what the changed passages link to directly or indirectly and the passages around them, or the whole document or its part
   - report each violation with its line, the quoted text, the anchor of the rule, a suggested correction, and whether the writer must decide, and edit nothing
2. **Ask once.** Merge the findings, drop duplicates, and settle conflicts between suggested corrections. Ask the writer every remaining question at once.
3. **Apply.** Make all corrections in one pass. Prefer the simpler wording that keeps the meaning, and add no text that no finding requires. Change passages outside the diff where a correction requires it, such as a term renamed elsewhere in the document.
4. **Repeat.** Run steps 1 to 3 again in the same scope, and pass on the writer's earlier answers so that no question is asked twice and no approved correction is undone. Stop when a round finds nothing. After three rounds, stop and report the remaining findings to the writer instead of correcting them.
5. **Review the whole document.** Run the listed review procedures one after another in the listed order, each by an independent subagent. Each subagent reads its review procedure with the related text, as a check does, and reads the whole document, because a contradiction, a repeated topic, or a changed term can involve an unchanged passage. In the diff scope, it checks the statements, topics, paragraphs, and terms that the diff touches against the rest of the document. In the full scope, it checks all of them. It corrects what it finds and asks the writer about what it can't settle.
6. **Lint.** Run `adocent lint` on the document and resolve its findings.
7. **Report.** Summarize the corrections, the writer's decisions, and the findings left open.

An agent that can't start subagents performs each subagent's task itself, one at a time, with the same instructions.
